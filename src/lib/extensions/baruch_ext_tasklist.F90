!< BARUCH, GFM task lists: an extension written through the public interface only (plan step 5.3).
module baruch_ext_tasklist
!< BARUCH, GFM task lists: an extension written through the public interface only (plan step 5.3).
!<
!< The GFM spec 0.29-gfm, section "Task list items (extension)": a list item whose first block is a paragraph starting
!< on the item's first line with a task list item marker, `[ ]`, `[x]` or `[X]` followed by a space or a tab
!< (cmark-gfm's `tasklist` scanner: the marker and white space after it, on the line), is a task: unchecked or checked.
!<
!< Found by the post-process hook, once the document is parsed: the marker is read in the paragraph's first text (and
!< in the source, through the spans: a marker written `\[ ]` or `&#91; ]` is text), cut from it with the white space
!< after it, and replaced by a `task_marker` node (`NODE_GFM_TASK_MARKER`, inline, `SLOT_GFM_TASK_CHECKED` 1 or 0), the
!< paragraph's first child. A client finds the tasks there; the item itself is unchanged. A marker `[x]` that the inline
!< parser read as a shortcut reference link (`x` defined) is a marker all the same, as in cmark-gfm.
!<
!< HTML: `<input type="checkbox" disabled="" /> ` (with `checked=""`), as cmark-gfm writes it; in a tight list it
!< follows `<li>`, in a loose one it opens the item's `<p>` (as GitHub writes it; cmark-gfm writes it before the `<p>`).
!< The walk reports a span. Written back as `[ ] `, `[x] ` (the source's `[X]` and the white space after the marker
!< kept, read through the span). A paragraph that is not a task but whose first text starts with a marker (its source
!< escaped it, or a tree built by hand) has that text written escaped (`escape_markdown`, `\[` first), so it does not
!< read back as a task.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_ITEM, NODE_PARAGRAPH, NODE_TEXT, NODE_LINK, SLOT_LINK_FORM, LINK_SHORTCUT
use baruch_writer,      only : escape_markdown
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: gfm_tasklist_extension
public :: NODE_GFM_TASK_MARKER, SLOT_GFM_TASK_CHECKED

integer(I4P), parameter :: NODE_GFM_TASK_MARKER  = 1120_I4P !< A task list item's marker (inline, a leaf).
integer(I4P), parameter :: SLOT_GFM_TASK_CHECKED = 1_I4P    !< Its integer slot: 1 checked (`[x]`), 0 unchecked.
character,    parameter :: TAB = achar(9)                   !< Tab.
character,    parameter :: LF = achar(10)                   !< Line feed.
character,    parameter :: BSLASH = achar(92)               !< Backslash.

type, extends(markdown_extension) :: gfm_tasklist_extension
   !< GFM task lists: `name()` is "tasklist".
   contains
      procedure, pass(self) :: name           => task_name
      procedure, pass(self) :: register_kinds => task_register_kinds
      procedure, pass(self) :: post_process   => task_post_process
      procedure, pass(self) :: write_html     => task_write_html
      procedure, pass(self) :: write_markdown => task_write_markdown
endtype gfm_tasklist_extension

