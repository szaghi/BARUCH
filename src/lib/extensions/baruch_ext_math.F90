!< BARUCH, math in the markdown-it-mathjax3 syntax: an extension through the public interface only (plan step 6.2).
module baruch_ext_math
!< BARUCH, math in the markdown-it-mathjax3 syntax: an extension through the public interface only (plan step 6.2).
!<
!< VitePress's math (guide "Markdown Extensions", Math Equations: markdown-it-mathjax3 4.3.2), the content kept raw
!< (no Markdown inside, no TeX parsed):
!<
!< - inline, `$...$`: at a `$` that can open (not followed by a space or a tab), the content runs to the next `$` not
!<   escaped by an odd number of backslashes (code spans, links and emphasis do not stop it); that `$` must close (not
!<   after a space or a tab, not before a digit). A `$` that cannot open, finds no `$` after it, or whose `$` cannot
!<   close is text, and the search goes on after it; an empty `$$` is text, both dollars. So `$5 and $6` stays text.
!< - display, `$$...$$`: a line starting with `$$` (at most three spaces before it) opens a display block, which
!<   interrupts a paragraph. When the rest of that line, trimmed, ends with `$$` the block is that line (`$$x$$`: the
!<   content `x` and a line feed); else the block takes the lines up to one that, trimmed, ends with `$$` (the content:
!<   what follows the opening `$$` when not blank, the lines between, what precedes the closing `$$` when not blank),
!<   or up to the end of its container.
!<
!< The tree: `math_inline` (`NODE_VP_MATH_INLINE`, an inline leaf) and `math_display` (`NODE_VP_MATH_DISPLAY`, a block
!< leaf), the content as their literal. HTML (BARUCH's: markdown-it-mathjax3 typesets with MathJax into SVG): the
!< content escaped between MathJax's delimiters, an inline `span` of classes `math inline` around `\(...\)`, a display
!< `div` of classes `math display` around `\[...\]`, ready for MathJax or KaTeX on the page. The walk reports a span and
!< a block. Written back: `$` around the inline content; a display block on one line (`$$x$$`) when its content is one
!< line, else `$$`, the content, `$$` (after the last line, or on a line of its own when the content ends with a line
!< feed). A `$` in text is escaped by the writer (it is the extension's trigger), so text never reads back as math. In a
!< GFM table cell the inline content's pipes are written escaped (`\|`): the table reads them back as pipes.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension, CONTENT_LINES, CONTENT_NONE, BLOCK_MATCHED, BLOCK_UNMATCHED
use baruch_kinds_nodes, only : NODE_TEXT
use baruch_html,        only : escape_html
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_math_extension
public :: NODE_VP_MATH_INLINE, NODE_VP_MATH_DISPLAY

integer(I4P), parameter :: NODE_VP_MATH_INLINE  = 1210_I4P !< Inline math (inline, a leaf).
integer(I4P), parameter :: NODE_VP_MATH_DISPLAY = 1211_I4P !< Display math (block, a leaf).
integer(I4P), parameter :: NODE_DOLLARS = 1212_I4P         !< An empty `$$` (inline), text after the parse.
integer(I4P), parameter :: SLOT_STATE  = 1_I4P             !< While a display block is open: 1 closed (the next line
                                                           !< is not its), 2 single line; block_close clears it.
integer(I4P), parameter :: SLOT_INDENT = 2_I4P             !< While open: the opening line's indentation.
character,    parameter :: TAB = achar(9)    !< Tab.
character,    parameter :: LF = achar(10)    !< Line feed.
character,    parameter :: BSLASH = achar(92) !< Backslash.

type, extends(markdown_extension) :: vp_math_extension
   !< Math in the markdown-it-mathjax3 syntax: `name()` is "math".
   contains
      procedure, pass(self) :: name                 => math_name
      procedure, pass(self) :: register_kinds       => math_register_kinds
      procedure, pass(self) :: block_start          => math_block_start
      procedure, pass(self) :: block_continue       => math_block_continue
      procedure, pass(self) :: block_close          => math_block_close
      procedure, pass(self) :: block_content        => math_block_content
      procedure, pass(self) :: inline_triggers      => math_inline_triggers
      procedure, pass(self) :: inline_start         => math_inline_start
      procedure, pass(self) :: post_process         => math_post_process
      procedure, pass(self) :: write_html           => math_write_html
      procedure, pass(self) :: write_markdown       => math_write_markdown
      procedure, pass(self) :: interrupts_paragraph => math_interrupts_paragraph
endtype vp_math_extension

contains
   function math_name(self) result(name)
   !< Return "math".
   class(vp_math_extension), intent(in) :: self !< Extension.
   character(:), allocatable            :: name !< Name.

   name = 'math'
   endfunction math_name

   subroutine math_register_kinds(self, doc, stat, errmsg)
   !< Register `math_inline` (inline), `math_display` (block) and the transient `math_dollars` (inline).
   class(vp_math_extension),  intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_MATH_INLINE, 'math_inline', inline=.true., stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_VP_MATH_DISPLAY, 'math_display', inline=.false., stat=stat, &
                                                 errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_DOLLARS, 'math_dollars', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine math_register_kinds

   subroutine math_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                               paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open a display block at a line starting with `$$` (it interrupts a paragraph).
   class(vp_math_extension),  intent(in)    :: self               !< Extension.
   type(markdown_document),   intent(inout) :: doc                !< Document.
   character(*),              intent(in)    :: line               !< The line.
   integer(I4P),              intent(in)    :: line_number        !< Its number.
   integer(I4P),              intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),              intent(in)    :: column             !< Its column.
   integer(I4P),              intent(in)    :: indent             !< White space columns.
   integer(I4P),              intent(in)    :: container          !< Container.
   integer(I4P),              intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),              intent(in)    :: paragraph_first(:) !< Its lines' first bytes.
   integer(I4P),              intent(in)    :: paragraph_last(:)  !< Their last bytes.
   integer(I4P),              intent(out)   :: node               !< New block.
   integer(I4P),              intent(out)   :: consumed           !< Bytes taken.
   integer(I4P),              intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),              intent(inout) :: stat               !< Status.
   character(:), allocatable, intent(inout) :: errmsg             !< Message.
   integer(I4P)                             :: p                  !< Position.
   character(:), allocatable                :: rest               !< The line after `$$`, trimmed.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [line_number, column, container, paragraph, size(paragraph_first, kind=I4P), &
                        size(paragraph_last, kind=I4P)])
   endassociate
   if (indent >= 4_I4P) return
   p = skip_white(line, offset)
   if (p + 1_I4P > len(line, kind=I4P)) return
   if (line(p:p+1) /= '$$') return
   node = doc%new_node(NODE_VP_MATH_DISPLAY, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   consumed = p + 2_I4P - offset
   call doc%set_int_slot(node, SLOT_INDENT, indent)
   rest = trimmed(line(p+2:))
   if (len(rest) >= 2) then
      if (rest(len(rest)-1:) == '$$') call doc%set_int_slot(node, SLOT_STATE, 2_I4P)
   endif
   endsubroutine math_block_start

   subroutine math_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, stat, &
                                  errmsg)
   !< A line continues an open display block until one that, trimmed, ends with `$$` (taken, then the block closes).
   class(vp_math_extension),  intent(in)    :: self        !< Extension.
   type(markdown_document),   intent(inout) :: doc         !< Document.
   integer(I4P),              intent(in)    :: node        !< The open block.
   character(*),              intent(in)    :: line        !< The line.
   integer(I4P),              intent(in)    :: line_number !< Its number.
   integer(I4P),              intent(in)    :: offset      !< First byte not consumed.
   integer(I4P),              intent(in)    :: column      !< Its column.
   integer(I4P),              intent(in)    :: indent      !< White space columns.
   integer(I4P),              intent(out)   :: match       !< Result.
   integer(I4P),              intent(out)   :: consumed    !< Bytes taken.
   integer(I4P),              intent(inout) :: stat        !< Status.
   character(:), allocatable, intent(inout) :: errmsg      !< Message.
   character(:), allocatable                :: rest        !< The line, trimmed.

   consumed = 0_I4P
   associate(unused => [line_number, column, indent, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   match = BLOCK_UNMATCHED
   if (doc%int_slot(node, SLOT_STATE) /= 0_I4P) return ! closed on an earlier line
   match = BLOCK_MATCHED
   rest = trimmed(line(offset:))
   if (len(rest) >= 2) then
      if (rest(len(rest)-1:) == '$$') call doc%set_int_slot(node, SLOT_STATE, 1_I4P)
   endif
   endsubroutine math_block_continue

   subroutine math_block_close(self, doc, node, lines_first, lines_last, stat, errmsg)
   !< The content of a display block, as markdown-it-mathjax3 builds it from the lines taken.
   class(vp_math_extension),  intent(in)    :: self           !< Extension.
   type(markdown_document),   intent(inout) :: doc            !< Document.
   integer(I4P),              intent(in)    :: node           !< The block.
   integer(I4P),              intent(in)    :: lines_first(:) !< Content lines' first bytes.
   integer(I4P),              intent(in)    :: lines_last(:)  !< Their last bytes.
   integer(I4P),              intent(inout) :: stat           !< Status.
   character(:), allocatable, intent(inout) :: errmsg         !< Message.
   character(:), allocatable                :: content        !< Content.
   character(:), allocatable                :: s              !< A line.
   integer(I4P)                             :: n              !< Lines.
   integer(I4P)                             :: i              !< Line.
   integer(I4P)                             :: state          !< How it closed.
   integer(I4P)                             :: k              !< Position.

   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (doc%node_kind(node) /= NODE_VP_MATH_DISPLAY) return
   state = doc%int_slot(node, SLOT_STATE)
   n = size(lines_first, kind=I4P)
   content = ''
   if (n > 0_I4P) then
      s = line_of(doc, lines_first(1), lines_last(1))
      if (state == 2_I4P) then ! one line: trimmed, its `$$` off
         s = trimmed(s)
         s = s(1:len(s)-2)
         if (len(trimmed(s)) > 0) content = s//LF
      else
         if (len(trimmed(s)) > 0) content = s//LF
         do i=2_I4P, n
            s = line_of(doc, lines_first(i), lines_last(i))
            if (i == n .and. state == 1_I4P) then ! the closing line: what precedes its last `$$`, indentation off
               k = index(s, '$$', back=.true.)
               s = s(skip_white(s, 1_I4P):k-1)
               if (len(trimmed(s)) > 0) content = content//s
            else
               content = content//dedent(s, doc%int_slot(node, SLOT_INDENT))//LF
            endif
         enddo
      endif
   endif
   call doc%set_literal(node, content)
   call doc%set_int_slot(node, SLOT_STATE, 0_I4P)
   call doc%set_int_slot(node, SLOT_INDENT, 0_I4P)
   endsubroutine math_block_close

   function math_block_content(self, kind) result(content)
   !< A display block takes lines.
   class(vp_math_extension), intent(in) :: self    !< Extension.
   integer(I4P),             intent(in) :: kind    !< Kind.
   integer(I4P)                         :: content !< Content.

   content = merge(CONTENT_LINES, CONTENT_NONE, kind == NODE_VP_MATH_DISPLAY)
   endfunction math_block_content

   function math_interrupts_paragraph(self, kind) result(interrupts)
   !< True for a display block: its `$$` line interrupts a paragraph.
   class(vp_math_extension), intent(in) :: self       !< Extension.
   integer(I4P),             intent(in) :: kind       !< Kind.
   logical                              :: interrupts !< Result.

   interrupts = kind == NODE_VP_MATH_DISPLAY
   endfunction math_interrupts_paragraph

   function math_inline_triggers(self) result(chars)
   !< `$`.
   class(vp_math_extension), intent(in) :: self  !< Extension.
   character(:), allocatable            :: chars !< Triggers.

   chars = '$'
   endfunction math_inline_triggers

   subroutine math_inline_start(self, doc, text, offset, node, consumed, stat, errmsg)
   !< Inline math at a `$`, markdown-it-mathjax3's `math_inline` rule; an empty `$$` taken as text.
   class(vp_math_extension),  intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(inout) :: doc      !< Document.
   character(*),              intent(in)    :: text     !< The subject.
   integer(I4P),              intent(in)    :: offset   !< Position of the `$`.
   integer(I4P),              intent(out)   :: node     !< New node, 0: not mine.
   integer(I4P),              intent(out)   :: consumed !< Bytes taken.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   integer(I4P)                             :: m        !< The closing `$`.
   integer(I4P)                             :: b        !< Backslashes before it.

   node = 0_I4P
   consumed = 0_I4P
   if (.not. can_open(text, offset)) return
   m = offset + 1_I4P
   do ! the next `$` not escaped
      if (m > len(text, kind=I4P)) return
      if (text(m:m) == '$') then
         b = 0_I4P
         do while (m - b - 1_I4P >= 1_I4P)
            if (text(m-b-1:m-b-1) /= BSLASH) exit
            b = b + 1_I4P
         enddo
         if (mod(b, 2_I4P) == 0_I4P) exit
      endif
      m = m + 1_I4P
   enddo
   if (m == offset + 1_I4P) then ! `$$`: text
      node = doc%new_node(NODE_DOLLARS, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_literal(node, '$$')
      consumed = 2_I4P
      return
   endif
   if (.not. can_close(text, m)) return
   node = doc%new_node(NODE_VP_MATH_INLINE, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_literal(node, text(offset+1:m-1))
   consumed = m - offset + 1_I4P
   endsubroutine math_inline_start

   subroutine math_post_process(self, doc, stat, errmsg)
   !< An empty `$$` taken by the inline rule becomes text.
   class(vp_math_extension),  intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   integer(I4P)                             :: n      !< Node.
   integer(I4P)                             :: text   !< Its text.

   do n=1_I4P, doc%last_node()
      if (.not. doc%is_node(n)) cycle
      if (doc%node_kind(n) /= NODE_DOLLARS) cycle
      text = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_literal(text, '$$')
      call doc%set_span(text, doc%span_first(n), doc%span_last(n))
      call doc%insert_before(n, text, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%unlink(n, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine math_post_process

   subroutine math_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< Math between MathJax's delimiters, escaped.
   class(vp_math_extension),  intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: html     !< HTML.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.

   html = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_MATH_INLINE)
      handled = .true.
      if (entering) html = '<span class="math inline">'//BSLASH//'('//escape_html(doc%literal(node))//BSLASH//')</span>'
   case(NODE_VP_MATH_DISPLAY)
      handled = .true.
      if (entering) html = '<div class="math display">'//BSLASH//'['//escape_html(doc%literal(node))//BSLASH// &
                           ']</div>'//LF
   case default
      handled = .false.
   endselect
   endsubroutine math_write_html

   subroutine math_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< `$` around inline math; a display block on one line, or `$$` lines around its content.
   class(vp_math_extension),  intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: markdown !< Markdown.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   character(:), allocatable                :: content  !< Content.
   logical                                  :: single   !< The source wrote it on one line.
   logical                                  :: inline_first !< The source's content began on the opening line.

   markdown = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_MATH_INLINE)
      handled = .true.
      if (entering) then
         markdown = '$'//doc%literal(node)//'$'
         if (in_table_cell(doc, node)) markdown = escape_pipes(markdown) ! the table reads `\|` as `|`
      endif
   case(NODE_VP_MATH_DISPLAY)
      handled = .true.
      if (.not. entering) return
      content = doc%literal(node)
      call source_form(doc, node, single, inline_first)
      if (len(content) == 0) then
         markdown = '$$$$'//LF
      elseif (single .and. index(content, LF) == len(content)) then ! one line: `$$x$$` (the line feed is the form's)
         markdown = '$$'//content(1:len(content)-1)//'$$'//LF
      else ! `$$`, the content (from the opening line when the source began it there), `$$`
         markdown = '$$'
         if (.not. inline_first) markdown = markdown//LF
         markdown = markdown//content//'$$'//LF
      endif
   case default
      handled = .false.
   endselect
   endsubroutine math_write_markdown

   ! private
   function in_table_cell(doc, node) result(inside)
   !< True if an inline node is inside a GFM table cell (a kind registered as `table_cell`), where a pipe ends the
   !< cell unless escaped.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: node   !< Node.
   logical                             :: inside !< Result.
   integer(I4P)                        :: up     !< Ancestor.

   inside = .false.
   up = doc%parent(node)
   do while (up /= 0_I4P)
      if (doc%kind_name(doc%node_kind(up)) == 'table_cell') then
         inside = .true.
         return
      endif
      if (.not. doc%kind_is_inline(doc%node_kind(up))) return
      up = doc%parent(up)
   enddo
   endfunction in_table_cell

   pure function escape_pipes(s) result(e)
   !< Every pipe escaped, `\|`.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: e !< Result.
   integer                   :: k !< Position.

   e = ''
   do k=1, len(s)
      if (s(k:k) == '|') then
         e = e//BSLASH//'|'
      else
         e = e//s(k:k)
      endif
   enddo
   endfunction escape_pipes

   subroutine source_form(doc, node, single, inline_first)
   !< How the source wrote a display block (through its span): on one line (`$$x$$`; also for a block built by hand,
   !< no span), or with its content starting on the opening line (`$$ x` ...).
   type(markdown_document), intent(in)  :: doc          !< Document.
   integer(I4P),            intent(in)  :: node         !< Display block.
   logical,                 intent(out) :: single       !< On one line.
   logical,                 intent(out) :: inline_first !< Its content begins on the opening line.
   character(:), allocatable            :: line         !< The opening line, from the span.
   character(:), allocatable            :: rest         !< After its `$$`, trimmed.
   integer                              :: p            !< Position.

   single = .true.
   inline_first = .false.
   if (doc%span_first(node) < 1_I4P .or. doc%span_first(node) > doc%source_length()) return
   line = doc%source_slice(doc%span_first(node), doc%source_length())
   if (index(line, LF) > 0) line = line(1:index(line, LF)-1)
   p = index(line, '$$')
   if (p == 0) return
   rest = trimmed(line(p+2:))
   single = .false.
   if (len(rest) >= 2) single = rest(len(rest)-1:) == '$$'
   inline_first = len(rest) > 0 .and. .not. single
   endsubroutine source_form

   pure function can_open(text, p) result(can)
   !< True if the `$` at `p` can open inline math: no space or tab after it.
   character(*), intent(in) :: text !< Subject.
   integer(I4P), intent(in) :: p    !< Position.
   logical                  :: can  !< Result.

   can = .true.
   if (p < len(text, kind=I4P)) can = text(p+1:p+1) /= ' ' .and. text(p+1:p+1) /= TAB
   endfunction can_open

   pure function can_close(text, p) result(can)
   !< True if the `$` at `p` can close inline math: no space or tab before it, no digit after it.
   character(*), intent(in) :: text !< Subject.
   integer(I4P), intent(in) :: p    !< Position.
   logical                  :: can  !< Result.

   can = .true.
   if (p > 1_I4P) can = text(p-1:p-1) /= ' ' .and. text(p-1:p-1) /= TAB
   if (p < len(text, kind=I4P)) can = can .and. (text(p+1:p+1) < '0' .or. text(p+1:p+1) > '9')
   endfunction can_close

   function line_of(doc, first, last) result(s)
   !< The bytes of a content line (empty when `last < first`).
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: first !< First byte.
   integer(I4P),            intent(in) :: last  !< Last byte.
   character(:), allocatable           :: s     !< The line.

   s = ''
   if (last >= first .and. first >= 1_I4P) s = doc%source_slice(first, last)
   endfunction line_of

   pure function dedent(s, n) result(d)
   !< A line without up to `n` leading spaces.
   character(*), intent(in)  :: s !< Line.
   integer(I4P), intent(in)  :: n !< Spaces.
   character(:), allocatable :: d !< Result.
   integer(I4P)              :: k !< Spaces removed.

   k = 0_I4P
   do while (k < n .and. k < len(s, kind=I4P))
      if (s(k+1:k+1) /= ' ') exit
      k = k + 1_I4P
   enddo
   d = s(k+1:)
   endfunction dedent

   pure function trimmed(s) result(t)
   !< A text without its leading and trailing spaces and tabs.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: t !< Result.
   integer(I4P)              :: a !< First kept.
   integer(I4P)              :: b !< Last kept.

   a = skip_white(s, 1_I4P)
   b = len(s, kind=I4P)
   do while (b >= a)
      if (s(b:b) /= ' ' .and. s(b:b) /= TAB) exit
      b = b - 1_I4P
   enddo
   t = s(a:b)
   endfunction trimmed

   pure function skip_white(s, p) result(q)
   !< The first position from `p` that is not a space or a tab (`len(s)+1` if none).
   character(*), intent(in) :: s !< Text.
   integer(I4P), intent(in) :: p !< Start.
   integer(I4P)             :: q !< Result.

   q = p
   do while (q <= len(s, kind=I4P))
      if (s(q:q) /= ' ' .and. s(q:q) /= TAB) exit
      q = q + 1_I4P
   enddo
   endfunction skip_white
endmodule baruch_ext_math
