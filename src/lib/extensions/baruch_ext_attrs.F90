!< BARUCH, `{.class}` attributes: an extension written through the public interface only (plan step 6.5).
module baruch_ext_attrs
!< BARUCH, `{.class}` attributes: an extension written through the public interface only (plan step 6.5).
!<
!< markdown-it-attrs 4.3 (always on in VitePress 1.6.4), as the owner's pages use it: braces holding `.class`, `#id`,
!< `key=value` or `key="a value"`, separated by spaces, give attributes to
!<
!< - an inline element they directly follow: emphasis, strong emphasis, a code span, a link, an image
!<   (`![Figure](/f.svg){.figure}`, `*word*{.x}`); several braces in a row all apply;
!< - the paragraph or heading whose text they end (`A lead paragraph {.lead}`, with or without a space before them; of
!<   several braces at the end, the last), or the list item whose first block that is (markdown-it-attrs gives them to
!<   the item).
!<
!< Braces need at least one byte inside (two for `.x` and `#x`), no brace inside, and must be written so in the
!< source (`\{.x}` is text). Braces anywhere else are text.
!<
!< The tree: an `attributes` node (`NODE_VP_ATTRS`, an inline leaf, the braces as written its literal, integer slot 1
!< the spaces before them) after the element, or the block's last child; the element, block or item gets the named
!< attributes (`class` values joined by spaces). HTML: that node's opening tag with its named attributes (an image's
!< `<img>` written whole, its alt text plain); the attributes node nothing. Written back as the source wrote it; a text
!< that would read as attributes (its source escaped the brace) is written with the brace escaped.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_PARAGRAPH, NODE_HEADING, NODE_ITEM, NODE_LIST, NODE_TEXT, NODE_CODE, NODE_EMPH, &
                               NODE_STRONG, NODE_LINK, NODE_IMAGE, NODE_SOFTBREAK, NODE_LINEBREAK
use baruch_html,        only : escape_html, escape_href
use baruch_writer,      only : escape_markdown
use baruch_ext_anchor,  only : brace_attributes, brace_at_end, brace_at_start, unescaped_in_source, html_attributes, &
                               istr
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_attrs_extension
public :: NODE_VP_ATTRS

integer(I4P), parameter :: NODE_VP_ATTRS = 1240_I4P !< Attributes (inline, a leaf).
integer(I4P), parameter :: SLOT_SPACES = 1_I4P      !< Integer slot: spaces before the braces in the source.
character,    parameter :: TAB = achar(9)           !< Tab.
character,    parameter :: BSLASH = achar(92)       !< Backslash.

type, extends(markdown_extension) :: vp_attrs_extension
   !< Attributes: `name()` is "attrs".
   contains
      procedure, pass(self) :: name           => attrs_name
      procedure, pass(self) :: register_kinds => attrs_register_kinds
      procedure, pass(self) :: post_process   => attrs_post_process
      procedure, pass(self) :: write_html     => attrs_write_html
      procedure, pass(self) :: write_markdown => attrs_write_markdown
endtype vp_attrs_extension

