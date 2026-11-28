!< BARUCH, GFM footnotes: an extension written through the public interface only (plan step 5.6).
module baruch_ext_footnote
!< BARUCH, GFM footnotes: an extension written through the public interface only (plan step 5.6).
!<
!< cmark-gfm 0.29.0.gfm.14's footnotes (its `CMARK_OPT_FOOTNOTES`: `blocks.c`, `inlines.c`, `html.c`, read and ported):
!<
!< - a **definition** is a block opening at `[^label]:` (the label one or more bytes other than `]`, white space and
!<   NUL), the white space after it taken; it holds blocks, continues on a line indented by 4 columns or more (they
!<   are taken) or an empty one, and interrupts a paragraph. Its block start is tried before the core's, as a block
!<   start of cmark-gfm's core is;
!< - a **reference** is `[^label]` in text (no link made of it) whose label, normalised as link labels are, names a
!<   definition; another stays text, as cmark-gfm turns it back into text;
!< - the definitions are **numbered** in the order of their first reference in the document (definitions included,
!<   where they stand), every reference gets its definition's number and its rank among the references to it;
!<   **unreferenced definitions are dropped**, the others **moved to the end** of the document in that order, as
!<   cmark-gfm does. The first definition of a label wins.
!<
!< The references are found by the extension's `post_process` hook in the parsed text (the source checked through the
!< spans: `\[^1]` stays text), so a label holding inline syntax (`[^*a*]`) is not one, where cmark-gfm takes the bytes.
!<
!< HTML: cmark-gfm's: `<sup class="footnote-ref"><a href="#fn-L" id="fnref-L[-r]" data-footnote-ref>n</a></sup>`, the
!< definitions in `<section class="footnotes" data-footnotes><ol>`, each `<li id="fn-L">` with its back references
!< (`↩`, then `↩<sup class="footnote-ref">r</sup>` for the later references) at the end of its last paragraph, or after
!< its last block. Written back: `[^label]`; a definition as `[^label]: ` and its content when that is one paragraph
!< of one line, else `[^label]:` and its blocks on the next lines, indented by 4; a text that would read as a
!< reference (its source escaped it) is written escaped.
use penf,              only : I4P
use baruch_document,   only : markdown_document
use baruch_extension,  only : markdown_extension, CONTENT_BLOCKS, BLOCK_UNMATCHED, BLOCK_MATCHED
use baruch_kinds_nodes, only : NODE_TEXT, NODE_PARAGRAPH, NODE_SOFTBREAK, NODE_LINEBREAK, NODE_CODE, NODE_HTML_INLINE
use baruch_references, only : normalize_label
use baruch_html,       only : escape_href
use baruch_writer,     only : escape_markdown
use baruch_status,     only : BARUCH_OK
implicit none
private
public :: gfm_footnote_extension
public :: NODE_GFM_FOOTNOTE_DEFINITION, NODE_GFM_FOOTNOTE_REFERENCE, SLOT_GFM_FOOTNOTE_INDEX, SLOT_GFM_FOOTNOTE_RANK

integer(I4P), parameter :: NODE_GFM_FOOTNOTE_DEFINITION = 1140_I4P !< A definition (block, holding blocks).
integer(I4P), parameter :: NODE_GFM_FOOTNOTE_REFERENCE  = 1141_I4P !< A reference (inline leaf).
integer(I4P), parameter :: SLOT_GFM_FOOTNOTE_INDEX = 1_I4P !< Integer slot of both: the definition's number.
integer(I4P), parameter :: SLOT_GFM_FOOTNOTE_RANK  = 2_I4P !< Integer slot: of a reference, its rank among the
                                                           !< references to its definition; of a definition, how many.
character,    parameter :: LF = achar(10)     !< Line feed.
character,    parameter :: TAB = achar(9)     !< Tab.
character,    parameter :: BSLASH = achar(92) !< Backslash.
character(*), parameter :: BACK = char(226)//char(134)//char(169) !< `↩`, U+21A9.
character(*), parameter :: PUNCT = '!"#$%&''()*+,-./:;<=>?@['//BSLASH//']^_`{|}~' !< ASCII punctuation.

type, extends(markdown_extension) :: gfm_footnote_extension
   !< GFM footnotes: `name()` is "footnote".
   contains
      procedure, pass(self) :: name           => footnote_name
      procedure, pass(self) :: register_kinds => footnote_register_kinds
      procedure, pass(self) :: block_start    => footnote_block_start
      procedure, pass(self) :: block_continue => footnote_block_continue
      procedure, pass(self) :: block_content  => footnote_block_content
      procedure, pass(self) :: post_process   => footnote_post_process
      procedure, pass(self) :: write_html     => footnote_write_html
      procedure, pass(self) :: write_markdown => footnote_write_markdown
endtype gfm_footnote_extension

