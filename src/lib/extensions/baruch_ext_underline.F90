!< BARUCH, the md4c underline dialect (not CommonMark): an extension through the public interface only (plan step 6.9).
module baruch_ext_underline
!< BARUCH, the md4c underline dialect (not CommonMark): an extension through the public interface only (plan step 6.9).
!<
!< md4c's `MD_FLAG_UNDERLINE`, for FIGURE (which reads Markdown with md4c today): an underscore marks an underlined span
!< rather than an emphasis, each underscore of a run one span (`___foo___` is three underlines); `*` keeps its
!< emphasis. When an underscore opens or closes is CommonMark's rule, unchanged (`foo_bar_baz` and `_foo _bar` have no
!< underline). Not CommonMark: a client registers it when it wants md4c's dialect; it is no part of the GFM or VitePress
!< sets.
!<
!< Through the post-process hook, once the document is parsed: an emphasis whose delimiter was `_` becomes an
!< `underline` node (`NODE_MD4C_UNDERLINE`, inline, holding the content), a strong emphasis of `_` two of them, one
!< inside the other. HTML: `<u>` (md4c's). The walk reports a span. Written back: `_` before and after each underline.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_EMPH, NODE_STRONG, SLOT_EMPHASIS_CHAR
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: md4c_underline_extension
public :: NODE_MD4C_UNDERLINE

integer(I4P), parameter :: NODE_MD4C_UNDERLINE = 1300_I4P !< An underline (inline, holding its content).

type, extends(markdown_extension) :: md4c_underline_extension
   !< md4c's underline dialect: `name()` is "underline".
   contains
      procedure, pass(self) :: name           => underline_name
      procedure, pass(self) :: register_kinds => underline_register_kinds
      procedure, pass(self) :: post_process   => underline_post_process
      procedure, pass(self) :: write_html     => underline_write_html
      procedure, pass(self) :: write_markdown => underline_write_markdown
endtype md4c_underline_extension

contains
   function underline_name(self) result(name)
   !< Return "underline".
   class(md4c_underline_extension), intent(in) :: self !< Extension.
   character(:), allocatable                   :: name !< Name.

   name = 'underline'
   endfunction underline_name

   subroutine underline_register_kinds(self, doc, stat, errmsg)
   !< Register `underline`, an inline kind.
   class(md4c_underline_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),         intent(inout) :: doc    !< Document.
   integer(I4P),                    intent(inout) :: stat   !< Status.
   character(:), allocatable,       intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_MD4C_UNDERLINE, 'underline', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine underline_register_kinds

   subroutine underline_post_process(self, doc, stat, errmsg)
   !< Every emphasis of `_` becomes an underline, every strong emphasis of `_` two.
   class(md4c_underline_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),         intent(inout) :: doc    !< Document.
   integer(I4P),                    intent(inout) :: stat   !< Status.
   character(:), allocatable,       intent(inout) :: errmsg !< Message.
   integer(I4P)                                   :: n      !< A node.
   integer(I4P)                                   :: last   !< The highest node before the pass.
   integer(I4P)                                   :: outer  !< The new underline.
   integer(I4P)                                   :: inner  !< The one inside it (strong).
   integer(I4P)                                   :: c, nc  !< A child, the next.

   last = doc%last_node()
   do n=1_I4P, last
      if (.not. doc%is_node(n)) cycle
      if (doc%node_kind(n) /= NODE_EMPH .and. doc%node_kind(n) /= NODE_STRONG) cycle
      if (doc%int_slot(n, SLOT_EMPHASIS_CHAR) /= iachar('_', kind=I4P)) cycle
      outer = doc%new_node(NODE_MD4C_UNDERLINE, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_span(outer, doc%span_first(n), doc%span_last(n))
      inner = outer
      if (doc%node_kind(n) == NODE_STRONG) then
         inner = doc%new_node(NODE_MD4C_UNDERLINE, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         if (doc%span_first(n) > 0_I4P) call doc%set_span(inner, doc%span_first(n) + 1_I4P, doc%span_last(n) - 1_I4P)
         call doc%append_child(outer, inner, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
      call doc%insert_before(n, outer, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      c = doc%first_child(n)
      do while (c /= 0_I4P)
         nc = doc%next_sibling(c)
         call doc%append_child(inner, c, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         c = nc
      enddo
      call doc%unlink(n, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine underline_post_process

   subroutine underline_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< `<u>`, `</u>`.
   class(md4c_underline_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: html     !< HTML.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.

   html = ''
   handled = doc%node_kind(node) == NODE_MD4C_UNDERLINE
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (.not. handled) return
   if (entering) then
      html = '<u>'
   else
      html = '</u>'
   endif
   endsubroutine underline_write_html

   subroutine underline_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< `_` before and after an underline.
   class(md4c_underline_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: markdown !< Markdown.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = doc%node_kind(node) == NODE_MD4C_UNDERLINE
   associate(unused => [merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (handled) markdown = '_'
   endsubroutine underline_write_markdown
endmodule baruch_ext_underline