contains
   function task_name(self) result(name)
   !< Return "tasklist".
   class(gfm_tasklist_extension), intent(in) :: self !< Extension.
   character(:), allocatable                 :: name !< Name.

   name = 'tasklist'
   endfunction task_name

   subroutine task_register_kinds(self, doc, stat, errmsg)
   !< Register `task_marker`, an inline kind.
   class(gfm_tasklist_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_GFM_TASK_MARKER, 'task_marker', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine task_register_kinds

   subroutine task_post_process(self, doc, stat, errmsg)
   !< Every list item whose first paragraph starts with a task list item marker gets its marker node.
   class(gfm_tasklist_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.
   integer(I4P)                                 :: last   !< Last node before the edits.
   integer(I4P)                                 :: n      !< Node.
   integer(I4P)                                 :: text   !< The paragraph's first text.
   integer(I4P)                                 :: marker !< New marker node.
   integer(I4P)                                 :: k      !< Bytes of the marker and the white space after it.
   character(:), allocatable                    :: literal !< The text.

   last = doc%last_node()
   do n=1_I4P, last
      if (.not. doc%is_node(n)) cycle
      if (doc%node_kind(n) /= NODE_ITEM) cycle
      call defined_marker(doc, n, stat, errmsg)
      if (stat /= BARUCH_OK) return
      text = task_text(doc, n)
      if (text == 0_I4P) cycle
      literal = doc%literal(text)
      k = marker_bytes(literal)
      if (k == 0_I4P) cycle
      if (.not. source_agrees(doc, n, text, literal(1:3))) cycle
      marker = doc%new_node(NODE_GFM_TASK_MARKER, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_int_slot(marker, SLOT_GFM_TASK_CHECKED, merge(1_I4P, 0_I4P, literal(2:2) /= ' '))
      if (doc%span_first(text) > 0_I4P) &
         call doc%set_span(marker, doc%span_first(text), doc%span_first(text) + k - 1_I4P)
      call doc%insert_before(text, marker, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      if (k == len(literal, kind=I4P)) then
         call doc%unlink(text, stat=stat, errmsg=errmsg)
      else
         call doc%set_literal(text, literal(k+1:), stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK .and. doc%span_first(text) > 0_I4P) &
            call doc%set_span(text, doc%span_first(text) + k, doc%span_last(text))
      endif
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine task_post_process

   subroutine task_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A marker as cmark-gfm writes it: a disabled checkbox and a space.
   class(gfm_tasklist_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: html     !< HTML.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.

   html = ''
   handled = doc%node_kind(node) == NODE_GFM_TASK_MARKER
   if (.not. (handled .and. entering)) return
   if (doc%int_slot(node, SLOT_GFM_TASK_CHECKED) == 1_I4P) then
      html = '<input type="checkbox" checked="" disabled="" /> '
   else
      html = '<input type="checkbox" disabled="" /> '
   endif
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine task_write_html

   subroutine task_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< A marker as `[ ] `, `[x] ` (the source's when its span says the same); a text that would read as a marker where a
   !< task's stands, escaped.
   class(gfm_tasklist_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: markdown !< Markdown.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.
   character(:), allocatable                    :: source   !< The marker's source.
   character(:), allocatable                    :: literal  !< A text's literal.
   logical                                      :: checked  !< A checked marker.

   markdown = ''
   handled = .false.
   select case(doc%node_kind(node))
   case(NODE_GFM_TASK_MARKER)
      handled = .true.
      if (.not. entering) return
      checked = doc%int_slot(node, SLOT_GFM_TASK_CHECKED) == 1_I4P
      markdown = merge('[x] ', '[ ] ', checked)
      if (doc%span_first(node) < 1_I4P .or. doc%span_last(node) > doc%source_length()) return
      source = doc%source_slice(doc%span_first(node), doc%span_last(node))
      if (marker_bytes(source) /= len(source, kind=I4P)) return
      if ((source(2:2) /= ' ') .neqv. checked) return
      markdown = source
   case(NODE_TEXT) ! a text standing where a task's marker would: escaped, so it does not read back as one
      if (doc%parent(node) == 0_I4P) return
      if (doc%prev_sibling(node) /= 0_I4P .or. doc%node_kind(doc%parent(node)) /= NODE_PARAGRAPH) return
      if (task_text(doc, doc%parent(doc%parent(node))) /= node) return
      literal = doc%literal(node)
      if (marker_bytes(literal) == 0_I4P) return
      handled = .true.
      if (entering) markdown = BSLASH//'['//escape_markdown(literal(2:))
   endselect
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine task_write_markdown

   ! private
   subroutine defined_marker(doc, item, stat, errmsg)
   !< An item whose paragraph starts with `[x]` or `[X]` read as a shortcut reference link (a definition of `x` in the
   !< document) and white space: the marker is taken before the link, as cmark-gfm takes it before the inlines are
   !< read. The link is replaced by its source, a text joined to the text after it.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: item   !< Item.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   integer(I4P)                             :: p      !< First block.
   integer(I4P)                             :: link   !< Its first inline.
   integer(I4P)                             :: text   !< The text after it.

   p = doc%first_child(item)
   if (p == 0_I4P) return
   if (doc%node_kind(p) /= NODE_PARAGRAPH) return
   link = doc%first_child(p)
   if (link == 0_I4P) return
   if (doc%node_kind(link) /= NODE_LINK) return
   if (doc%int_slot(link, SLOT_LINK_FORM) /= LINK_SHORTCUT) return
   if (doc%span_first(link) < 1_I4P .or. doc%span_last(link) /= doc%span_first(link) + 2_I4P) return
   if (doc%source_slice(doc%span_first(link), doc%span_last(link)) /= '[x]' .and. &
       doc%source_slice(doc%span_first(link), doc%span_last(link)) /= '[X]') return
   text = doc%next_sibling(link)
   if (text == 0_I4P) return
   if (doc%node_kind(text) /= NODE_TEXT) return
   if (marker_bytes('[x]'//doc%literal(text)) == 0_I4P) return
   call doc%set_literal(text, doc%source_slice(doc%span_first(link), doc%span_last(link))//doc%literal(text), &
                        stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_span(text, doc%span_first(link), doc%span_last(text))
   call doc%unlink(link, stat=stat, errmsg=errmsg)
   endsubroutine defined_marker

   function task_text(doc, item) result(text)
   !< The text node that can hold a task's marker: the first child of an item's first block, a paragraph; 0 if none.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: item !< A node (an item, else 0 is returned).
   integer(I4P)                        :: text !< Text node.
   integer(I4P)                        :: p    !< First block.

   text = 0_I4P
   if (item == 0_I4P) return
   if (doc%node_kind(item) /= NODE_ITEM) return
   p = doc%first_child(item)
   if (p == 0_I4P) return
   if (doc%node_kind(p) /= NODE_PARAGRAPH) return
   if (doc%first_child(p) == 0_I4P) return
   if (doc%node_kind(doc%first_child(p)) /= NODE_TEXT) return
   text = doc%first_child(p)
   endfunction task_text

   pure function marker_bytes(s) result(k)
   !< The bytes of a task list item marker at the start of `s`, `[ ]`, `[x]` or `[X]`, with the spaces and tabs after
   !< it (one at least); 0 if none.
   character(*), intent(in) :: s !< Text.
   integer(I4P)             :: k !< Bytes.

   k = 0_I4P
   if (len(s) < 4) return
   if (s(1:1) /= '[' .or. s(3:3) /= ']') return
   if (s(2:2) /= ' ' .and. s(2:2) /= 'x' .and. s(2:2) /= 'X') return
   if (s(4:4) /= ' ' .and. s(4:4) /= TAB) return
   k = 4_I4P
   do while (k < len(s, kind=I4P))
      if (s(k+1:k+1) /= ' ' .and. s(k+1:k+1) /= TAB) exit
      k = k + 1_I4P
   enddo
   endfunction marker_bytes

   function source_agrees(doc, item, text, marker) result(agrees)
   !< True if the marker was written as such in the source, on the item's first line (a node without span: true).
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: item   !< Item.
   integer(I4P),            intent(in) :: text   !< Its first text.
   character(*),            intent(in) :: marker !< The marker read in the text.
   logical                             :: agrees !< Result.
   integer(I4P)                        :: a      !< The text's first byte.

   agrees = .true.
   a = doc%span_first(text)
   if (a < 1_I4P .or. a + 2_I4P > doc%source_length()) return
   agrees = doc%source_slice(a, a + 2_I4P) == marker
   if (.not. agrees) return
   if (doc%span_first(item) < 1_I4P .or. doc%span_first(item) > a) return
   agrees = index(doc%source_slice(doc%span_first(item), a), LF) == 0
   endfunction source_agrees
endmodule baruch_ext_tasklist
