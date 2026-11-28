!< BARUCH, fence titles `[title]`: an extension written through the public interface only (plan step 6.8).
module baruch_ext_fence_title
!< BARUCH, fence titles `[title]`: an extension written through the public interface only (plan step 6.8).
!<
!< VitePress's titled code blocks (guide "Markdown Extensions": Code Groups, and the title of an imported snippet): a
!< fenced code block whose info string holds `[...]`, `` ```ts [config.ts] ``, has that title (from the first `[` to
!< the last `]`, as VitePress's `extractTitle` reads it) and, as its language, the first word of what is left of the
!< info string. The block itself is the core's: its info string is unchanged, so it is written back as it was.
!<
!< The tree: the code block gets the named attributes `language` and, when not empty, `title`. HTML: VitePress drops
!< the title from the info string before writing the block (`<pre><code class="language-ts">`); a code group shows it
!< on its tab. The walk is the core's.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension
use baruch_kinds_nodes, only : NODE_CODE_BLOCK, SLOT_CODE_FORM, CODE_FENCED
use baruch_html,        only : escape_html
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_fence_title_extension

character, parameter :: TAB = achar(9)  !< Tab.
character, parameter :: LF = achar(10)  !< Line feed.

type, extends(markdown_extension) :: vp_fence_title_extension
   !< Fence titles: `name()` is "fence_title".
   contains
      procedure, pass(self) :: name           => fence_title_name
      procedure, pass(self) :: post_process   => fence_title_post_process
      procedure, pass(self) :: write_html     => fence_title_write_html
      procedure, pass(self) :: write_markdown => fence_title_write_markdown
endtype vp_fence_title_extension

contains
   function fence_title_name(self) result(name)
   !< Return "fence_title".
   class(vp_fence_title_extension), intent(in) :: self !< Extension.
   character(:), allocatable                   :: name !< Name.

   name = 'fence_title'
   endfunction fence_title_name

   subroutine fence_title_post_process(self, doc, stat, errmsg)
   !< A fenced code block whose info string holds `[...]`: its title and language as named attributes.
   class(vp_fence_title_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),         intent(inout) :: doc    !< Document.
   integer(I4P),                    intent(inout) :: stat   !< Status.
   character(:), allocatable,       intent(inout) :: errmsg !< Message.
   integer(I4P)                                   :: n      !< A node.
   character(:), allocatable                      :: info   !< Its info string.
   integer                                        :: a, b   !< The brackets.

   do n=1_I4P, doc%last_node()
      if (.not. doc%is_node(n)) cycle
      if (.not. titled(doc, n, info, a, b)) cycle
      if (b > a + 1) call doc%set_attribute(n, 'title', info(a+1:b-1), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%set_attribute(n, 'language', first_word(info(1:a-1)//info(b+1:)), stat=stat, &
                                                    errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine fence_title_post_process

   subroutine fence_title_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A titled code block as VitePress writes it: the title out of the info string, the language its first word.
   class(vp_fence_title_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: html     !< HTML.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.
   character(:), allocatable                      :: info     !< Info string.
   character(:), allocatable                      :: lang     !< Language.
   integer                                        :: a, b     !< The brackets.

   html = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   handled = titled(doc, node, info, a, b)
   if (.not. (handled .and. entering)) return
   lang = first_word(info(1:a-1)//info(b+1:))
   if (len(lang) > 0) then
      html = '<pre><code class="language-'//escape_html(lang)//'">'
   else
      html = '<pre><code>'
   endif
   html = html//escape_html(doc%literal(node))//'</code></pre>'//LF
   endsubroutine fence_title_write_html

   subroutine fence_title_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< Nothing of its own: a titled code block is the core's, written with its info string.
   class(vp_fence_title_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: markdown !< Markdown.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = .false.
   associate(unused => [doc%node_kind(node), merge(1_I4P, 0_I4P, entering), stat, &
                        merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine fence_title_write_markdown

   ! private
   function titled(doc, node, info, a, b) result(is)
   !< True for a fenced code block whose info string holds `[...]`: the info string and the first `[`, the last `]`.
   type(markdown_document),   intent(in)  :: doc  !< Document.
   integer(I4P),              intent(in)  :: node !< Node.
   character(:), allocatable, intent(out) :: info !< Its info string.
   integer,                   intent(out) :: a    !< Its first `[`.
   integer,                   intent(out) :: b    !< Its last `]`.
   logical                                :: is   !< Result.

   is = .false.
   info = ''
   a = 0
   b = 0
   if (doc%node_kind(node) /= NODE_CODE_BLOCK) return
   if (doc%int_slot(node, SLOT_CODE_FORM) /= CODE_FENCED) return
   info = doc%info(node)
   a = index(info, '[')
   b = index(info, ']', back=.true.)
   is = a > 0 .and. b > a
   endfunction titled

   pure function first_word(s) result(w)
   !< The first word of a text (up to white space), its leading white space skipped.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: w !< Word.
   integer                   :: a !< First byte.
   integer                   :: b !< After the word.

   a = verify(s, ' '//TAB//LF)
   if (a == 0) then
      w = ''
      return
   endif
   b = scan(s(a:), ' '//TAB//LF)
   if (b == 0) then
      w = s(a:)
   else
      w = s(a:a+b-2)
   endif
   endfunction first_word
endmodule baruch_ext_fence_title
