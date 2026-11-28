!< BARUCH, the `[[toc]]` marker: an extension written through the public interface only (plan step 6.7).
module baruch_ext_toc
!< BARUCH, the `[[toc]]` marker: an extension written through the public interface only (plan step 6.7).
!<
!< VitePress's table of contents (guide "Markdown Extensions", Table of Contents: @mdit-vue/plugin-toc 2.1 in VitePress
!< 1.6.4): a line starting with `[[toc]]`, in any case (at most three spaces before it; what follows on the line is
!< ignored), is a toc block; it interrupts a paragraph. The tree: a `toc` block leaf (`NODE_VP_TOC`), its line its
!< literal. HTML, computed from the document's headings as the plugin does: `<nav class="table-of-contents">`, a list of
!< the level 2 headings, each with the level 3 headings after it in a nested list (a level 3 heading before any level 2
!< one at the top), each item a link to `#` the heading's id (its `id` attribute, else the slug of its title) with the
!< title: the heading's text, code spans and raw HTML, the text escaped. The slug is VitePress's `slugify` of that title:
!< decomposed (Latin-1 letters lose their accents), control bytes dropped, runs of white space and ASCII punctuation
!< (and curly quotes) one `-`, no `-` at the ends, `_` before a leading digit, lower case. The walk reports a block.
!< Written back as the source wrote the line; a paragraph's text starting a line with `[[toc]]` (its source escaped it)
!< is written escaped.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_HEADING, NODE_PARAGRAPH, NODE_TEXT, NODE_CODE, NODE_HTML_INLINE, NODE_SOFTBREAK, &
                               NODE_LINEBREAK
use baruch_writer,      only : escape_markdown
use baruch_html,        only : escape_html
use baruch_inlines_scan, only : utf8_encode
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_toc_extension
public :: NODE_VP_TOC

integer(I4P), parameter :: NODE_VP_TOC = 1260_I4P !< The table of contents marker (block, a leaf).
character,    parameter :: TAB = achar(9)        !< Tab.
character,    parameter :: LF = achar(10)        !< Line feed.
character,    parameter :: BSLASH = achar(92)    !< Backslash (not a literal: nvfortran reads it as an escape).

type, extends(markdown_extension) :: vp_toc_extension
   !< The `[[toc]]` marker: `name()` is "toc".
   contains
      procedure, pass(self) :: name                 => toc_name
      procedure, pass(self) :: register_kinds       => toc_register_kinds
      procedure, pass(self) :: block_start          => toc_block_start
      procedure, pass(self) :: write_html           => toc_write_html
      procedure, pass(self) :: write_markdown       => toc_write_markdown
      procedure, pass(self) :: interrupts_paragraph => toc_interrupts_paragraph
endtype vp_toc_extension