contains
   function attrs_name(self) result(name)
   !< Return "attrs".
   class(vp_attrs_extension), intent(in) :: self !< Extension.
   character(:), allocatable             :: name !< Name.

   name = 'attrs'
   endfunction attrs_name

   subroutine attrs_register_kinds(self, doc, stat, errmsg)
   !< Register `attributes`, an inline kind.
   class(vp_attrs_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_ATTRS, 'attributes', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine attrs_register_kinds

   subroutine attrs_post_process(self, doc, stat, errmsg)
   !< Braces after an inline element, then braces ending a paragraph or a heading, become attributes.
   class(vp_attrs_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   integer(I4P)                             :: n      !< A node.
   integer(I4P)                             :: last   !< The highest node before the pass.
   integer(I4P)                             :: text   !< A text.
   integer(I4P)                             :: target !< Who gets the attributes.
   integer(I4P)                             :: a, b   !< Bounds of braces.
   character(:), allocatable                :: s      !< A text's literal.

   last = doc%last_node()
   do n=1_I4P, last ! braces after an inline element
      if (.not. doc%is_node(n)) cycle
      if (.not. element(doc%node_kind(n))) cycle
      do
         text = doc%next_sibling(n)
         if (text == 0_I4P) exit
         if (doc%node_kind(text) == NODE_VP_ATTRS) then ! braces already taken: the next text
            text = doc%next_sibling(text)
            if (text == 0_I4P) exit
         endif
         if (doc%node_kind(text) /= NODE_TEXT) exit
         s = doc%literal(text)
         b = brace_at_start(s)
         if (b == 0_I4P) exit
         if (doc%span_first(text) > 0_I4P .and. doc%span_first(text) <= doc%source_length()) then
            if (doc%source_slice(doc%span_first(text), doc%span_first(text)) /= '{') exit ! escaped
         endif
         call attach(doc, n, doc%prev_sibling(text), text, s(1:b), 0_I4P, stat, errmsg)
         if (stat /= BARUCH_OK) return
         if (b < len(s, kind=I4P)) then
            call doc%set_literal(text, s(b+1:))
            if (doc%span_first(text) > 0_I4P) call doc%set_span(text, doc%span_first(text) + b, doc%span_last(text))
         else
            call doc%unlink(text, stat=stat, errmsg=errmsg)
            if (stat /= BARUCH_OK) return
         endif
      enddo
   enddo
   do n=1_I4P, last ! braces ending a paragraph or a heading
      if (.not. doc%is_node(n)) cycle
      if (doc%node_kind(n) /= NODE_PARAGRAPH .and. doc%node_kind(n) /= NODE_HEADING) cycle
      text = doc%last_child(n)
      if (text == 0_I4P) cycle
      if (doc%node_kind(text) /= NODE_TEXT) cycle
      s = doc%literal(text)
      a = brace_at_end(s)
      if (a == 0_I4P) cycle
      if (.not. unescaped_in_source(doc, text, s, a)) cycle
      target = n
      if (doc%parent(n) /= 0_I4P .and. doc%prev_sibling(n) == 0_I4P) then
         if (doc%node_kind(doc%parent(n)) == NODE_ITEM) target = doc%parent(n)
      endif
      b = a - 1_I4P
      do while (b > 0_I4P)
         if (s(b:b) /= ' ' .and. s(b:b) /= TAB) exit
         b = b - 1_I4P
      enddo
      call attach(doc, target, text, 0_I4P, s(a:), a - 1_I4P - b, stat, errmsg)
      if (stat /= BARUCH_OK) return
      if (doc%span_last(text) >= doc%span_first(text) .and. doc%span_first(text) > 0_I4P) &
         call doc%set_span(doc%next_sibling(text), doc%span_last(text) - (len(s, kind=I4P) - a), doc%span_last(text))
      if (b > 0_I4P) then
         call doc%set_literal(text, s(1:b))
         if (doc%span_first(text) > 0_I4P) &
            call doc%set_span(text, doc%span_first(text), doc%span_first(text) + b - 1_I4P)
      else
         call doc%unlink(text, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
   enddo
   endsubroutine attrs_post_process

   subroutine attrs_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A node with attributes: its opening tag with them; inside an image with attributes, nothing (its alt text is
   !< written whole); the attributes node nothing.
   class(vp_attrs_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: html     !< HTML.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   integer(I4P)                             :: k        !< Kind.

   html = ''
   handled = .false.
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   k = doc%node_kind(node)
   if (k == NODE_VP_ATTRS) then
      handled = .true.
      return
   endif
   if (doc%kind_is_inline(k)) then
      if (in_marked_image(doc, node)) then
         handled = .true.
         return
      endif
   endif
   if (.not. marked(doc, node)) return
   select case(k)
   case(NODE_PARAGRAPH)
      handled = .true.
      if (in_tight_list(doc, node)) return
      if (entering) then
         html = '<p'//html_attributes(doc, node)//'>'
      else
         html = '</p>'//achar(10)
      endif
   case(NODE_HEADING)
      if (.not. entering) return
      handled = .true.
      html = '<h'//istr(doc%heading_level(node))//html_attributes(doc, node)//'>'
   case(NODE_ITEM)
      if (.not. entering) return
      handled = .true.
      html = '<li'//html_attributes(doc, node)//'>'
   case(NODE_EMPH, NODE_STRONG)
      if (.not. entering) return
      handled = .true.
      html = merge('<em    ', '<strong', k == NODE_EMPH)
      html = trim(html)//html_attributes(doc, node)//'>'
   case(NODE_CODE)
      handled = .true.
      html = '<code'//html_attributes(doc, node)//'>'//escape_html(doc%literal(node))//'</code>'
   case(NODE_LINK)
      if (.not. entering) return
      handled = .true.
      html = '<a href="'//escape_href(doc%destination(node))//'"'
      if (len(doc%title(node)) > 0) html = html//' title="'//escape_html(doc%title(node))//'"'
      html = html//html_attributes(doc, node)//'>'
   case(NODE_IMAGE)
      handled = .true.
      if (.not. entering) return
      html = '<img src="'//escape_href(doc%destination(node))//'" alt="'//escape_html(plain_text(doc, node))//'"'
      if (len(doc%title(node)) > 0) html = html//' title="'//escape_html(doc%title(node))//'"'
      html = html//html_attributes(doc, node)//' />'
   endselect
   endsubroutine attrs_write_html

   subroutine attrs_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The braces as the source wrote them; a text that would read as attributes, its brace escaped.
   class(vp_attrs_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering.
   character(:), allocatable, intent(out)   :: markdown !< Markdown.
   logical,                   intent(out)   :: handled  !< Mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.
   character(:), allocatable                :: s        !< A text.
   integer(I4P)                             :: a        !< Its brace.
   integer(I4P)                             :: up       !< Its parent.
   logical                                  :: start    !< It starts a line.

   markdown = ''
   handled = .false.
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   select case(doc%node_kind(node))
   case(NODE_VP_ATTRS)
      handled = .true.
      if (entering) markdown = repeat(' ', max(0_I4P, doc%int_slot(node, SLOT_SPACES)))//doc%literal(node)
   case(NODE_TEXT)
      s = doc%literal(node)
      a = 0_I4P
      if (doc%prev_sibling(node) /= 0_I4P) then ! after an element: braces starting it
         if (element(doc%node_kind(doc%prev_sibling(node)))) then
            if (brace_at_start(s) > 0_I4P) a = 1_I4P
         endif
      endif
      up = doc%parent(node)
      if (a == 0_I4P .and. doc%next_sibling(node) == 0_I4P .and. up /= 0_I4P) then ! ending a block
         if (doc%node_kind(up) == NODE_PARAGRAPH .or. doc%node_kind(up) == NODE_HEADING) a = brace_at_end(s)
      endif
      if (a == 0_I4P) return
      handled = .true.
      if (.not. entering) return
      start = doc%prev_sibling(node) == 0_I4P
      if (.not. start) start = doc%node_kind(doc%prev_sibling(node)) == NODE_SOFTBREAK .or. &
                               doc%node_kind(doc%prev_sibling(node)) == NODE_LINEBREAK
      if (a > 1_I4P) then
         markdown = escape_markdown(s(1:a-1), line_start=start)//BSLASH//escape_markdown(s(a:))
      else
         markdown = BSLASH//escape_markdown(s)
      endif
   endselect
   endsubroutine attrs_write_markdown

   ! private
   subroutine attach(doc, target, before, after, braces, spaces, stat, errmsg)
   !< Make an attributes node of braces, linked after `before` (or before `after`), and give their attributes to
   !< `target` (`class` values joined).
   type(markdown_document),   intent(inout) :: doc       !< Document.
   integer(I4P),              intent(in)    :: target    !< Who gets the attributes.
   integer(I4P),              intent(in)    :: before    !< The node it follows, 0 if `after` is given.
   integer(I4P),              intent(in)    :: after     !< The node it precedes, when `before` is 0.
   character(*),              intent(in)    :: braces    !< The braces.
   integer(I4P),              intent(in)    :: spaces    !< Spaces before them.
   integer(I4P),              intent(inout) :: stat      !< Status.
   character(:), allocatable, intent(inout) :: errmsg    !< Message.
   character(:), allocatable                :: names(:)  !< Names.
   character(:), allocatable                :: values(:) !< Values.
   character(:), allocatable                :: v         !< A value.
   integer(I4P)                             :: n         !< Attributes.
   integer(I4P)                             :: node      !< The new node.
   integer(I4P)                             :: i         !< Counter.
   logical                                  :: found     !< An attribute present.

   node = doc%new_node(NODE_VP_ATTRS, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_literal(node, braces)
   call doc%set_int_slot(node, SLOT_SPACES, spaces)
   if (before /= 0_I4P) then
      call doc%insert_after(before, node, stat=stat, errmsg=errmsg)
   else
      call doc%insert_before(after, node, stat=stat, errmsg=errmsg)
   endif
   if (stat /= BARUCH_OK) return
   call brace_attributes(braces, names, values, n)
   do i=1_I4P, n
      if (trim(names(i)) == 'class') then
         v = doc%attribute(target, 'class', found)
         if (found .and. len(v) > 0) then
            call doc%set_attribute(target, 'class', v//' '//trim(values(i)), stat=stat, errmsg=errmsg)
         else
            call doc%set_attribute(target, 'class', trim(values(i)), stat=stat, errmsg=errmsg)
         endif
      else
         call doc%set_attribute(target, trim(names(i)), trim(values(i)), stat=stat, errmsg=errmsg)
      endif
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine attach

   pure function element(kind) result(is)
   !< True for an inline element braces can follow.
   integer(I4P), intent(in) :: kind !< Kind.
   logical                  :: is   !< Result.

   is = kind == NODE_EMPH .or. kind == NODE_STRONG .or. kind == NODE_CODE .or. kind == NODE_LINK .or. &
        kind == NODE_IMAGE
   endfunction element

   function marked(doc, node) result(is)
   !< True if a node got attributes from braces: an element followed by an attributes node, a block ending with one,
   !< an item whose first block ends with one and that holds the attributes.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Node.
   logical                             :: is   !< Result.
   integer(I4P)                        :: c    !< A child.

   is = .false.
   select case(doc%node_kind(node))
   case(NODE_EMPH, NODE_STRONG, NODE_CODE, NODE_LINK, NODE_IMAGE)
      c = doc%next_sibling(node)
      if (c /= 0_I4P) is = doc%node_kind(c) == NODE_VP_ATTRS
   case(NODE_PARAGRAPH, NODE_HEADING)
      if (doc%attributes_number(node) == 0_I4P) return
      c = doc%last_child(node)
      if (c /= 0_I4P) is = doc%node_kind(c) == NODE_VP_ATTRS
   case(NODE_ITEM)
      if (doc%attributes_number(node) == 0_I4P) return
      c = doc%first_child(node)
      if (c == 0_I4P) return
      c = doc%last_child(c)
      if (c /= 0_I4P) is = doc%node_kind(c) == NODE_VP_ATTRS
   endselect
   endfunction marked

   function in_marked_image(doc, node) result(inside)
   !< True if an inline node is inside an image with attributes (whose alt text is written whole).
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: node   !< Node.
   logical                             :: inside !< Result.
   integer(I4P)                        :: up     !< Ancestor.

   inside = .false.
   up = doc%parent(node)
   do while (up /= 0_I4P)
      if (.not. doc%kind_is_inline(doc%node_kind(up))) return
      if (doc%node_kind(up) == NODE_IMAGE) then
         if (marked(doc, up)) then
            inside = .true.
            return
         endif
      endif
      up = doc%parent(up)
   enddo
   endfunction in_marked_image

   function in_tight_list(doc, node) result(tight)
   !< True if a paragraph is in an item of a tight list (rendered without `<p>`).
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: node  !< Paragraph.
   logical                             :: tight !< Result.
   integer(I4P)                        :: item  !< Its item.

   tight = .false.
   item = doc%parent(node)
   if (item == 0_I4P) return
   if (doc%node_kind(item) /= NODE_ITEM) return
   if (doc%parent(item) == 0_I4P) return
   if (doc%node_kind(doc%parent(item)) /= NODE_LIST) return
   tight = doc%list_tight(doc%parent(item))
   endfunction in_tight_list

   function plain_text(doc, image) result(text)
   !< An image's alt text: the literals of its texts and code spans, a space for each line break, in order.
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: image !< Image.
   character(:), allocatable           :: text  !< Alt text.
   integer(I4P)                        :: n     !< A node of its subtree.
   integer(I4P)                        :: up    !< Ancestor.

   text = ''
   n = doc%first_child(image)
   do while (n /= 0_I4P)
      select case(doc%node_kind(n))
      case(NODE_TEXT, NODE_CODE)
         text = text//doc%literal(n)
      case(NODE_SOFTBREAK, NODE_LINEBREAK)
         text = text//' '
      endselect
      if (doc%first_child(n) /= 0_I4P) then
         n = doc%first_child(n)
         cycle
      endif
      up = n
      n = 0_I4P
      do while (up /= image .and. up /= 0_I4P)
         if (doc%next_sibling(up) /= 0_I4P) then
            n = doc%next_sibling(up)
            exit
         endif
         up = doc%parent(up)
      enddo
   enddo
   endfunction plain_text
endmodule baruch_ext_attrs
