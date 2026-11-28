!< BARUCH, `<<<` snippet imports and `<!--@include:-->` as nodes: an extension through the public interface only (6.6).
module baruch_ext_import
!< BARUCH, `<<<` snippet imports and `<!--@include:-->` as nodes: an extension through the public interface only (6.6).
!<
!< VitePress's two ways of pulling a file into a page (guide "Markdown Extensions": Import Code Snippets, Markdown File
!< Inclusion), recorded and never resolved: BARUCH reads no file. Both are written back as the source wrote them.
!<
!< - A **snippet import**: a line starting with `<<<` (at most three spaces before it; it does not interrupt a
!<   paragraph), then the path and its options, as VitePress 1.6.4's snippet rule reads them: `<<< @/path/file.ext`, a
!<   region `#name`, braces with the lines to highlight and the language (`{2,4-6 ts}`, `{fortran}`), a title `[...]`.
!<   The tree: a `snippet` block leaf (`NODE_VP_SNIPPET`), its line its literal, the named attributes `path`,
!<   `region`, `lines`, `lang`, `attrs`, `title` (those written). HTML: a `div` of class `vp-snippet` with them as
!<   `data-*` attributes (VitePress writes the file's content, highlighted).
!< - A **file inclusion**: a line holding `<!--@include: path-->` alone (spaces allowed inside the comment and around
!<   it; at most three spaces before it; it interrupts a paragraph, as the HTML comment it is). The tree: an `include`
!<   block leaf (`NODE_VP_INCLUDE`), its line its literal, the named attributes `path`, `region` (`#name`), `lines` (the
!<   `{start,end}` range). HTML: the comment, as markdown-it writes it (VitePress replaces it, before Markdown is read,
!<   with the file's content). An include inside a paragraph's text stays the core's raw HTML.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_html,        only : escape_html
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_import_extension
public :: NODE_VP_SNIPPET, NODE_VP_INCLUDE

integer(I4P), parameter :: NODE_VP_SNIPPET = 1250_I4P !< A snippet import (block, a leaf).
integer(I4P), parameter :: NODE_VP_INCLUDE = 1251_I4P !< A file inclusion (block, a leaf).
character,    parameter :: TAB = achar(9)  !< Tab.
character,    parameter :: LF = achar(10)  !< Line feed.
character(*), parameter :: REGION_BYTES = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-' !< Of a region.

type, extends(markdown_extension) :: vp_import_extension
   !< Snippet imports and file inclusions: `name()` is "import".
   contains
      procedure, pass(self) :: name                 => import_name
      procedure, pass(self) :: register_kinds       => import_register_kinds
      procedure, pass(self) :: block_start          => import_block_start
      procedure, pass(self) :: write_html           => import_write_html
      procedure, pass(self) :: write_markdown       => import_write_markdown
      procedure, pass(self) :: interrupts_paragraph => import_interrupts_paragraph
endtype vp_import_extension

contains
   function import_name(self) result(name)
   !< Return "import".
   class(vp_import_extension), intent(in) :: self !< Extension.
   character(:), allocatable              :: name !< Name.

   name = 'import'
   endfunction import_name

   subroutine import_register_kinds(self, doc, stat, errmsg)
   !< Register `snippet` and `include`, block kinds.
   class(vp_import_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_SNIPPET, 'snippet', inline=.false., stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_VP_INCLUDE, 'include', inline=.false., stat=stat, errmsg=errmsg)
   endsubroutine import_register_kinds

   subroutine import_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                                 paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< A snippet line (not after an open paragraph) or an include line.
   class(vp_import_extension), intent(in)    :: self               !< Extension.
   type(markdown_document),    intent(inout) :: doc                !< Document.
   character(*),               intent(in)    :: line               !< The line.
   integer(I4P),               intent(in)    :: line_number        !< Its number.
   integer(I4P),               intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),               intent(in)    :: column             !< Its column.
   integer(I4P),               intent(in)    :: indent             !< White space columns.
   integer(I4P),               intent(in)    :: container          !< Container.
   integer(I4P),               intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),               intent(in)    :: paragraph_first(:) !< Its lines' first bytes.
   integer(I4P),               intent(in)    :: paragraph_last(:)  !< Their last bytes.
   integer(I4P),               intent(out)   :: node               !< New block.
   integer(I4P),               intent(out)   :: consumed           !< Bytes taken.
   integer(I4P),               intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),               intent(inout) :: stat               !< Status.
   character(:), allocatable,  intent(inout) :: errmsg             !< Message.
   character(:), allocatable                 :: s                  !< The line from its first non-blank byte.
   integer(I4P)                              :: p                  !< Position.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [line_number, column, container, size(paragraph_first, kind=I4P), &
                        size(paragraph_last, kind=I4P)])
   endassociate
   if (indent >= 4_I4P) return
   p = offset
   do while (p <= len(line, kind=I4P))
      if (line(p:p) /= ' ' .and. line(p:p) /= TAB) exit
      p = p + 1_I4P
   enddo
   s = trim_right(line(p:))
   if (len(s) >= 3) then
      if (s(1:3) == '<<<' .and. paragraph == 0_I4P) then
         node = doc%new_node(NODE_VP_SNIPPET, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         call doc%set_literal(node, trim_right(line(offset:))) ! its indentation kept: written back byte for byte
         call snippet_attributes(doc, node, trim_left(s(4:)), stat, errmsg)
         consumed = len(line, kind=I4P) - offset + 1_I4P
         return
      endif
   endif
   if (include_path(s) /= '') then
      node = doc%new_node(NODE_VP_INCLUDE, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_literal(node, trim_right(line(offset:)))
      call include_attributes(doc, node, include_path(s), stat, errmsg)
      consumed = len(line, kind=I4P) - offset + 1_I4P
   endif
   endsubroutine import_block_start

   function import_interrupts_paragraph(self, kind) result(interrupts)
   !< True for an include (an HTML comment), false for a snippet.
   class(vp_import_extension), intent(in) :: self       !< Extension.
   integer(I4P),               intent(in) :: kind       !< Kind.
   logical                                :: interrupts !< Result.

   interrupts = kind == NODE_VP_INCLUDE
   endfunction import_interrupts_paragraph

   subroutine import_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A snippet as a `div.vp-snippet` with its options as data attributes; an include as its comment.
   class(vp_import_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: html     !< HTML.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.
   character(*), parameter                   :: KEYS(5) = ['path  ', 'region', 'lines ', 'lang  ', 'title '] !< Data.
   character(:), allocatable                 :: v        !< A value.
   logical                                   :: found    !< It is there.
   integer                                   :: k        !< Key.

   html = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_SNIPPET)
      handled = .true.
      if (.not. entering) return
      html = '<div class="vp-snippet"'
      do k=1, size(KEYS)
         v = doc%attribute(node, trim(KEYS(k)), found)
         if (found .and. len(v) > 0) html = html//' data-'//trim(KEYS(k))//'="'//escape_html(v)//'"'
      enddo
      html = html//'></div>'//LF
   case(NODE_VP_INCLUDE)
      handled = .true.
      if (entering) html = trim_left(doc%literal(node))//LF
   case default
      handled = .false.
   endselect
   endsubroutine import_write_html

   subroutine import_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The line as the source wrote it.
   class(vp_import_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: markdown !< Markdown.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = doc%node_kind(node) == NODE_VP_SNIPPET .or. doc%node_kind(node) == NODE_VP_INCLUDE
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (handled .and. entering) markdown = doc%literal(node)//LF
   endsubroutine import_write_markdown

   ! private
   subroutine snippet_attributes(doc, node, raw, stat, errmsg)
   !< A snippet's options, as VitePress's `rawPathRegexp` reads them: the path, a region `#name`, braces with the lines
   !< (`1,3-5`), the language and attributes, a title `[...]`.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: node   !< Snippet.
   character(*),              intent(in)    :: raw    !< What follows `<<<`, trimmed.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   character(:), allocatable                :: r      !< What is left to read.
   character(:), allocatable                :: inner  !< Inside the braces.
   character(:), allocatable                :: word   !< A word of it.
   integer                                  :: a, b   !< Positions.
   integer                                  :: w      !< Word.

   r = raw
   if (len(r) > 2) then ! the title, `[...]` at the end
      if (r(len(r):len(r)) == ']') then
         a = index(r, '}', back=.true.)
         b = index(r(a+1:), '[')
         if (b > 0) then
            b = a + b
            if (b > 1 .and. b < len(r) - 1) then
               call put('title', r(b+1:len(r)-1))
               r = trim_right(r(1:b-1))
            endif
         endif
      endif
   endif
   if (len(r) > 2) then ! the braces at the end: lines, language, attributes
      if (r(len(r):len(r)) == '}') then
         a = index(r, '{', back=.true.)
         if (a > 1) then
            inner = r(a+1:len(r)-1)
            r = trim_right(r(1:a-1))
            w = 0
            do while (len(inner) > 0)
               inner = trim_left(inner)
               b = index(inner//' ', ' ')
               word = inner(1:b-1)
               inner = inner(b:)
               if (len(word) == 0) exit
               w = w + 1
               if (w == 1 .and. verify(word, '0123456789,-') == 0 .and. scan(word(1:1), '0123456789') > 0) then
                  call put('lines', word)
                  w = 0 ! the language may follow
                  cycle
               endif
               if (w == 1) call put('lang', word)
               if (w == 2) call put('attrs', word)
            enddo
         endif
      endif
   endif
   a = index(r, '#', back=.true.) ! the region, `#name` at the end of the path
   if (a > 1) then
      if (len(r) > a .and. verify(r(a+1:), REGION_BYTES) == 0) then
         call put('region', r(a+1:))
         r = r(1:a-1)
      endif
   endif
   call put('path', r)

   contains
      subroutine put(key, value)
      !< Set an attribute when the value is not empty.
      character(*), intent(in) :: key   !< Name.
      character(*), intent(in) :: value !< Value.

      if (len(value) == 0 .or. stat /= BARUCH_OK) return
      call doc%set_attribute(node, key, value, stat=stat, errmsg=errmsg)
      endsubroutine put
   endsubroutine snippet_attributes

   function include_path(s) result(spec)
   !< What an include comment holding the whole line names (`<!--@include: spec-->`, trimmed), empty if not one.
   character(*), intent(in)  :: s    !< The line, trimmed on the right, from its first non-blank byte.
   character(:), allocatable :: spec !< What it names.
   integer                   :: p    !< Position.
   integer                   :: e    !< Its `-->`.

   spec = ''
   if (len(s) < 16) return
   if (s(1:4) /= '<!--') return
   e = index(s, '-->')
   if (e /= len(s) - 2) return
   p = 5
   do while (p < e)
      if (s(p:p) /= ' ' .and. s(p:p) /= TAB .and. s(p:p) /= LF) exit
      p = p + 1
   enddo
   if (p + 8 > e) return
   if (s(p:p+8) /= '@include:') return
   spec = trim_left(trim_right(s(p+9:e-1)))
   endfunction include_path

   subroutine include_attributes(doc, node, spec, stat, errmsg)
   !< An include's path, region (`#name`) and range (`{start,end}` at the end), as VitePress reads them.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: node   !< Include.
   character(*),              intent(in)    :: spec   !< What it names.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   character(:), allocatable                :: path   !< The path.
   integer                                  :: a, b   !< Positions.
   integer                                  :: cut    !< Bytes of the region and the range.

   path = spec
   cut = 0
   if (len(spec) >= 3) then ! the range
      if (spec(len(spec):) == '}') then
         a = index(spec, '{', back=.true.)
         if (a > 0) then
            if (verify(spec(a+1:len(spec)-1), '0123456789,') == 0 .and. &
                count_char(spec(a+1:len(spec)-1), ',') == 1) then
               call doc%set_attribute(node, 'lines', spec(a+1:len(spec)-1), stat=stat, errmsg=errmsg)
               cut = len(spec) - a + 1
            endif
         endif
      endif
   endif
   a = index(spec, '#') ! the region: the first `#name`
   if (a > 0 .and. stat == BARUCH_OK) then
      b = a
      do while (b < len(spec))
         if (verify(spec(b+1:b+1), REGION_BYTES) /= 0) exit
         b = b + 1
      enddo
      if (b > a) then
         call doc%set_attribute(node, 'region', spec(a+1:b), stat=stat, errmsg=errmsg)
         cut = cut + b - a + 1
      endif
   endif
   if (stat /= BARUCH_OK) return
   path = spec(1:len(spec)-cut)
   call doc%set_attribute(node, 'path', path, stat=stat, errmsg=errmsg)
   endsubroutine include_attributes

   pure function count_char(s, c) result(n)
   !< The occurrences of a byte.
   character(*), intent(in) :: s !< Text.
   character,    intent(in) :: c !< Byte.
   integer                  :: n !< Count.
   integer                  :: k !< Position.

   n = 0
   do k=1, len(s)
      if (s(k:k) == c) n = n + 1
   enddo
   endfunction count_char

   pure function trim_left(s) result(t)
   !< A text without its leading spaces and tabs.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: t !< Result.
   integer                   :: k !< First kept.

   k = verify(s, ' '//TAB)
   if (k == 0) then
      t = ''
   else
      t = s(k:)
   endif
   endfunction trim_left

   pure function trim_right(s) result(t)
   !< A text without its trailing spaces and tabs.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: t !< Result.
   integer                   :: k !< Last kept.

   k = verify(s, ' '//TAB, back=.true.)
   t = s(1:k)
   endfunction trim_right
endmodule baruch_ext_import
