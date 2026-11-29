!< BARUCH, VitePress custom containers: an extension written through the public interface only (plan step 6.1).
module baruch_ext_container
!< BARUCH, VitePress custom containers: an extension written through the public interface only (plan step 6.1).
!<
!< VitePress's syntax (guide "Markdown Extensions", Custom Containers; markdown-it-container 4 as VitePress 1.6.4 uses
!< it): a line of three or more `:` (at most three spaces before them), then a container name and, for the five boxes,
!< an optional title, opens a container; a line of at least as many `:` and nothing but spaces after them closes it.
!< Everything between is the container's content, read as blocks; a container never closed ends with its parent (the
!< document, a list item, a block quote). The names are VitePress's: `tip`, `info`, `warning`, `danger`, `details`
!< (boxes with a title), `v-pre`, `raw` and `code-group`. The name is the first word of what follows the colons (with or
!< without a space between them: `:::tip`); another name leaves the line to the core (a paragraph). An opening line
!< interrupts a paragraph; one indented by four columns or more is the core's (indented code). The closing line is
!< searched on every line of the content, before the blocks inside are asked (a `:::` inside a fenced code block of
!< the container closes the container, as markdown-it-container's line scan does); containers nest with longer
!< markers outside (`::::` around `:::`).
!<
!< The tree: a `container` block (`NODE_VP_CONTAINER`, `SLOT_VP_CONTAINER_TYPE` one of `VP_CONTAINER_*`) holding the
!< content's blocks. A box's title, when the source gives one, is its first child, a `container_title` block
!< (`NODE_VP_CONTAINER_TITLE`) of inline content (emphasis, code spans, links: VitePress renders it as Markdown); a
!< `v-pre`, `raw` or `code-group` container keeps what follows its name, unused by VitePress, as its literal.
!<
!< HTML: VitePress's (the reference page "VitePress" shows it): a box is a `div` of classes `tip custom-block` (the
!< type's name) whose first paragraph, of class `custom-block-title`, is the title or the default label (`TIP`,
!< `INFO`, `WARNING`, `DANGER`); `details` is a `details` element with a `summary` (default `Details`); `v-pre` a
!< `div` with the `v-pre` attribute, `raw` a `div` of class `vp-raw`; a `code-group` a `div` of classes
!< `vp-code-group vp-adaptive-theme` holding the tabs (a radio input and a label for each fenced code block inside:
!< the title in the info string's brackets, else the language, else `txt`; or for an HTML block's `data-title`)
!< and the blocks. The tabs' ids are numbered in document order (`group-1`, `tab-1`, `tab-2`, ...): VitePress draws
!< them at random. The numbers are counted once per parse, by `post_process` in one pass over the blocks, and kept in
!< two integer slots of each code group (its number, the tabs before it), so that rendering G groups costs as much as
!< rendering their blocks (szaghi/BARUCH#7: each group counted the groups before it by a walk from the root, a cost
!< quadratic in the groups). A tree edited after its parse keeps the parse's numbers; a code group built by hand (its
!< slots 0) is numbered at the rendering, by that walk. The walk reports blocks.
!<
!< Written back: the opening line (`:::`, the name, the title written as inline Markdown or the literal), the content,
!< the closing line. The colons are the source's (read through the span, three for a container built by hand), and
!< more than those of any container inside: a container written inside another always reads back inside it.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension, CONTENT_BLOCKS, CONTENT_NONE, BLOCK_MATCHED, BLOCK_FINISHED
use baruch_kinds_nodes, only : NODE_TEXT, NODE_CODE_BLOCK, NODE_HTML_BLOCK, SLOT_CODE_FORM, CODE_FENCED
use baruch_html,        only : escape_html
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_container_extension
public :: NODE_VP_CONTAINER, NODE_VP_CONTAINER_TITLE, SLOT_VP_CONTAINER_TYPE
public :: VP_CONTAINER_TIP, VP_CONTAINER_INFO, VP_CONTAINER_WARNING, VP_CONTAINER_DANGER, VP_CONTAINER_DETAILS
public :: VP_CONTAINER_V_PRE, VP_CONTAINER_RAW, VP_CONTAINER_CODE_GROUP