contains
   function toc_name(self) result(name)
   !< Return "toc".
   class(vp_toc_extension), intent(in) :: self !< Extension.
   character(:), allocatable           :: name !< Name.

   name = 'toc'
   endfunction toc_name

   subroutine toc_register_kinds(self, doc, stat, errmsg)
   !< Register `toc`, a block kind.
   class(vp_toc_extension),   intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_TOC, 'toc', inline=.false., stat=stat, errmsg=errmsg)
   endsubroutine toc_register_kinds

   subroutine toc_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                              paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< A line starting with `[[toc]]` (any case).
   class(vp_toc_extension),   intent(in)    :: self               !< Extension.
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
   integer(I4P)                             :: k                  !< Last kept.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [line_number, column, container, paragraph, size(paragraph_first, kind=I4P), &
                        size(paragraph_last, kind=I4P)])
   endassociate
   if (indent >= 4_I4P) return
   p = offset
   do while (p <= len(line, kind=I4P))
      if (line(p:p) /= ' ' .and. line(p:p) /= TAB) exit
      p = p + 1_I4P
   enddo
   if (p + 6_I4P > len(line, kind=I4P)) return
   if (lower(line(p:p+6)) /= '[[toc]]') return
   node = doc%new_node(NODE_VP_TOC, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   k = verify(line, ' '//TAB, back=.true.)
   call doc%set_literal(node, line(offset:k))
   consumed = len(line, kind=I4P) - offset + 1_I4P
   endsubroutine toc_block_start

   function toc_interrupts_paragraph(self, kind) result(interrupts)
   !< True for a toc: its line interrupts a paragraph.
   class(vp_toc_extension), intent(in) :: self       !< Extension.
   integer(I4P),            intent(in) :: kind       !< Kind.
   logical                             :: interrupts !< Result.

   interrupts = kind == NODE_VP_TOC
   endfunction toc_interrupts_paragraph

   subroutine toc_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< The table of contents of the document's level 2 and 3 headings.
   class(vp_toc_extension),   intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: html     !< HTML.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   integer(I4P)                             :: n        !< A node.
   integer(I4P)                             :: level    !< A heading's level.
   integer(I4P)                             :: open2    !< A level 2 item is open.
   logical                                  :: sub      !< Its nested list is open.
   integer(I4P)                             :: used     !< Bytes of `html` written (it grows by doubling).

   html = ''
   handled = doc%node_kind(node) == NODE_VP_TOC
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (.not. (handled .and. entering)) return
   used = 0_I4P
   call put(html, used, '<nav class="table-of-contents"><ul>')
   open2 = 0_I4P
   sub = .false.
   n = doc%root()
   do while (n /= 0_I4P) ! the headings in document order (preorder)
      n = next_node(doc, n)
      if (n == 0_I4P) exit
      if (doc%node_kind(n) /= NODE_HEADING) cycle
      level = doc%heading_level(n)
      if (level == 2_I4P) then
         if (sub) call put(html, used, '</ul>')
         if (open2 /= 0_I4P) call put(html, used, '</li>')
         sub = .false.
         open2 = n
         call put(html, used, '<li>'//link(doc, n))
      elseif (level == 3_I4P) then
         if (open2 /= 0_I4P) then
            if (.not. sub) call put(html, used, '<ul>')
            sub = .true.
            call put(html, used, '<li>'//link(doc, n)//'</li>')
         else
            call put(html, used, '<li>'//link(doc, n)//'</li>')
         endif
      endif
   enddo
   if (sub) call put(html, used, '</ul>')
   if (open2 /= 0_I4P) call put(html, used, '</li>')
   call put(html, used, '</ul></nav>'//LF)
   html = html(1:used)
   endsubroutine toc_write_html

   subroutine toc_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The line as the source wrote it.
   class(vp_toc_extension),   intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: markdown !< Markdown.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.

   character(:), allocatable                :: s        !< A text.
   integer(I4P)                             :: prev     !< The node before it.

   markdown = ''
   handled = doc%node_kind(node) == NODE_VP_TOC
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (handled) then
      if (entering) markdown = doc%literal(node)//LF
      return
   endif
   if (doc%node_kind(node) /= NODE_TEXT) return ! a paragraph's text starting a line with `[[toc]]`: escaped
   if (doc%parent(node) == 0_I4P) return
   if (doc%node_kind(doc%parent(node)) /= NODE_PARAGRAPH) return
   prev = doc%prev_sibling(node)
   if (prev /= 0_I4P) then
      if (doc%node_kind(prev) /= NODE_SOFTBREAK .and. doc%node_kind(prev) /= NODE_LINEBREAK) return
   endif
   s = doc%literal(node)
   if (len(s) < 7) return
   if (lower(s(1:7)) /= '[[toc]]') return
   handled = .true.
   if (entering) markdown = BSLASH//escape_markdown(s, line_start=.true.)
   endsubroutine toc_write_markdown

   ! private
   subroutine put(buf, used, bytes)
   !< Append bytes to `buf(1:used)`, the buffer doubled when full: a table of contents is as long as the document's
   !< headings, and a concatenation per item would copy it once per heading.
   character(:), allocatable, intent(inout) :: buf   !< Buffer, `buf(1:used)` written.
   integer(I4P),              intent(inout) :: used  !< Bytes written.
   character(*),              intent(in)    :: bytes !< Bytes.
   character(:), allocatable                :: grown !< Grown buffer.
   integer(I4P)                             :: need  !< Bytes needed.

   need = used + len(bytes, kind=I4P)
   if (need > len(buf, kind=I4P)) then
      allocate(character(max(need, 2_I4P * len(buf, kind=I4P))) :: grown)
      grown(1:used) = buf(1:used)
      buf = grown ! not move_alloc: nvfortran 26.9 loses a deferred length through it (szaghi/BARUCH#2 B1)
   endif
   buf(used+1:need) = bytes
   used = need
   endsubroutine put

   function next_node(doc, n) result(next)
   !< The node after `n` in document order (preorder), 0 at the end.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: n    !< Current node.
   integer(I4P)                        :: next !< Next node.
   integer(I4P)                        :: up   !< Ancestor.

   next = doc%first_child(n)
   if (next /= 0_I4P) return
   up = n
   do while (up /= 0_I4P)
      next = doc%next_sibling(up)
      if (next /= 0_I4P) return
      up = doc%parent(up)
   enddo
   next = 0_I4P
   endfunction next_node

   function link(doc, heading) result(html)
   !< A heading's link: `#` its id or the slug of its title, the title.
   type(markdown_document), intent(in) :: doc     !< Document.
   integer(I4P),            intent(in) :: heading !< Heading.
   character(:), allocatable           :: html    !< Link.
   character(:), allocatable           :: title   !< Its title.
   character(:), allocatable           :: id      !< Its id.
   logical                             :: found   !< It has an id.

   title = heading_title(doc, heading)
   id = doc%attribute(heading, 'id', found)
   if (.not. found) id = slugify(title)
   html = '<a href="#'//id//'">'//title//'</a>'
   endfunction link

   function heading_title(doc, heading) result(title)
   !< A heading's title, as the plugin takes it: its texts and code spans escaped, its raw HTML as written, in order.
   type(markdown_document), intent(in) :: doc     !< Document.
   integer(I4P),            intent(in) :: heading !< Heading.
   character(:), allocatable           :: title   !< Title.
   integer(I4P)                        :: n       !< A node of its subtree.
   integer(I4P)                        :: up      !< Ancestor.

   title = ''
   n = doc%first_child(heading)
   do while (n /= 0_I4P)
      select case(doc%node_kind(n))
      case(NODE_TEXT, NODE_CODE)
         title = title//escape_html(doc%literal(n))
      case(NODE_HTML_INLINE)
         title = title//doc%literal(n)
      endselect
      if (doc%first_child(n) /= 0_I4P) then
         n = doc%first_child(n)
         cycle
      endif
      up = n
      n = 0_I4P
      do while (up /= heading .and. up /= 0_I4P)
         if (doc%next_sibling(up) /= 0_I4P) then
            n = doc%next_sibling(up)
            exit
         endif
         up = doc%parent(up)
      enddo
   enddo
   title = trim_both(title)
   endfunction heading_title

   function slugify(s) result(slug)
   !< VitePress's `slugify` (@mdit-vue/shared): Latin-1 letters without their accents, control bytes dropped, each run
   !< of white space and ASCII punctuation (and curly quotes) one `-`, none at the ends, `_` before a leading digit,
   !< ASCII lower case.
   character(*), intent(in)  :: s    !< Title.
   character(:), allocatable :: slug !< Slug.
   character(:), allocatable :: u    !< A character, its UTF-8 bytes.
   integer                   :: i    !< Position.
   integer                   :: l    !< Its bytes.
   integer                   :: cp   !< Its code point.
   logical                   :: dash !< A `-` is pending.
   character                 :: c    !< A lowered letter.

   slug = ''
   dash = .false.
   i = 1
   do while (i <= len(s))
      call decode(s, i, cp, l)
      u = s(i:i+l-1)
      i = i + l
      if (cp < 32) cycle ! control
      if (special(cp)) then
         dash = .true.
         cycle
      endif
      if (cp >= 192 .and. cp <= 255) u = latin1_base(cp)
      if (len(u) == 1) then
         if (u >= 'A' .and. u <= 'Z') then
            c = achar(iachar(u) + 32) ! through a variable: szaghi/BARUCH#2 B3
            u = c
         endif
      endif
      if (dash .and. len(slug) > 0) slug = slug//'-'
      dash = .false.
      slug = slug//u
   enddo
   if (len(slug) > 0) then
      if (slug(1:1) >= '0' .and. slug(1:1) <= '9') slug = '_'//slug
   endif
   endfunction slugify

   pure function special(cp) result(is)
   !< True for what `slugify` turns into `-`: white space, ASCII punctuation, curly quotes.
   integer, intent(in) :: cp !< Code point.
   logical             :: is !< Result.
   character           :: c  !< Its byte.

   is = .false.
   if (cp < 128) then
      c = achar(cp) ! a variable: szaghi/BARUCH#2 B3
      is = index(' '//TAB//LF//achar(11)//achar(12)//achar(13)//'~`!@#$%^&*()-_+=[]{}|'//BSLASH//';:"''<>,.?/', c) > 0
   else
      is = cp == 160 .or. cp == 5760 .or. (cp >= 8192 .and. cp <= 8202) .or. cp == 8232 .or. cp == 8233 .or. &
           cp == 8239 .or. cp == 8287 .or. cp == 12288 .or. cp == 65279 .or. &
           cp == 8216 .or. cp == 8217 .or. cp == 8220 .or. cp == 8221
   endif
   endfunction special

   pure function latin1_base(cp) result(u)
   !< A Latin-1 letter (U+00C0 to U+00FF) decomposed, its accent dropped, in lower case; the others (Æ, Ð, Ø, Þ in lower
   !< case) as UTF-8.
   integer, intent(in)       :: cp !< Code point.
   character(:), allocatable :: u  !< Result.
   character(*), parameter   :: BASE = 'aaaaaa?ceeeeiiii?nooooo??uuuuy??aaaaaa?ceeeeiiii?nooooo??uuuuy?y' !< Bases.
   integer                   :: c  !< The character kept.

   u = BASE(cp-191:cp-191)
   if (u /= '?') return
   c = cp
   if (cp == 198 .or. cp == 208 .or. cp == 216 .or. cp == 222) c = cp + 32
   u = utf8_encode(int(c, I4P)) ! not achar into a deferred-length result: szaghi/BARUCH#2 B3
   endfunction latin1_base

   pure subroutine decode(s, i, cp, l)
   !< The code point at `s(i:)` and its UTF-8 bytes (a malformed byte: itself, one byte).
   character(*), intent(in)  :: s  !< Text.
   integer,      intent(in)  :: i  !< Position.
   integer,      intent(out) :: cp !< Code point.
   integer,      intent(out) :: l  !< Bytes.
   integer                   :: b  !< First byte.
   integer                   :: k  !< Continuation byte.

   b = iachar(s(i:i))
   if (b < 128) then
      cp = b
      l = 1
      return
   elseif (b >= 240) then
      l = 4
      cp = iand(b, 7)
   elseif (b >= 224) then
      l = 3
      cp = iand(b, 15)
   elseif (b >= 192) then
      l = 2
      cp = iand(b, 31)
   else
      cp = b
      l = 1
      return
   endif
   if (i + l - 1 > len(s)) then
      cp = b
      l = 1
      return
   endif
   do k=1, l - 1
      cp = cp * 64 + iand(iachar(s(i+k:i+k)), 63)
   enddo
   endsubroutine decode

   pure function lower(s) result(t)
   !< ASCII lower case.
   character(*), intent(in) :: s !< Text.
   character(len(s))        :: t !< Result.
   integer                  :: k !< Position.

   t = s
   do k=1, len(s)
      if (s(k:k) >= 'A' .and. s(k:k) <= 'Z') t(k:k) = achar(iachar(s(k:k)) + 32)
   enddo
   endfunction lower

   pure function trim_both(s) result(t)
   !< A text without leading and trailing spaces and tabs.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: t !< Result.
   integer                   :: a !< First kept.
   integer                   :: b !< Last kept.

   a = verify(s, ' '//TAB)
   if (a == 0) then
      t = ''
      return
   endif
   b = verify(s, ' '//TAB, back=.true.)
   t = s(a:b)
   endfunction trim_both
endmodule baruch_ext_toc