contains
   function footnote_name(self) result(name)
   !< Return "footnote".
   class(gfm_footnote_extension), intent(in) :: self !< Extension.
   character(:), allocatable                 :: name !< Name.

   name = 'footnote'
   endfunction footnote_name

   subroutine footnote_register_kinds(self, doc, stat, errmsg)
   !< Register `footnote_definition` (block) and `footnote_reference` (inline).
   class(gfm_footnote_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_GFM_FOOTNOTE_DEFINITION, 'footnote_definition', inline=.false., stat=stat, &
                          errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_GFM_FOOTNOTE_REFERENCE, 'footnote_reference', inline=.true., &
                                                 stat=stat, errmsg=errmsg)
   endsubroutine footnote_register_kinds

   subroutine footnote_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                                   paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open a definition at `[^label]:` (not indented by 4), its label as written in the string slot 1.
   class(gfm_footnote_extension), intent(in)    :: self               !< Extension.
   type(markdown_document),       intent(inout) :: doc                !< Document.
   character(*),                  intent(in)    :: line               !< Line.
   integer(I4P),                  intent(in)    :: line_number        !< Line number.
   integer(I4P),                  intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),                  intent(in)    :: column             !< Its column.
   integer(I4P),                  intent(in)    :: indent             !< White space after it.
   integer(I4P),                  intent(in)    :: container          !< Block it opens in.
   integer(I4P),                  intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),                  intent(in)    :: paragraph_first(:) !< Its lines.
   integer(I4P),                  intent(in)    :: paragraph_last(:)  !< Its lines.
   integer(I4P),                  intent(out)   :: node               !< New block.
   integer(I4P),                  intent(out)   :: consumed           !< Bytes consumed.
   integer(I4P),                  intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),                  intent(inout) :: stat               !< Status.
   character(:), allocatable,     intent(inout) :: errmsg             !< Message.
   integer(I4P)                                 :: ns                 !< First non-blank byte.
   integer(I4P)                                 :: k                  !< Position.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   if (indent >= 4_I4P) return
   ns = offset
   do while (ns <= len(line, kind=I4P))
      if (line(ns:ns) /= ' ' .and. line(ns:ns) /= TAB) exit
      ns = ns + 1_I4P
   enddo
   if (ns + 1_I4P > len(line, kind=I4P)) return
   if (line(ns:ns+1) /= '[^') return
   k = ns + 2_I4P
   do while (k <= len(line, kind=I4P))
      if (index(']'//' '//TAB//achar(13)//achar(10)//achar(0), line(k:k)) > 0) exit
      k = k + 1_I4P
   enddo
   if (k == ns + 2_I4P .or. k + 1_I4P > len(line, kind=I4P)) return
   if (line(k:k+1) /= ']:') return
   node = doc%new_node(NODE_GFM_FOOTNOTE_DEFINITION, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_string_slot(node, 1_I4P, line(ns+2:k-1), stat=stat, errmsg=errmsg)
   k = k + 2_I4P
   do while (k <= len(line, kind=I4P))
      if (line(k:k) /= ' ' .and. line(k:k) /= TAB) exit
      k = k + 1_I4P
   enddo
   consumed = k - offset
   associate(unused => [line_number, column, container, paragraph, size(paragraph_first, kind=I4P), &
                        size(paragraph_last, kind=I4P)])
   endassociate
   endsubroutine footnote_block_start

   subroutine footnote_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, &
                                      stat, errmsg)
   !< A definition continues on an empty line, or on a line indented by 4 columns or more (they are taken).
   class(gfm_footnote_extension), intent(in)    :: self        !< Extension.
   type(markdown_document),       intent(inout) :: doc         !< Document.
   integer(I4P),                  intent(in)    :: node        !< Open block.
   character(*),                  intent(in)    :: line        !< Line.
   integer(I4P),                  intent(in)    :: line_number !< Line number.
   integer(I4P),                  intent(in)    :: offset      !< First byte not consumed.
   integer(I4P),                  intent(in)    :: column      !< Its column.
   integer(I4P),                  intent(in)    :: indent      !< White space after it.
   integer(I4P),                  intent(out)   :: match       !< Answer.
   integer(I4P),                  intent(out)   :: consumed    !< Bytes consumed.
   integer(I4P),                  intent(inout) :: stat        !< Status.
   character(:), allocatable,     intent(inout) :: errmsg      !< Message.
   integer(I4P)                                 :: col         !< Column reached.
   integer(I4P)                                 :: k           !< Position.

   match = BLOCK_UNMATCHED
   consumed = 0_I4P
   if (len(line) == 0) then ! an empty line (cmark-gfm: the line's first byte is its ending)
      match = BLOCK_MATCHED
      return
   endif
   if (indent < 4_I4P) return
   match = BLOCK_MATCHED
   col = column
   k = offset
   do while (k <= len(line, kind=I4P) .and. col < column + 4_I4P) ! 4 columns, a tab taken whole
      if (line(k:k) == TAB) then
         col = (col / 4_I4P + 1_I4P) * 4_I4P
      else
         col = col + 1_I4P
      endif
      k = k + 1_I4P
   enddo
   consumed = k - offset
   associate(unused => [doc%root(), node, line_number, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine footnote_block_continue

   function footnote_block_content(self, kind) result(content)
   !< A definition holds blocks.
   class(gfm_footnote_extension), intent(in) :: self    !< Extension.
   integer(I4P),                  intent(in) :: kind    !< Kind.
   integer(I4P)                              :: content !< Content.

   content = CONTENT_BLOCKS
   associate(unused => kind)
   endassociate
   endfunction footnote_block_content

   subroutine footnote_post_process(self, doc, stat, errmsg)
   !< Find the references, number the definitions, drop the unreferenced ones, move the others to the end.
   class(gfm_footnote_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.
   integer(I4P), allocatable                    :: defs(:)  !< The definitions in document order (first per label).
   character(len=:), allocatable                :: keys(:)  !< Their normalised labels.
   integer(I4P), allocatable                    :: texts(:) !< The text nodes, in document order.
   integer(I4P), allocatable                    :: order(:) !< The definitions by number.
   integer(I4P)                                 :: ndefs    !< Definitions.
   integer(I4P)                                 :: ntexts   !< Texts.
   integer(I4P)                                 :: numbered !< Definitions numbered.
   integer(I4P)                                 :: n        !< Node.
   integer(I4P)                                 :: t        !< Counter.
   integer(I4P)                                 :: width    !< Bytes of the longest normalised label.

   call document_order(doc, defs, ndefs, texts, ntexts)
   if (ndefs == 0_I4P) return
   width = 1_I4P
   do t=1_I4P, ndefs
      width = max(width, len(normalize_label(doc%string_slot(defs(t), 1_I4P)), kind=I4P))
   enddo
   allocate(character(width) :: keys(ndefs))
   do t=1_I4P, ndefs
      keys(t) = normalize_label(doc%string_slot(defs(t), 1_I4P))
   enddo
   call sort_by_key(keys, defs, ndefs) ! by label, the definitions of one label in document order
   do t=1_I4P, ndefs ! a later definition of a label already defined loses
      if (len_trim(keys(t)) == 0) then
         call doc%set_int_slot(defs(t), SLOT_GFM_FOOTNOTE_INDEX, -1_I4P)
      elseif (t > 1_I4P) then
         if (keys(t) == keys(t-1)) call doc%set_int_slot(defs(t), SLOT_GFM_FOOTNOTE_INDEX, -1_I4P)
      endif
   enddo
   allocate(order(ndefs))
   numbered = 0_I4P
   do t=1_I4P, ntexts
      if (.not. doc%is_node(texts(t))) cycle ! taken by a reference spanning nodes
      call find_references(doc, texts(t), defs, keys, ndefs, order, numbered, stat, errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   do t=1_I4P, ndefs
      if (doc%int_slot(defs(t), SLOT_GFM_FOOTNOTE_INDEX) <= 0_I4P) then
         call doc%unlink(defs(t), stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
   enddo
   do t=1_I4P, numbered
      n = order(t)
      call doc%append_child(doc%root(), n, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine footnote_post_process

   subroutine footnote_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< References, definitions and the back references at the end of a definition's last paragraph, as cmark-gfm.
   class(gfm_footnote_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: html     !< HTML.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.
   integer(I4P)                                 :: def      !< A reference's definition.
   integer(I4P)                                 :: up       !< A paragraph's parent.
   character(:), allocatable                    :: label    !< A definition's label, escaped.

   html = ''
   handled = .false.
   select case(doc%node_kind(node))
   case(NODE_GFM_FOOTNOTE_REFERENCE)
      handled = .true.
      if (.not. entering) return
      label = doc%string_slot(node, 2_I4P) ! its definition's label (a reference built by hand: looked for)
      if (len(label) == 0) then
         def = definition_of(doc, doc%int_slot(node, SLOT_GFM_FOOTNOTE_INDEX))
         label = doc%literal(node)
         if (def /= 0_I4P) label = doc%string_slot(def, 1_I4P)
      endif
      label = escape_href(label)
      html = '<sup class="footnote-ref"><a href="#fn-'//label//'" id="fnref-'//label
      if (doc%int_slot(node, SLOT_GFM_FOOTNOTE_RANK) > 1_I4P) html = html//'-'//istr(doc%int_slot(node, &
                                                                                                SLOT_GFM_FOOTNOTE_RANK))
      html = html//'" data-footnote-ref>'//istr(doc%int_slot(node, SLOT_GFM_FOOTNOTE_INDEX))//'</a></sup>'
   case(NODE_GFM_FOOTNOTE_DEFINITION)
      handled = .true.
      if (entering) then
         if (.not. is_definition(doc, doc%prev_sibling(node))) &
            html = '<section class="footnotes" data-footnotes>'//LF//'<ol>'//LF
         html = html//'<li id="fn-'//escape_href(doc%string_slot(node, 1_I4P))//'">'//LF
      else
         if (.not. ends_with_paragraph(doc, node)) html = back_references(doc, node)//LF
         html = html//'</li>'//LF
         if (.not. is_definition(doc, doc%next_sibling(node))) html = html//'</ol>'//LF//'</section>'//LF
      endif
   case(NODE_PARAGRAPH) ! the last paragraph of a definition ends with the back references
      if (entering) return
      up = doc%parent(node)
      if (up == 0_I4P) return
      if (doc%node_kind(up) /= NODE_GFM_FOOTNOTE_DEFINITION .or. doc%next_sibling(node) /= 0_I4P) return
      handled = .true.
      html = ' '//back_references(doc, up)//'</p>'//LF
   endselect
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine footnote_write_html

   subroutine footnote_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< `[^label]`; a definition with its content after `[^label]: ` (one line) or indented by 4 on the next lines; a text
   !< that would read as a reference, escaped.
   class(gfm_footnote_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: markdown !< Markdown.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = .false.
   select case(doc%node_kind(node))
   case(NODE_GFM_FOOTNOTE_REFERENCE)
      handled = .true.
      if (entering) markdown = '[^'//doc%literal(node)//']'
   case(NODE_GFM_FOOTNOTE_DEFINITION)
      handled = .true.
      if (.not. entering) return
      if (one_line(doc, node)) then
         markdown = '[^'//doc%string_slot(node, 1_I4P)//']: '
      else
         markdown = '[^'//doc%string_slot(node, 1_I4P)//']:'//LF
         if (doc%first_child(node) /= 0_I4P) markdown = markdown//'    '
      endif
   case(NODE_TEXT)
      if (.not. reads_as_reference(doc, node)) return
      handled = .true.
      if (entering) markdown = escape_references(escape_markdown(doc%literal(node)))
   endselect
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine footnote_write_markdown

   ! private
   subroutine document_order(doc, defs, ndefs, texts, ntexts)
   !< The definitions and the text nodes of the document, in document order (depth first, no stack).
   type(markdown_document),   intent(in)  :: doc      !< Document.
   integer(I4P), allocatable, intent(out) :: defs(:)  !< Definitions.
   integer(I4P),              intent(out) :: ndefs    !< How many.
   integer(I4P), allocatable, intent(out) :: texts(:) !< Texts.
   integer(I4P),              intent(out) :: ntexts   !< How many.
   integer(I4P)                           :: n        !< Node.

   allocate(defs(8), texts(64))
   ndefs = 0_I4P
   ntexts = 0_I4P
   n = doc%first_child(doc%root())
   do while (n /= 0_I4P)
      select case(doc%node_kind(n))
      case(NODE_GFM_FOOTNOTE_DEFINITION)
         ndefs = ndefs + 1_I4P
         if (ndefs > size(defs, kind=I4P)) call grow(defs)
         defs(ndefs) = n
      case(NODE_TEXT)
         ntexts = ntexts + 1_I4P
         if (ntexts > size(texts, kind=I4P)) call grow(texts)
         texts(ntexts) = n
      endselect
      if (doc%first_child(n) /= 0_I4P) then
         n = doc%first_child(n)
         cycle
      endif
      do while (n /= 0_I4P)
         if (doc%next_sibling(n) /= 0_I4P) then
            n = doc%next_sibling(n)
            exit
         endif
         n = doc%parent(n)
         if (n == doc%root()) n = 0_I4P
      enddo
   enddo
   endsubroutine document_order

   subroutine grow(a)
   !< Double an array, its values kept.
   integer(I4P), allocatable, intent(inout) :: a(:) !< Array.
   integer(I4P), allocatable                :: b(:) !< Grown.

   allocate(b(2 * size(a)))
   b(1:size(a)) = a
   call move_alloc(b, a)
   endsubroutine grow

   subroutine find_references(doc, text, defs, keys, ndefs, order, numbered, stat, errmsg)
   !< Split a text node where `[^label]` names a definition: the text before, a reference, the text after; number the
   !< definition at its first reference.
   type(markdown_document),   intent(inout) :: doc      !< Document.
   integer(I4P),              intent(in)    :: text     !< Text node.
   integer(I4P),              intent(in)    :: defs(:)  !< Definitions.
   character(*),              intent(in)    :: keys(:)  !< Their normalised labels.
   integer(I4P),              intent(in)    :: ndefs    !< How many.
   integer(I4P),              intent(inout) :: order(:) !< The definitions by number.
   integer(I4P),              intent(inout) :: numbered !< Definitions numbered.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   character(:), allocatable                :: s        !< Its literal.
   integer(I4P)                             :: i        !< Position.
   integer(I4P)                             :: e        !< The `]`.
   integer(I4P)                             :: d        !< Definition.
   integer(I4P)                             :: start    !< First byte not taken yet.
   integer(I4P)                             :: pos      !< Where the next `[^` is searched from.
   logical,      allocatable                :: escaped(:) !< The bytes of `s` written escaped in the source.
   logical                                  :: known    !< `escaped` is known.
   integer(I4P)                             :: tail     !< The text node holding `s(start:)`.
   integer(I4P)                             :: ref      !< New reference.
   integer(I4P)                             :: after    !< New text after it.
   integer(I4P)                             :: base     !< Source byte of `s(1:1)`, 0 if unknown.

   s = doc%literal(text)
   if (index(s, '[^') == 0) return
   call escaped_brackets(doc, text, s, escaped, known)
   if (.not. known) then
      if (.not. source_agrees(doc, text, s)) return
   endif
   base = 0_I4P
   if (doc%span_first(text) > 0_I4P .and. doc%span_last(text) - doc%span_first(text) + 1_I4P == len(s, kind=I4P)) &
      base = doc%span_first(text)
   tail = text
   start = 1_I4P
   pos = 1_I4P
   do
      i = index(s(pos:), '[^')
      if (i == 0) exit
      i = i + pos - 1_I4P
      if (escaped(i)) then ! `\[^` in the source: text
         pos = i + 1_I4P
         cycle
      endif
      e = index(s(i+2:), ']')
      if (e == 0) then ! the label runs on into the nodes after the text (raw HTML in it)
         call spanning_reference(doc, tail, s, start, i, base, defs, keys, ndefs, order, numbered, stat, errmsg)
         exit
      endif
      e = e + i + 1_I4P
      d = 0_I4P
      if (e > i + 2_I4P) d = definition_named(normalize_label(s(i+2:e-1)), defs, keys, ndefs)
      if (d == 0_I4P) then
         pos = i + 1_I4P
         cycle
      endif
      if (doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX) == 0_I4P) then
         numbered = numbered + 1_I4P
         order(numbered) = defs(d)
         call doc%set_int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX, numbered)
      endif
      call doc%set_int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK, doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK) + 1_I4P)
      ref = doc%new_node(NODE_GFM_FOOTNOTE_REFERENCE, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_literal(ref, s(i+2:e-1), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_string_slot(ref, 2_I4P, doc%string_slot(defs(d), 1_I4P), stat=stat, &
                                                      errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_int_slot(ref, SLOT_GFM_FOOTNOTE_INDEX, &
                                                   doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX))
      if (stat == BARUCH_OK) call doc%set_int_slot(ref, SLOT_GFM_FOOTNOTE_RANK, &
                                                   doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK))
      if (stat == BARUCH_OK) call doc%insert_after(tail, ref, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      if (base > 0_I4P) call doc%set_span(ref, base + i - 1_I4P, base + e - 1_I4P)
      after = 0_I4P
      if (e < len(s, kind=I4P)) then ! its literal is set at the next reference, or after the loop: stored once
         after = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK) call doc%insert_after(ref, after, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
      if (i > start) then
         call doc%set_literal(tail, s(start:i-1), stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK .and. base > 0_I4P) call doc%set_span(tail, base + start - 1_I4P, base + i - 2_I4P)
      else
         call doc%unlink(tail, stat=stat, errmsg=errmsg)
      endif
      if (stat /= BARUCH_OK) return
      start = e + 1_I4P
      pos = start
      tail = after
      if (tail == 0_I4P) exit
   enddo
   if (tail /= text .and. tail /= 0_I4P) then ! the text after the last reference
      if (doc%is_node(tail) .and. len(doc%literal(tail)) == 0) then
         call doc%set_literal(tail, s(start:), stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK .and. base > 0_I4P) call doc%set_span(tail, base + start - 1_I4P, &
                                                                     base + len(s, kind=I4P) - 1_I4P)
      endif
   endif
   endsubroutine find_references

   subroutine spanning_reference(doc, tail, s, start, i, base, defs, keys, ndefs, order, numbered, stat, errmsg)
   !< A reference whose label holds raw HTML: `[^` in a text, the label running through raw HTML and texts after it to
   !< the first `]` of a later text, all on the source's bytes (the label is read there, as cmark-gfm reads the bytes).
   !< The nodes it covers are replaced by the reference when the label names a definition.
   type(markdown_document),   intent(inout) :: doc      !< Document.
   integer(I4P),              intent(in)    :: tail     !< The text node holding `s(start:)`.
   character(*),              intent(in)    :: s        !< The original text's literal.
   integer(I4P),              intent(in)    :: start    !< First byte of `s` the tail holds.
   integer(I4P),              intent(in)    :: i        !< The `[^` in `s`.
   integer(I4P),              intent(in)    :: base     !< Source byte of `s(1:1)`, 0 if unknown.
   integer(I4P),              intent(in)    :: defs(:)  !< Definitions.
   character(*),              intent(in)    :: keys(:)  !< Their normalised labels.
   integer(I4P),              intent(in)    :: ndefs    !< How many.
   integer(I4P),              intent(inout) :: order(:) !< The definitions by number.
   integer(I4P),              intent(inout) :: numbered !< Definitions numbered.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   character(:), allocatable                :: label    !< The label, from the source.
   character(:), allocatable                :: lit      !< The closing text's literal.
   integer(I4P)                             :: n, nn    !< A node after the tail, the next.
   integer(I4P)                             :: j        !< The `]` in the closing text.
   integer(I4P)                             :: d        !< Definition.
   integer(I4P)                             :: ref      !< New reference.

   if (base == 0_I4P) return
   n = doc%next_sibling(tail)
   do while (n /= 0_I4P)
      if (doc%node_kind(n) == NODE_TEXT) then
         if (index(doc%literal(n), ']') > 0) exit
      elseif (doc%node_kind(n) /= NODE_HTML_INLINE) then
         return
      endif
      n = doc%next_sibling(n)
   enddo
   if (n == 0_I4P) return
   lit = doc%literal(n)
   if (doc%span_first(n) < 1_I4P .or. doc%span_last(n) - doc%span_first(n) + 1_I4P /= len(lit, kind=I4P)) return
   j = index(lit, ']')
   if (doc%span_first(n) + j - 2_I4P < base + i + 1_I4P) return
   label = doc%source_slice(base + i + 1_I4P, doc%span_first(n) + j - 2_I4P)
   d = definition_named(normalize_label(label), defs, keys, ndefs)
   if (d == 0_I4P) return
   if (doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX) == 0_I4P) then
      numbered = numbered + 1_I4P
      order(numbered) = defs(d)
      call doc%set_int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX, numbered)
   endif
   call doc%set_int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK, doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK) + 1_I4P)
   ref = doc%new_node(NODE_GFM_FOOTNOTE_REFERENCE, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_literal(ref, label, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_string_slot(ref, 2_I4P, doc%string_slot(defs(d), 1_I4P), stat=stat, &
                                                   errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_int_slot(ref, SLOT_GFM_FOOTNOTE_INDEX, &
                                                doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_INDEX))
   if (stat == BARUCH_OK) call doc%set_int_slot(ref, SLOT_GFM_FOOTNOTE_RANK, &
                                                doc%int_slot(defs(d), SLOT_GFM_FOOTNOTE_RANK))
   if (stat == BARUCH_OK) call doc%insert_before(n, ref, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_span(ref, base + i - 1_I4P, doc%span_first(n) + j - 1_I4P)
   ! the nodes the label covers go: the tail's `[^...`, the raw HTML and texts between, the closing text's `...]`
   nn = doc%next_sibling(tail)
   do while (nn /= ref)
      n = doc%next_sibling(nn)
      call doc%unlink(nn, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      nn = n
   enddo
   n = doc%next_sibling(ref)
   if (j < len(lit, kind=I4P)) then
      call doc%set_literal(n, lit(j+1:), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_span(n, doc%span_first(n) + j, doc%span_last(n))
   else
      call doc%unlink(n, stat=stat, errmsg=errmsg)
   endif
   if (stat /= BARUCH_OK) return
   if (i > start) then
      call doc%set_literal(tail, s(start:i-1), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_span(tail, base + start - 1_I4P, base + i - 2_I4P)
   else
      call doc%unlink(tail, stat=stat, errmsg=errmsg)
   endif
   endsubroutine spanning_reference

   function definition_named(key, defs, keys, ndefs) result(d)
   !< The index in `defs` of the winning definition of a normalised label (the first in document order), 0 if none:
   !< a binary search of the keys, sorted.
   character(*), intent(in) :: key     !< Normalised label.
   integer(I4P), intent(in) :: defs(:) !< Definitions.
   character(*), intent(in) :: keys(:) !< Their normalised labels, sorted.
   integer(I4P), intent(in) :: ndefs   !< How many.
   integer(I4P)             :: d       !< Index.
   integer(I4P)             :: lo, hi  !< Bounds of the search.

   d = 0_I4P
   if (len_trim(key) == 0 .or. ndefs == 0_I4P) return
   lo = 1_I4P
   hi = ndefs
   do while (lo < hi) ! the first key not less than `key`
      d = (lo + hi) / 2_I4P
      if (llt(keys(d), key)) then
         lo = d + 1_I4P
      else
         hi = d
      endif
   enddo
   d = 0_I4P
   if (keys(lo) == key) d = lo
   associate(unused => size(defs))
   endassociate
   endfunction definition_named

   subroutine sort_by_key(keys, defs, n)
   !< Sort the definitions by their normalised labels, stably (a bottom-up merge sort of their positions): the
   !< definitions of one label stay in document order.
   character(*), intent(inout) :: keys(:) !< Normalised labels.
   integer(I4P), intent(inout) :: defs(:) !< Definitions.
   integer(I4P), intent(in)    :: n       !< How many.
   integer(I4P), allocatable   :: p(:), q(:) !< Positions, and the merge's output.
   integer(I4P)                :: width   !< Run width.
   integer(I4P)                :: a, m, b !< A pair of runs: `a:m-1`, `m:b`.
   integer(I4P)                :: i, j, k !< Positions.
   logical                     :: left    !< The next comes from the left run.

   allocate(p(n), q(n))
   p = [(i, i=1_I4P, n)]
   width = 1_I4P
   do while (width < n)
      a = 1_I4P
      do while (a <= n)
         m = min(a + width, n + 1_I4P)
         b = min(a + 2_I4P * width - 1_I4P, n)
         i = a
         j = m
         do k=a, b
            left = i < m ! take the left run's next (stable: on ties too), unless it is spent
            if (left .and. j <= b) left = .not. llt(keys(p(j)), keys(p(i)))
            if (left) then
               q(k) = p(i)
               i = i + 1_I4P
            else
               q(k) = p(j)
               j = j + 1_I4P
            endif
         enddo
         a = a + 2_I4P * width
      enddo
      p = q
      width = 2_I4P * width
   enddo
   keys(1:n) = keys(p)
   defs(1:n) = defs(p)
   endsubroutine sort_by_key

   subroutine escaped_brackets(doc, text, s, escaped, known)
   !< Which bytes of a text's literal the source wrote with a backslash: the source and the literal walked together, a
   !< backslash before ASCII punctuation giving one byte of the literal. `known` false when they do not walk together
   !< (a character reference, a node with no span): then nothing is marked.
   type(markdown_document), intent(in)  :: doc        !< Document.
   integer(I4P),            intent(in)  :: text       !< Text node.
   character(*),            intent(in)  :: s          !< Its literal.
   logical, allocatable,    intent(out) :: escaped(:) !< Escaped bytes.
   logical,                 intent(out) :: known      !< Known.
   character(:), allocatable            :: source     !< Its source.
   integer(I4P)                         :: a, b       !< Positions in the source and the literal.

   allocate(escaped(len(s)))
   escaped = .false.
   known = .false.
   if (doc%span_first(text) < 1_I4P .or. doc%span_last(text) > doc%source_length()) return
   source = doc%source_slice(doc%span_first(text), doc%span_last(text))
   a = 1_I4P
   b = 1_I4P
   do while (a <= len(source, kind=I4P) .and. b <= len(s, kind=I4P))
      if (source(a:a) == BSLASH .and. a < len(source, kind=I4P)) then
         if (index(PUNCT, source(a+1:a+1)) > 0 .and. source(a+1:a+1) == s(b:b)) then
            escaped(b) = .true.
            a = a + 2_I4P
            b = b + 1_I4P
            cycle
         endif
      endif
      if (source(a:a) /= s(b:b)) then
         escaped = .false.
         return
      endif
      a = a + 1_I4P
      b = b + 1_I4P
   enddo
   known = a > len(source, kind=I4P) .and. b > len(s, kind=I4P)
   if (.not. known) escaped = .false.
   endsubroutine escaped_brackets

   function source_agrees(doc, text, s) result(agrees)
   !< True if the `[^` of a text were written so in the source (not `\[^`): with no span, or a span as long as the
   !< literal (the text is its source's bytes), true; else the unescaped `[^` of the source must be as many.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: text   !< Text node.
   character(*),            intent(in) :: s      !< Its literal.
   logical                             :: agrees !< Result.
   character(:), allocatable           :: source !< Its source.
   integer(I4P)                        :: k      !< Position.
   integer(I4P)                        :: n      !< Count.

   agrees = .true.
   if (doc%span_first(text) < 1_I4P .or. doc%span_last(text) > doc%source_length()) return
   if (doc%span_last(text) - doc%span_first(text) + 1_I4P == len(s, kind=I4P)) return
   source = doc%source_slice(doc%span_first(text), doc%span_last(text))
   n = 0_I4P
   do k=1_I4P, len(source, kind=I4P) - 1_I4P
      if (source(k:k+1) /= '[^') cycle
      if (k > 1_I4P) then
         if (source(k-1:k-1) == BSLASH) cycle
      endif
      n = n + 1_I4P
   enddo
   do k=1_I4P, len(s, kind=I4P) - 1_I4P
      if (s(k:k+1) == '[^') n = n - 1_I4P
   enddo
   agrees = n == 0_I4P
   endfunction source_agrees

   function reads_as_reference(doc, text) result(reads)
   !< True if a text holds `[^label]` naming a definition of the document (written so, it would read as a reference).
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: text  !< Text node.
   logical                             :: reads !< Result.
   character(:), allocatable           :: s     !< Its literal.
   integer(I4P)                        :: i, e  !< A `[^` and its `]`.
   integer(I4P)                        :: n     !< A node.

   reads = .false.
   s = doc%literal(text)
   i = index(s, '[^')
   if (i == 0_I4P) return
   do while (i > 0_I4P)
      e = index(s(i+2:), ']') + i + 1_I4P
      if (e <= i + 2_I4P) return
      n = doc%last_child(doc%root())
      do while (n /= 0_I4P)
         if (doc%node_kind(n) /= NODE_GFM_FOOTNOTE_DEFINITION) exit
         if (normalize_label(doc%string_slot(n, 1_I4P)) == normalize_label(s(i+2:e-1))) then
            reads = .true.
            return
         endif
         n = doc%prev_sibling(n)
      enddo
      if (index(s(i+2:), '[^') == 0) return
      i = index(s(i+2:), '[^') + i + 1_I4P
   enddo
   endfunction reads_as_reference

   pure function escape_references(s) result(e)
   !< Write `\[^` for each `[^` of an escaped text that no backslash escapes already.
   character(*), intent(in)  :: s !< Escaped text.
   character(:), allocatable :: e !< With the references escaped.
   character(:), allocatable :: buf !< At most twice the text.
   integer(I4P)              :: k !< Position.
   integer(I4P)              :: b !< Backslashes before it.
   integer(I4P)              :: w !< Bytes written.

   allocate(character(2 * len(s)) :: buf)
   w = 0_I4P
   do k=1_I4P, len(s, kind=I4P)
      if (s(k:k) == '[' .and. k < len(s, kind=I4P)) then
         if (s(k+1:k+1) == '^') then
            b = 0_I4P
            do while (k - b - 1_I4P >= 1_I4P)
               if (s(k-b-1:k-b-1) /= BSLASH) exit
               b = b + 1_I4P
            enddo
            if (mod(b, 2_I4P) == 0_I4P) then
               w = w + 1_I4P
               buf(w:w) = BSLASH
            endif
         endif
      endif
      w = w + 1_I4P
      buf(w:w) = s(k:k)
   enddo
   e = buf(1:w)
   endfunction escape_references

   function definition_of(doc, number) result(def)
   !< The definition of a number: one of the definitions at the end of the document.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: number !< Its number.
   integer(I4P)                        :: def    !< Definition, 0 if none.

   def = doc%last_child(doc%root())
   do while (def /= 0_I4P)
      if (doc%node_kind(def) /= NODE_GFM_FOOTNOTE_DEFINITION) then
         def = 0_I4P
         return
      endif
      if (doc%int_slot(def, SLOT_GFM_FOOTNOTE_INDEX) == number) return
      def = doc%prev_sibling(def)
   enddo
   endfunction definition_of

   function is_definition(doc, node) result(is)
   !< True if a node is a definition (0: false).
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Node.
   logical                             :: is   !< Result.

   is = .false.
   if (node == 0_I4P) return
   is = doc%node_kind(node) == NODE_GFM_FOOTNOTE_DEFINITION
   endfunction is_definition

   function ends_with_paragraph(doc, def) result(ends)
   !< True if a definition's last block is a paragraph (its back references go inside it).
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: def  !< Definition.
   logical                             :: ends !< Result.

   ends = .false.
   if (doc%last_child(def) == 0_I4P) return
   ends = doc%node_kind(doc%last_child(def)) == NODE_PARAGRAPH
   endfunction ends_with_paragraph

   function back_references(doc, def) result(html)
   !< The back references of a definition, one per reference to it, as cmark-gfm writes them.
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: def   !< Definition.
   character(:), allocatable           :: html  !< HTML.
   character(:), allocatable           :: label !< Its label, escaped.
   character(:), allocatable           :: m     !< Its number.
   character(:), allocatable           :: piece !< One back reference.
   character(:), allocatable           :: buf   !< The back references, `buf(1:used)` written.
   integer(I4P)                        :: used  !< Bytes written.
   integer(I4P)                        :: r     !< Reference rank.

   label = escape_href(doc%string_slot(def, 1_I4P))
   m = istr(doc%int_slot(def, SLOT_GFM_FOOTNOTE_INDEX))
   allocate(character(256) :: buf)
   used = 0_I4P
   call put('<a href="#fnref-'//label//'" class="footnote-backref" data-footnote-backref data-footnote-backref-idx="'// &
            m//'" aria-label="Back to reference '//m//'">'//BACK//'</a>')
   do r=2_I4P, doc%int_slot(def, SLOT_GFM_FOOTNOTE_RANK) ! a buffer grown by doubling: linear in the references
      piece = ' <a href="#fnref-'//label//'-'//istr(r)//                                                        &
              '" class="footnote-backref" data-footnote-backref data-footnote-backref-idx="'//m//'-'//istr(r)//     &
              '" aria-label="Back to reference '//m//'-'//istr(r)//'">'//BACK//'<sup class="footnote-ref">'//istr(r)// &
              '</sup></a>'
      call put(piece)
   enddo
   html = buf(1:used)

   contains
      subroutine put(text)
      !< Append to the buffer.
      character(*), intent(in)  :: text  !< Text.
      character(:), allocatable :: grown !< Grown buffer.

      if (used + len(text, kind=I4P) > len(buf, kind=I4P)) then
         allocate(character(2 * (used + len(text, kind=I4P))) :: grown)
         grown(1:used) = buf(1:used)
         call move_alloc(grown, buf)
      endif
      buf(used+1:used+len(text, kind=I4P)) = text
      used = used + len(text, kind=I4P)
      endsubroutine put
   endfunction back_references

   function one_line(doc, def) result(one)
   !< True if a definition holds one paragraph written on one line (no line break, no line ending in its content).
   type(markdown_document), intent(in) :: doc !< Document.
   integer(I4P),            intent(in) :: def !< Definition.
   logical                             :: one !< Result.
   integer(I4P)                        :: p   !< Its paragraph.
   integer(I4P)                        :: n   !< A node of it.

   one = .false.
   p = doc%first_child(def)
   if (p == 0_I4P) return
   if (doc%node_kind(p) /= NODE_PARAGRAPH .or. doc%next_sibling(p) /= 0_I4P) return
   n = doc%first_child(p)
   do while (n /= 0_I4P)
      select case(doc%node_kind(n))
      case(NODE_SOFTBREAK, NODE_LINEBREAK)
         return
      case(NODE_TEXT, NODE_CODE, NODE_HTML_INLINE)
         if (index(doc%literal(n), LF) > 0) return
      endselect
      if (doc%first_child(n) /= 0_I4P) then
         n = doc%first_child(n)
         cycle
      endif
      do while (n /= p)
         if (doc%next_sibling(n) /= 0_I4P) exit
         n = doc%parent(n)
      enddo
      if (n == p) exit
      n = doc%next_sibling(n)
   enddo
   one = .true.
   endfunction one_line

   pure function istr(i) result(s)
   !< An integer as text.
   integer(I4P), intent(in)  :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(16)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction istr
endmodule baruch_ext_footnote