integer(I4P), parameter :: NODE_VP_CONTAINER       = 1200_I4P !< A container (block, holding blocks).
integer(I4P), parameter :: NODE_VP_CONTAINER_TITLE = 1201_I4P !< A box's title (block of inline content).
integer(I4P), parameter :: SLOT_VP_CONTAINER_TYPE  = 1_I4P    !< A container's integer slot: `VP_CONTAINER_*`.
integer(I4P), parameter :: VP_CONTAINER_TIP        = 1_I4P    !< `::: tip`.
integer(I4P), parameter :: VP_CONTAINER_INFO       = 2_I4P    !< `::: info`.
integer(I4P), parameter :: VP_CONTAINER_WARNING    = 3_I4P    !< `::: warning`.
integer(I4P), parameter :: VP_CONTAINER_DANGER     = 4_I4P    !< `::: danger`.
integer(I4P), parameter :: VP_CONTAINER_DETAILS    = 5_I4P    !< `::: details`.
integer(I4P), parameter :: VP_CONTAINER_V_PRE      = 6_I4P    !< `::: v-pre`.
integer(I4P), parameter :: VP_CONTAINER_RAW        = 7_I4P    !< `::: raw`.
integer(I4P), parameter :: VP_CONTAINER_CODE_GROUP = 8_I4P    !< `::: code-group`.
integer(I4P), parameter :: SLOT_COLONS = 2_I4P              !< While open: the colons of its opening line.
integer(I4P), parameter :: SLOT_GROUP = 3_I4P               !< A code group's number in document order (0: unknown).
integer(I4P), parameter :: SLOT_TABS_BEFORE = 4_I4P         !< The tabs of the code groups before it.
integer(I4P), parameter :: TYPES = 8_I4P                      !< Container names.
character(*), parameter :: NAMES(TYPES) = ['tip       ', 'info      ', 'warning   ', 'danger    ', 'details   ', &
                                           'v-pre     ', 'raw       ', 'code-group'] !< The names.
character(*), parameter :: LABELS(5) = ['TIP    ', 'INFO   ', 'WARNING', 'DANGER ', 'Details'] !< Default titles.
character,    parameter :: TAB = achar(9)  !< Tab.
character,    parameter :: LF = achar(10)  !< Line feed.

type, extends(markdown_extension) :: vp_container_extension
   !< VitePress custom containers: `name()` is "container".
   contains
      procedure, pass(self) :: name                 => container_name
      procedure, pass(self) :: register_kinds       => container_register_kinds
      procedure, pass(self) :: block_start          => container_block_start
      procedure, pass(self) :: block_continue       => container_block_continue
      procedure, pass(self) :: block_close          => container_block_close
      procedure, pass(self) :: block_content        => container_block_content
      procedure, pass(self) :: contains_inlines     => container_contains_inlines
      procedure, pass(self) :: post_process         => container_post_process
      procedure, pass(self) :: write_html           => container_write_html
      procedure, pass(self) :: write_markdown       => container_write_markdown
      procedure, pass(self) :: interrupts_paragraph => container_interrupts_paragraph
endtype vp_container_extension

