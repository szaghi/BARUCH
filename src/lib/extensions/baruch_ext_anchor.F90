!< BARUCH, heading anchors `{#id}`: an extension written through the public interface only (plan step 6.4).
module baruch_ext_anchor
!< BARUCH, heading anchors `{#id}`: an extension written through the public interface only (plan step 6.4).
!<
!< VitePress's custom anchors (guide "Markdown Extensions", Header Anchors: markdown-it-attrs 4.3 as VitePress 1.6.4
!< uses it): a heading, ATX or setext, whose text ends with `{#id}` gets that id. The braces hold `#` and the id, spaces
!< allowed around them (`{ #id }`), at the end of the heading's last text, with or without a space before them
!< (`Title{#id}`); written in the source (`\{#id}` is text). Braces with anything else in them are attributes (the
!< attributes extension, step 6.5); `{#}` is text.
!<
!< The tree: the text before the braces loses its trailing spaces and an `anchor` node (`NODE_VP_ANCHOR`, an inline
!< leaf, the heading's last child) holds the id as its literal; the heading gets the named attribute `id`. HTML: the
!< heading's opening tag with its attributes (`<h2 id="custom-anchor">`), the anchor node nothing. Written back as the
!< source wrote it: the spaces before the braces (integer slot 1) and the braces as written (string slot 2). A heading's
!< last text that would read as an anchor (its source escaped the brace) is written with the brace escaped.
!<
!< The module also holds what the attributes extension shares with it: reading a brace block (markdown-it-attrs's
!< `getAttrs`), finding one at the end or at the start of a text, a node's attributes as HTML.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_HEADING, NODE_TEXT
use baruch_html,        only : escape_html
use baruch_writer,      only : escape_markdown
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_anchor_extension
public :: NODE_VP_ANCHOR
public :: brace_attributes, brace_at_end, brace_at_start, unescaped_in_source, html_attributes, istr

integer(I4P), parameter :: NODE_VP_ANCHOR = 1230_I4P !< A heading's anchor (inline, a leaf).
integer(I4P), parameter :: SLOT_SPACES = 1_I4P       !< Integer slot: spaces before the braces in the source.
integer(I4P), parameter :: STRING_BRACES = 2_I4P     !< String slot: the braces as written.
character,    parameter :: TAB = achar(9)            !< Tab.
character,    parameter :: BSLASH = achar(92)        !< Backslash.

type, extends(markdown_extension) :: vp_anchor_extension
   !< Heading anchors: `name()` is "anchor".
   contains
      procedure, pass(self) :: name           => anchor_name
      procedure, pass(self) :: register_kinds => anchor_register_kinds
      procedure, pass(self) :: post_process   => anchor_post_process
      procedure, pass(self) :: write_html     => anchor_write_html
      procedure, pass(self) :: write_markdown => anchor_write_markdown
endtype vp_anchor_extension

contains
   function anchor_name(self) result(name)
   !< Return "anchor".
   class(vp_anchor_extension), intent(in) :: self !< Extension.
   character(:), allocatable              :: name !< Name.

   name = 'anchor'
   endfunction anchor_name

   subroutine anchor_register_kinds(self, doc, stat, errmsg)
   !< Register `anchor`, an inline kind.
   class(vp_anchor_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_ANCHOR, 'anchor', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine anchor_register_kinds

   subroutine anchor_post_process(self, doc, stat, errmsg)
   !< A heading whose last text ends with `{#id}` gets the id; the braces become an anchor node.
   class(vp_anchor_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.
   integer(I4P)                              :: h      !< A heading.
   integer(I4P)                              :: text   !< Its last text.
   integer(I4P)                              :: anchor !< The new node.
   integer(I4P)                              :: a      !< The brace's position in the text.
   integer(I4P)                              :: b      !< The text kept: `s(1:b)`.
   character(:), allocatable                 :: s      !< The text.
   character(:), allocatable                 :: id     !< The id.

   do h=1_I4P, doc%last_node()
      if (.not. doc%is_node(h)) cycle
      if (doc%node_kind(h) /= NODE_HEADING) cycle
      text = doc%last_child(h)
      if (text == 0_I4P) cycle
      if (doc%node_kind(text) /= NODE_TEXT) cycle
      s = doc%literal(text)
      a = brace_at_end(s)
      if (a == 0_I4P) cycle
      if (.not. unescaped_in_source(doc, text, s, a)) cycle
      id = lone_id(s(a:))
      if (len(id) == 0) cycle
      anchor = doc%new_node(NODE_VP_ANCHOR, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      b = a - 1_I4P
      do while (b > 0_I4P)
         if (s(b:b) /= ' ' .and. s(b:b) /= TAB) exit
         b = b - 1_I4P
      enddo
      call doc%set_literal(anchor, id)
      call doc%set_string_slot(anchor, STRING_BRACES, s(a:))
      call doc%set_int_slot(anchor, SLOT_SPACES, a - 1_I4P - b)
      if (doc%span_last(text) >= doc%span_first(text) .and. doc%span_first(text) > 0_I4P) &
         call doc%set_span(anchor, doc%span_last(text) - (len(s, kind=I4P) - a), doc%span_last(text))
      call doc%insert_after(text, anchor, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      if (b > 0_I4P) then
         call doc%set_literal(text, s(1:b))
         if (doc%span_first(text) > 0_I4P) &
            call doc%set_span(text, doc%span_first(text), doc%span_first(text) + b - 1_I4P)
      else
         call doc%unlink(text, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
      call doc%set_attribute(h, 'id', id, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine anchor_post_process

   subroutine anchor_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A heading with an anchor: its opening tag with its attributes; the anchor nothing.
   class(vp_anchor_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: html     !< HTML.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.

   html = ''
   handled = .false.
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_ANCHOR)
      handled = .true.
   case(NODE_HEADING)
      if (.not. entering .or. doc%last_child(node) == 0_I4P) return
      if (doc%node_kind(doc%last_child(node)) /= NODE_VP_ANCHOR) return
      handled = .true.
      html = '<h'//istr(doc%heading_level(node))//html_attributes(doc, node)//'>'
   endselect
   endsubroutine anchor_write_html

   subroutine anchor_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The braces as the source wrote them; a heading's last text that would read as an anchor, its brace escaped.
   class(vp_anchor_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: markdown !< Markdown.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.
   character(:), allocatable                 :: s        !< A text.
   integer(I4P)                              :: a        !< Its brace.

   markdown = ''
   handled = .false.
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_ANCHOR)
      handled = .true.
      if (entering) markdown = repeat(' ', max(0_I4P, doc%int_slot(node, SLOT_SPACES)))// &
                               doc%string_slot(node, STRING_BRACES)
   case(NODE_TEXT)
      if (doc%next_sibling(node) /= 0_I4P .or. doc%parent(node) == 0_I4P) return
      if (doc%node_kind(doc%parent(node)) /= NODE_HEADING) return
      s = doc%literal(node)
      a = brace_at_end(s)
      if (a == 0_I4P) return
      if (len(lone_id(s(a:))) == 0) return
      handled = .true.
      if (entering) markdown = escape_markdown(s(1:a-1))//BSLASH//escape_markdown(s(a:))
   endselect
   endsubroutine anchor_write_markdown

   ! shared with the attributes extension
   function brace_at_end(s) result(a)
   !< The position of a brace block ending a text (markdown-it-attrs's end rule: its last `{`, then no `}` before the
   !< final `}`, at least `{b}`, at least `{.b}` for a class or an id), 0 if none.
   character(*), intent(in) :: s !< Text.
   integer(I4P)             :: a !< Position of its `{`.

   a = 0_I4P
   if (len(s) < 3) return
   if (s(len(s):len(s)) /= '}') return
   a = index(s, '{', back=.true.)
   if (a == 0_I4P) return
   if (.not. valid_braces(s(a:))) a = 0_I4P
   endfunction brace_at_end

   function brace_at_start(s) result(b)
   !< The end of a brace block starting a text (markdown-it-attrs's start rule), 0 if none.
   character(*), intent(in) :: s !< Text.
   integer(I4P)             :: b !< Position of its `}`.

   b = 0_I4P
   if (len(s) < 3) return
   if (s(1:1) /= '{') return
   b = index(s, '}')
   if (b == 0_I4P) return
   if (index(s(2:b-1), '{') > 0) then
      b = 0_I4P
      return
   endif
   if (b < len(s)) then
      if (s(b+1:b+1) == '}') then
         b = 0_I4P
         return
      endif
   endif
   if (.not. valid_braces(s(1:b))) b = 0_I4P
   endfunction brace_at_start

   pure function valid_braces(s) result(valid)
   !< True for a brace block markdown-it-attrs reads: `{...}`, no brace inside, at least three bytes, four when it
   !< starts with `.` or `#`.
   character(*), intent(in) :: s     !< Braces.
   logical                  :: valid !< Result.

   valid = .false.
   if (len(s) < 3) return
   if (s(1:1) /= '{' .or. s(len(s):len(s)) /= '}') return
   if (scan(s(2:len(s)-1), '{}') > 0) return
   valid = .true.
   if (s(2:2) == '.' .or. s(2:2) == '#') valid = len(s) >= 4
   endfunction valid_braces

   subroutine brace_attributes(s, names, values, n)
   !< The attributes of a brace block, as markdown-it-attrs's `getAttrs` reads them: `.class`, `#id`, `key=value`,
   !< `key="value with spaces"`, separated by spaces; a key's disallowed bytes skipped.
   character(*),              intent(in)  :: s         !< Braces.
   character(:), allocatable, intent(out) :: names(:)  !< Names.
   character(:), allocatable, intent(out) :: values(:) !< Values.
   integer(I4P),              intent(out) :: n         !< Attributes.
   character(:), allocatable              :: key       !< Key being read.
   character(:), allocatable              :: value     !< Value being read.
   logical                                :: in_key    !< Reading a key.
   logical                                :: quoted    !< Inside quotes.
   integer                                :: i         !< Position.
   character                              :: c         !< Byte.

   allocate(character(len(s) + 10) :: names(len(s)), values(len(s))) ! a key may be longer than the braces (`class`)
   n = 0_I4P
   key = ''
   value = ''
   in_key = .true.
   quoted = .false.
   i = 1
   do while (i < len(s))
      i = i + 1
      c = s(i:i)
      if (c == '}' .and. i == len(s)) then
         if (len(key) > 0) call push
         exit
      endif
      if (c == '=' .and. in_key) then
         in_key = .false.
         cycle
      endif
      if (c == '.' .and. len(key) == 0) then
         if (s(i+1:i+1) == '.') then
            key = 'css-module'
            i = i + 1
         else
            key = 'class'
         endif
         in_key = .false.
         cycle
      endif
      if (c == '#' .and. len(key) == 0) then
         key = 'id'
         in_key = .false.
         cycle
      endif
      if (c == '"' .and. len(value) == 0 .and. .not. quoted) then
         quoted = .true.
         cycle
      endif
      if (c == '"' .and. quoted) then
         quoted = .false.
         cycle
      endif
      if (c == ' ' .and. .not. quoted) then
         if (len(key) == 0) cycle
         call push
         cycle
      endif
      if (in_key .and. index(TAB//achar(10)//achar(12)//' />"''=', c) > 0) cycle
      if (in_key) then
         key = key//c
      else
         value = value//c
      endif
   enddo

   contains
      subroutine push
      !< Keep the pair read, start the next.
      n = n + 1_I4P
      names(n) = key
      values(n) = value
      key = ''
      value = ''
      in_key = .true.
      endsubroutine push
   endsubroutine brace_attributes

   function unescaped_in_source(doc, text, s, a) result(ok)
   !< True if the brace at `s(a:)`, the end of a text's literal, is written so in the source (through the text's span):
   !< the source ends with those bytes and no backslash escapes the brace.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: text !< Text node.
   character(*),            intent(in) :: s    !< Its literal.
   integer(I4P),            intent(in) :: a    !< The brace.
   logical                             :: ok   !< Result.
   integer(I4P)                        :: first !< The brace in the source.

   ok = .true.
   if (doc%span_first(text) < 1_I4P .or. doc%span_last(text) > doc%source_length()) return ! built by hand
   first = doc%span_last(text) - (len(s, kind=I4P) - a)
   ok = .false.
   if (first < 1_I4P) return
   if (doc%source_slice(first, doc%span_last(text)) /= s(a:)) return
   if (first > 1_I4P) then
      if (doc%source_slice(first - 1_I4P, first - 1_I4P) == BSLASH) return
   endif
   ok = .true.
   endfunction unescaped_in_source

   function html_attributes(doc, node) result(html)
   !< A node's named attributes as HTML attributes, ` name="value"` each.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Node.
   character(:), allocatable           :: html !< Attributes.
   integer(I4P)                        :: i    !< Attribute.

   html = ''
   do i=1_I4P, doc%attributes_number(node)
      html = html//' '//doc%attribute_name(node, i)//'="'//escape_html(doc%attribute_value(node, i))//'"'
   enddo
   endfunction html_attributes

   pure function istr(i) result(s)
   !< An integer as text.
   integer(I4P), intent(in)  :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(24)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction istr

   ! private
   function lone_id(s) result(id)
   !< The id of a brace block holding `#id` alone (spaces around allowed), empty otherwise.
   character(*), intent(in)  :: s     !< Braces.
   character(:), allocatable :: id    !< Id.
   character(:), allocatable :: names(:)  !< Names.
   character(:), allocatable :: values(:) !< Values.
   integer(I4P)              :: n     !< Attributes.

   id = ''
   call brace_attributes(s, names, values, n)
   if (n /= 1_I4P) return
   if (trim(names(1)) /= 'id' .or. len_trim(values(1)) == 0) return
   if (len_trim(names(1)) /= 2) return
   id = trim(values(1))
   endfunction lone_id
endmodule baruch_ext_anchor