contains
   function container_name(self) result(name)
   !< Return "container".
   class(vp_container_extension), intent(in) :: self !< Extension.
   character(:), allocatable                 :: name !< Name.

   name = 'container'
   endfunction container_name

   subroutine container_register_kinds(self, doc, stat, errmsg)
   !< Register `container` and `container_title`, block kinds.
   class(vp_container_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_CONTAINER, 'container', inline=.false., stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_VP_CONTAINER_TITLE, 'container_title', inline=.false., &
                                                 stat=stat, errmsg=errmsg)
   endsubroutine container_register_kinds

   subroutine container_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                                    paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open a container at an opening line (it interrupts a paragraph); a box's title becomes its first child.
   class(vp_container_extension), intent(in)    :: self               !< Extension.
   type(markdown_document),       intent(inout) :: doc                !< Document.
   character(*),                  intent(in)    :: line               !< The line.
   integer(I4P),                  intent(in)    :: line_number        !< Its number.
   integer(I4P),                  intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),                  intent(in)    :: column             !< Its column.
   integer(I4P),                  intent(in)    :: indent             !< White space columns.
   integer(I4P),                  intent(in)    :: container          !< Container.
   integer(I4P),                  intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),                  intent(in)    :: paragraph_first(:) !< Its lines' first bytes.
   integer(I4P),                  intent(in)    :: paragraph_last(:)  !< Their last bytes.
   integer(I4P),                  intent(out)   :: node               !< New block.
   integer(I4P),                  intent(out)   :: consumed           !< Bytes taken.
   integer(I4P),                  intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),                  intent(inout) :: stat               !< Status.
   character(:), allocatable,     intent(inout) :: errmsg             !< Message.
   integer(I4P)                                 :: p                  !< Position.
   integer(I4P)                                 :: colons             !< Its colons.
   integer(I4P)                                 :: a, b               !< Bounds of the name, then of the title.
   integer(I4P)                                 :: k                  !< Type.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [line_number, column, container, paragraph, size(paragraph_first, kind=I4P), &
                        size(paragraph_last, kind=I4P)])
   endassociate
   if (indent >= 4_I4P) return
   p = skip_white(line, offset)
   colons = run_length(line, p, ':')
   if (colons < 3_I4P) return
   p = p + colons
   a = skip_white(line, p) ! the name: the first word (up to a space) of what follows, trimmed
   b = a
   do while (b <= len(line, kind=I4P))
      if (line(b:b) == ' ') exit
      b = b + 1_I4P
   enddo
   b = last_non_white(line(1:b-1))
   if (b < a) return
   k = container_type(line(a:b))
   if (k == 0_I4P) return
   node = doc%new_node(NODE_VP_CONTAINER, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_int_slot(node, SLOT_VP_CONTAINER_TYPE, k)
   call doc%set_int_slot(node, SLOT_COLONS, colons) ! while it is open: block_close clears it
   consumed = len(line, kind=I4P) - offset + 1_I4P
   a = skip_white(line, b + 1_I4P) ! what follows the name, trimmed
   b = last_non_white(line)
   if (b >= a .and. k >= VP_CONTAINER_V_PRE) call doc%set_literal(node, line(a:b))
   endsubroutine container_block_start

   subroutine container_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, &
                                       stat, errmsg)
   !< A closing line (as many colons as the opening line or more, then spaces only) ends the container; any other
   !< line continues it.
   class(vp_container_extension), intent(in)    :: self        !< Extension.
   type(markdown_document),       intent(inout) :: doc         !< Document.
   integer(I4P),                  intent(in)    :: node        !< The open block.
   character(*),                  intent(in)    :: line        !< The line.
   integer(I4P),                  intent(in)    :: line_number !< Its number.
   integer(I4P),                  intent(in)    :: offset      !< First byte not consumed.
   integer(I4P),                  intent(in)    :: column      !< Its column.
   integer(I4P),                  intent(in)    :: indent      !< White space columns.
   integer(I4P),                  intent(out)   :: match       !< Result.
   integer(I4P),                  intent(out)   :: consumed    !< Bytes taken.
   integer(I4P),                  intent(inout) :: stat        !< Status.
   character(:), allocatable,     intent(inout) :: errmsg      !< Message.
   integer(I4P)                                 :: p           !< Position.
   integer(I4P)                                 :: colons      !< Its colons.

   match = BLOCK_MATCHED
   consumed = 0_I4P
   associate(unused => [line_number, column, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (indent >= 4_I4P) return
   p = skip_white(line, offset)
   colons = run_length(line, p, ':')
   if (colons < max(3_I4P, doc%int_slot(node, SLOT_COLONS))) return
   if (verify(line(p+colons:), ' ') > 0) return
   match = BLOCK_FINISHED
   consumed = len(line, kind=I4P) - offset + 1_I4P
   endsubroutine container_block_continue

   subroutine container_block_close(self, doc, node, lines_first, lines_last, stat, errmsg)
   !< A box's title, read from its opening line in the source (through the span), becomes its first child: a title block
   !< holding the title's text, which the inline parser reads.
   class(vp_container_extension), intent(in)    :: self           !< Extension.
   type(markdown_document),       intent(inout) :: doc            !< Document.
   integer(I4P),                  intent(in)    :: node           !< The block.
   integer(I4P),                  intent(in)    :: lines_first(:) !< Content lines (none).
   integer(I4P),                  intent(in)    :: lines_last(:)  !< Content lines (none).
   integer(I4P),                  intent(inout) :: stat           !< Status.
   character(:), allocatable,     intent(inout) :: errmsg         !< Message.
   character(:), allocatable                    :: line           !< The opening line, from the span.
   integer(I4P)                                 :: base           !< Source byte of `line(1:1)`.
   integer(I4P)                                 :: a, b           !< Bounds of the name, then of the title.
   integer(I4P)                                 :: title          !< The title block.
   integer(I4P)                                 :: text           !< Its text.

   associate(unused => [size(lines_first, kind=I4P), size(lines_last, kind=I4P)])
   endassociate
   if (doc%node_kind(node) /= NODE_VP_CONTAINER) return
   call doc%set_int_slot(node, SLOT_COLONS, 0_I4P)
   if (container_kind(doc, node) >= VP_CONTAINER_V_PRE) return
   base = doc%span_first(node)
   if (base < 1_I4P .or. base > doc%source_length()) return
   line = doc%source_slice(base, doc%source_length())
   if (index(line, LF) > 0) line = line(1:index(line, LF)-1)
   a = skip_white(line, 1_I4P)
   a = a + run_length(line, a, ':')
   a = skip_white(line, a)
   b = a
   do while (b <= len(line, kind=I4P)) ! the name
      if (line(b:b) == ' ') exit
      b = b + 1_I4P
   enddo
   a = skip_white(line, b)
   b = last_non_white(line)
   if (b < a) return
   title = doc%new_node(NODE_VP_CONTAINER_TITLE, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) text = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_literal(text, line(a:b))
   call doc%set_span(text, base + a - 1_I4P, base + b - 1_I4P)
   call doc%set_span(title, base + a - 1_I4P, base + b - 1_I4P)
   call doc%append_child(title, text, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%prepend_child(node, title, stat=stat, errmsg=errmsg)
   endsubroutine container_block_close

   function container_block_content(self, kind) result(content)
   !< A container holds blocks; a title is never opened by the parser.
   class(vp_container_extension), intent(in) :: self    !< Extension.
   integer(I4P),                  intent(in) :: kind    !< Kind.
   integer(I4P)                              :: content !< Content.

   content = merge(CONTENT_BLOCKS, CONTENT_NONE, kind == NODE_VP_CONTAINER)
   endfunction container_block_content

   function container_contains_inlines(self, kind) result(inlines)
   !< A title's content is inline Markdown.
   class(vp_container_extension), intent(in) :: self    !< Extension.
   integer(I4P),                  intent(in) :: kind    !< Kind.
   logical                                   :: inlines !< Result.

   inlines = kind == NODE_VP_CONTAINER_TITLE
   endfunction container_contains_inlines

   function container_interrupts_paragraph(self, kind) result(interrupts)
   !< True for a container: its opening line interrupts a paragraph.
   class(vp_container_extension), intent(in) :: self       !< Extension.
   integer(I4P),                  intent(in) :: kind       !< Kind.
   logical                                   :: interrupts !< Result.

   interrupts = kind == NODE_VP_CONTAINER
   endfunction container_interrupts_paragraph

   subroutine container_post_process(self, doc, stat, errmsg)
   !< Number the code groups and their tabs in document order, in one preorder pass over the blocks: each group's
   !< number, and the tabs before it (the tabs inside a group, nested groups' too, as `tabs` numbers them).
   class(vp_container_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.
   integer(I4P)                                 :: n      !< A node.
   integer(I4P)                                 :: c      !< Its first child.
   integer(I4P)                                 :: g      !< Groups so far.
   integer(I4P)                                 :: t      !< Tabs so far.
   integer(I4P)                                 :: depth  !< Code groups open around `n`.
   character(:), allocatable                    :: title  !< A tab's title.
   logical                                      :: group  !< `n` is a code group.

   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   g = 0_I4P
   t = 0_I4P
   depth = 0_I4P
   n = doc%root()
   do while (n /= 0_I4P)
      group = is_code_group(doc, n)
      if (group) then
         g = g + 1_I4P
         call doc%set_int_slot(n, SLOT_GROUP, g)
         call doc%set_int_slot(n, SLOT_TABS_BEFORE, t)
      elseif (depth > 0_I4P) then
         if (tab_title(doc, n, title)) t = t + 1_I4P
      endif
      c = doc%first_child(n)
      if (c /= 0_I4P) then ! descend, but not into inline content: no tab, no group there
         if (doc%kind_is_inline(doc%node_kind(c))) c = 0_I4P
      endif
      if (c /= 0_I4P) then
         if (group) depth = depth + 1_I4P
         n = c
         cycle
      endif
      do ! the next sibling, else the next sibling of the nearest ancestor that has one
         if (n == doc%root()) then
            n = 0_I4P
            exit
         endif
         c = doc%next_sibling(n)
         if (c /= 0_I4P) then
            n = c
            exit
         endif
         n = doc%parent(n)
         if (is_code_group(doc, n)) depth = depth - 1_I4P
      enddo
   enddo
   endsubroutine container_post_process

   subroutine container_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A container and its title as VitePress writes them.
   class(vp_container_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: html     !< HTML.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.
   integer(I4P)                                 :: k        !< Type.
   logical                                      :: titled   !< The title is a child.

   html = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   handled = .true.
   select case(doc%node_kind(node))
   case(NODE_VP_CONTAINER)
      k = container_kind(doc, node)
      titled = .false.
      if (doc%first_child(node) /= 0_I4P) titled = doc%node_kind(doc%first_child(node)) == NODE_VP_CONTAINER_TITLE
      select case(k)
      case(VP_CONTAINER_DETAILS)
         if (entering) then
            html = '<details class="details custom-block">'
            if (.not. titled) html = html//'<summary>'//trim(LABELS(k))//'</summary>'//LF
         else
            html = '</details>'//LF
         endif
      case(VP_CONTAINER_V_PRE, VP_CONTAINER_RAW)
         if (entering) then
            html = '<div v-pre>'//LF
            if (k == VP_CONTAINER_RAW) html = '<div class="vp-raw">'//LF
         else
            html = '</div>'//LF
         endif
      case(VP_CONTAINER_CODE_GROUP)
         if (entering) then
            html = '<div class="vp-code-group vp-adaptive-theme"><div class="tabs">'//tabs(doc, node)// &
                   '</div><div class="blocks">'//LF
         else
            html = '</div></div>'//LF
         endif
      case default
         if (entering) then
            html = '<div class="'//trim(NAMES(k))//' custom-block">'
            if (.not. titled) html = html//'<p class="custom-block-title">'//trim(LABELS(k))//'</p>'//LF
         else
            html = '</div>'//LF
         endif
      endselect
   case(NODE_VP_CONTAINER_TITLE)
      k = container_kind(doc, doc%parent(node))
      if (entering) then
         html = '<p class="custom-block-title">'
         if (k == VP_CONTAINER_DETAILS) html = '<summary>'
      else
         html = '</p>'//LF
         if (k == VP_CONTAINER_DETAILS) html = '</summary>'//LF
      endif
   case default
      handled = .false.
   endselect
   endsubroutine container_write_html

   subroutine container_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The opening line (written by the title when there is one), the content, the closing line.
   class(vp_container_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: markdown !< Markdown.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.
   integer(I4P)                                 :: k        !< Type.
   integer(I4P)                                 :: container !< The title's container.
   logical                                      :: titled   !< The title is a child.

   markdown = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   handled = .true.
   select case(doc%node_kind(node))
   case(NODE_VP_CONTAINER)
      k = container_kind(doc, node)
      titled = .false.
      if (doc%first_child(node) /= 0_I4P) titled = doc%node_kind(doc%first_child(node)) == NODE_VP_CONTAINER_TITLE
      if (entering) then
         if (titled) return ! the title writes the opening line
         markdown = repeat(':', written_colons(doc, node))//' '//trim(NAMES(k))
         if (len(doc%literal(node)) > 0) markdown = markdown//' '//doc%literal(node)
         markdown = markdown//LF
      else
         markdown = repeat(':', written_colons(doc, node))//LF
      endif
   case(NODE_VP_CONTAINER_TITLE)
      container = doc%parent(node)
      if (entering) then
         markdown = repeat(':', written_colons(doc, container))//' '//trim(NAMES(container_kind(doc, container)))//' '
      else
         markdown = LF
      endif
   case default
      handled = .false.
   endselect
   endsubroutine container_write_markdown

   ! private
   function container_kind(doc, node) result(k)
   !< A container's type, `VP_CONTAINER_TIP` for a value out of range (a tree built by hand).
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Container.
   integer(I4P)                        :: k    !< Type.

   k = doc%int_slot(node, SLOT_VP_CONTAINER_TYPE)
   if (k < 1_I4P .or. k > TYPES) k = VP_CONTAINER_TIP
   endfunction container_kind

   function container_type(name) result(k)
   !< The type of a container name, 0 for none.
   character(*), intent(in) :: name !< Name.
   integer(I4P)             :: k    !< Type.

   do k=1_I4P, TYPES
      if (name == trim(NAMES(k)) .and. len(name) == len_trim(NAMES(k))) return
   enddo
   k = 0_I4P
   endfunction container_type

   function source_colons(doc, node) result(colons)
   !< The colons of a container's opening line in the source (through its span), 0 without one.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: node   !< Container.
   integer(I4P)                        :: colons !< Colons.
   integer(I4P)                        :: p      !< Position.
   character(:), allocatable           :: s      !< The opening line, from the span.

   colons = 0_I4P
   if (doc%span_first(node) < 1_I4P .or. doc%span_first(node) > doc%source_length()) return
   s = doc%source_slice(doc%span_first(node), min(doc%source_length(), doc%span_first(node) + 200_I4P))
   p = skip_white(s, 1_I4P)
   colons = run_length(s, p, ':')
   endfunction source_colons

   function written_colons(doc, node) result(colons)
   !< The colons written for a container: the source's (at least three), and more than those written for any container
   !< inside it (one more per level), so that no closing line inside closes it.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: node   !< Container.
   integer(I4P)                        :: colons !< Colons.
   integer(I4P)                        :: n      !< A node of its subtree.
   integer(I4P)                        :: up     !< An ancestor of it.
   integer(I4P)                        :: levels !< Containers from `node` down to it.

   colons = max(3_I4P, source_colons(doc, node))
   n = next_preorder(doc, node, node)
   do while (n /= 0_I4P)
      if (doc%node_kind(n) == NODE_VP_CONTAINER) then
         levels = 1_I4P
         up = doc%parent(n)
         do while (up /= node .and. up /= 0_I4P)
            if (doc%node_kind(up) == NODE_VP_CONTAINER) levels = levels + 1_I4P
            up = doc%parent(up)
         enddo
         colons = max(colons, max(3_I4P, source_colons(doc, n)) + levels)
      endif
      n = next_preorder(doc, n, node)
   enddo
   endfunction written_colons

   function next_preorder(doc, n, top) result(next)
   !< The node after `n` in preorder within the subtree of `top`, 0 at its end.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: n    !< Current node.
   integer(I4P),            intent(in) :: top  !< Subtree root.
   integer(I4P)                        :: next !< Next node.
   integer(I4P)                        :: up   !< Ancestor.

   next = doc%first_child(n)
   if (next /= 0_I4P) return
   up = n
   do while (up /= top .and. up /= 0_I4P)
      next = doc%next_sibling(up)
      if (next /= 0_I4P) return
      up = doc%parent(up)
   enddo
   next = 0_I4P
   endfunction next_preorder

   function tabs(doc, group) result(html)
   !< The tabs of a code group: one per fenced code block or titled HTML block inside, ids numbered in document order
   !< (the numbers `post_process` kept; for a group built by hand, counted by a walk from the root).
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: group  !< The code group.
   character(:), allocatable           :: html   !< Inputs and labels.
   integer(I4P)                        :: g      !< Its number.
   integer(I4P)                        :: t      !< Tabs before it.
   integer(I4P)                        :: n      !< A node.
   character(:), allocatable           :: title  !< A tab's title.
   logical                             :: first  !< The first tab (checked).

   g = doc%int_slot(group, SLOT_GROUP)
   t = doc%int_slot(group, SLOT_TABS_BEFORE)
   if (g < 1_I4P) then ! not parsed: the groups and their tabs before it
      g = 0_I4P
      t = 0_I4P
      n = doc%root()
      do while (n /= 0_I4P .and. n /= group)
         if (is_code_group(doc, n)) g = g + 1_I4P
         if (tab_title(doc, n, title)) then
            if (inside_group(doc, n)) t = t + 1_I4P
         endif
         n = next_preorder(doc, n, doc%root())
      enddo
      g = g + 1_I4P
   endif
   html = ''
   first = .true.
   n = next_preorder(doc, group, group)
   do while (n /= 0_I4P)
      if (tab_title(doc, n, title)) then
         t = t + 1_I4P
         html = html//'<input type="radio" name="group-'//istr(g)//'" id="tab-'//istr(t)//'" '// &
                trim(merge('checked', '       ', first))//'><label data-title="'//escape_html(title)//'" for="tab-'// &
                istr(t)//'">'//title//'</label>'
         first = .false.
      endif
      n = next_preorder(doc, n, group)
   enddo
   endfunction tabs

   function inside_group(doc, n) result(inside)
   !< True if a node is inside a code group.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: n      !< Node.
   logical                             :: inside !< Result.
   integer(I4P)                        :: up     !< Ancestor.

   inside = .false.
   up = doc%parent(n)
   do while (up /= 0_I4P)
      if (is_code_group(doc, up)) then
         inside = .true.
         return
      endif
      up = doc%parent(up)
   enddo
   endfunction inside_group

   function is_code_group(doc, n) result(is)
   !< True if a node is a code group.
   type(markdown_document), intent(in) :: doc !< Document.
   integer(I4P),            intent(in) :: n   !< Node.
   logical                             :: is  !< Result.

   is = .false.
   if (doc%node_kind(n) == NODE_VP_CONTAINER) is = container_kind(doc, n) == VP_CONTAINER_CODE_GROUP
   endfunction is_code_group

   function tab_title(doc, n, title) result(is)
   !< True if a node is a tab of a code group, with its title: a fenced code block (the `[...]` of its info string, else
   !< its language, else `txt`) or an HTML block with a non-empty `data-title="..."` (comments ignored), as VitePress.
   type(markdown_document),   intent(in)  :: doc   !< Document.
   integer(I4P),              intent(in)  :: n     !< Node.
   character(:), allocatable, intent(out) :: title !< Its title.
   logical                                :: is    !< Result.
   character(:), allocatable              :: s     !< Info string or HTML.
   integer                                :: a, b  !< Bounds.

   is = .false.
   title = ''
   select case(doc%node_kind(n))
   case(NODE_CODE_BLOCK)
      if (doc%int_slot(n, SLOT_CODE_FORM) /= CODE_FENCED) return
      is = .true.
      s = doc%info(n)
      a = index(s, '[')
      b = index(s, ']', back=.true.)
      if (a > 0 .and. b > a + 1) then
         title = s(a+1:b-1)
         return
      endif
      title = extract_lang(s)
      if (len(title) == 0) title = 'txt'
   case(NODE_HTML_BLOCK)
      s = doc%literal(n)
      do ! comments out
         a = index(s, '<!--')
         if (a == 0) exit
         b = index(s(a+4:), '-->')
         if (b == 0) then
            s = s(1:a-1)
         else
            s = s(1:a-1)//s(a+4+b+2:)
         endif
      enddo
      a = index(s, 'data-title="')
      if (a == 0) return
      b = index(s(a+12:), '"')
      if (b <= 1) return
      title = s(a+12:a+10+b)
      is = .true.
   endselect
   endfunction tab_title

   function extract_lang(info) result(lang)
   !< VitePress's `extractLang`: the language of an info string (trimmed; `=N`, `:line-numbers...`, and what follows
   !< `-vue`, `{` or a space dropped; `vue-html` is `template`, `ansi` none).
   character(*), intent(in)  :: info !< Info string.
   character(:), allocatable :: lang !< Language.
   integer                   :: a, b !< Positions.

   a = verify(info, ' '//TAB//LF)
   if (a == 0) then
      lang = ''
      return
   endif
   lang = info(a:last_non_white(info))
   a = index(lang, '=')
   if (a > 0) then
      b = a + 1
      do while (b <= len(lang))
         if (lang(b:b) < '0' .or. lang(b:b) > '9') exit
         b = b + 1
      enddo
      lang = lang(1:a-1)//lang(b:)
   endif
   a = index(lang, ':line-numbers')
   if (a == 0) a = index(lang, ':no-line-numbers')
   if (a > 0) then
      b = index(lang(a:), 'line-numbers') + a + 11
      if (b > len(lang)) then
         lang = lang(1:a-1)
      elseif (index('{ =', lang(b:b)) > 0) then
         lang = lang(1:a-1)
      endif
   endif
   b = len(lang) + 1
   a = index(lang, '-vue')
   if (a > 0) b = min(b, a)
   a = index(lang, '{')
   if (a > 0) b = min(b, a)
   a = index(lang, ' ')
   if (a > 0) b = min(b, a)
   lang = lang(1:b-1)
   if (lang == 'vue-html') lang = 'template'
   if (lang == 'ansi') lang = ''
   endfunction extract_lang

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

   pure function last_non_white(s) result(q)
   !< The last position of `s` that is not a space or a tab (0 if none).
   character(*), intent(in) :: s !< Text.
   integer(I4P)             :: q !< Result.

   q = len(s, kind=I4P)
   do while (q > 0_I4P)
      if (s(q:q) /= ' ' .and. s(q:q) /= TAB) exit
      q = q - 1_I4P
   enddo
   endfunction last_non_white

   pure function run_length(s, p, c) result(n)
   !< The bytes of `c` from `p` on.
   character(*), intent(in) :: s !< Text.
   integer(I4P), intent(in) :: p !< Start.
   character,    intent(in) :: c !< Character.
   integer(I4P)             :: n !< Result.

   n = 0_I4P
   do while (p + n <= len(s, kind=I4P))
      if (s(p+n:p+n) /= c) exit
      n = n + 1_I4P
   enddo
   endfunction run_length

   pure function istr(i) result(s)
   !< An integer as text.
   integer(I4P), intent(in)  :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(24)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction istr
endmodule baruch_ext_container
