!< BARUCH, front matter: an extension written through the public interface only (plan step 6.3).
module baruch_ext_frontmatter
!< BARUCH, front matter: an extension written through the public interface only (plan step 6.3).
!<
!< VitePress's front matter (guide "Frontmatter": @mdit-vue/plugin-frontmatter, which reads it with gray-matter): a
!< document whose first line starts with `---` (not `----`) opens a front matter block; the rest of that line is the
!< block's language (`---yaml`, usually nothing). The block takes the lines up to the first that starts with `---`,
!< or every line when none does. Kept raw and handed to the caller: BARUCH parses no YAML.
!<
!< The tree: a `frontmatter` block (`NODE_VP_FRONTMATTER`, a leaf), the document's first child, its literal the lines
!< between the delimiters (each ended by a line feed); string slot 2 what follows the opening `---` on its line, string
!< slot 3 what follows the closing `---` on its line (gray-matter reads that as the start of the page's Markdown;
!< BARUCH keeps it in the block, the one difference). No HTML: VitePress renders the page without it. The walk reports
!< a block. Written back byte for byte: `---`, the language, the lines, `---` and what followed it. With the extension
!< enabled, what would open a front matter on a document's first line is written otherwise: a thematic break first in
!< the document as the source wrote it (after a blank line when that would open one), a first paragraph's text
!< starting with `---` escaped.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension, CONTENT_LINES, CONTENT_NONE, BLOCK_MATCHED, BLOCK_FINISHED
use baruch_kinds_nodes, only : NODE_PARAGRAPH, NODE_TEXT, NODE_THEMATIC_BREAK
use baruch_writer,      only : escape_markdown
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: vp_frontmatter_extension
public :: NODE_VP_FRONTMATTER, STRING_VP_FRONTMATTER_LANGUAGE, STRING_VP_FRONTMATTER_CLOSING

integer(I4P), parameter :: NODE_VP_FRONTMATTER            = 1220_I4P !< Front matter (block, a leaf).
integer(I4P), parameter :: STRING_VP_FRONTMATTER_LANGUAGE = 2_I4P    !< String slot: after the opening `---`.
integer(I4P), parameter :: STRING_VP_FRONTMATTER_CLOSING  = 3_I4P    !< String slot: after the closing `---`.
character,    parameter :: LF = achar(10)     !< Line feed.
character,    parameter :: BSLASH = achar(92) !< Backslash.

type, extends(markdown_extension) :: vp_frontmatter_extension
   !< Front matter: `name()` is "frontmatter".
   contains
      procedure, pass(self) :: name           => fm_name
      procedure, pass(self) :: register_kinds => fm_register_kinds
      procedure, pass(self) :: block_start    => fm_block_start
      procedure, pass(self) :: block_continue => fm_block_continue
      procedure, pass(self) :: block_close    => fm_block_close
      procedure, pass(self) :: block_content  => fm_block_content
      procedure, pass(self) :: write_html     => fm_write_html
      procedure, pass(self) :: write_markdown => fm_write_markdown
endtype vp_frontmatter_extension

contains
   function fm_name(self) result(name)
   !< Return "frontmatter".
   class(vp_frontmatter_extension), intent(in) :: self !< Extension.
   character(:), allocatable                   :: name !< Name.

   name = 'frontmatter'
   endfunction fm_name

   subroutine fm_register_kinds(self, doc, stat, errmsg)
   !< Register `frontmatter`, a block kind.
   class(vp_frontmatter_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),         intent(inout) :: doc    !< Document.
   integer(I4P),                    intent(inout) :: stat   !< Status.
   character(:), allocatable,       intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_VP_FRONTMATTER, 'frontmatter', inline=.false., stat=stat, errmsg=errmsg)
   endsubroutine fm_register_kinds

   subroutine fm_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                             paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open the front matter at the document's first line, when it starts with `---` (not `----`).
   class(vp_frontmatter_extension), intent(in)    :: self               !< Extension.
   type(markdown_document),         intent(inout) :: doc                !< Document.
   character(*),                    intent(in)    :: line               !< The line.
   integer(I4P),                    intent(in)    :: line_number        !< Its number.
   integer(I4P),                    intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),                    intent(in)    :: column             !< Its column.
   integer(I4P),                    intent(in)    :: indent             !< White space columns.
   integer(I4P),                    intent(in)    :: container          !< Container.
   integer(I4P),                    intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),                    intent(in)    :: paragraph_first(:) !< Its lines' first bytes.
   integer(I4P),                    intent(in)    :: paragraph_last(:)  !< Their last bytes.
   integer(I4P),                    intent(out)   :: node               !< New block.
   integer(I4P),                    intent(out)   :: consumed           !< Bytes taken.
   integer(I4P),                    intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),                    intent(inout) :: stat               !< Status.
   character(:), allocatable,       intent(inout) :: errmsg             !< Message.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [column, indent, paragraph, size(paragraph_first, kind=I4P), size(paragraph_last, kind=I4P)])
   endassociate
   if (line_number /= 1_I4P .or. offset /= 1_I4P .or. container /= doc%root()) return
   if (len(line) < 3) return
   if (line(1:3) /= '---') return
   if (len(line) > 3) then
      if (line(4:4) == '-') return
   endif
   node = doc%new_node(NODE_VP_FRONTMATTER, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   call doc%set_string_slot(node, STRING_VP_FRONTMATTER_LANGUAGE, line(4:))
   consumed = len(line, kind=I4P)
   endsubroutine fm_block_start

   subroutine fm_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, stat, &
                                errmsg)
   !< A line starting with `---` closes the front matter (what follows it kept); any other line is its.
   class(vp_frontmatter_extension), intent(in)    :: self        !< Extension.
   type(markdown_document),         intent(inout) :: doc         !< Document.
   integer(I4P),                    intent(in)    :: node        !< The open block.
   character(*),                    intent(in)    :: line        !< The line.
   integer(I4P),                    intent(in)    :: line_number !< Its number.
   integer(I4P),                    intent(in)    :: offset      !< First byte not consumed.
   integer(I4P),                    intent(in)    :: column      !< Its column.
   integer(I4P),                    intent(in)    :: indent      !< White space columns.
   integer(I4P),                    intent(out)   :: match       !< Result.
   integer(I4P),                    intent(out)   :: consumed    !< Bytes taken.
   integer(I4P),                    intent(inout) :: stat        !< Status.
   character(:), allocatable,       intent(inout) :: errmsg      !< Message.

   match = BLOCK_MATCHED
   consumed = 0_I4P
   associate(unused => [line_number, column, indent, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (offset /= 1_I4P .or. len(line) < 3) return
   if (line(1:3) /= '---') return
   call doc%set_string_slot(node, STRING_VP_FRONTMATTER_CLOSING, line(4:))
   match = BLOCK_FINISHED
   consumed = len(line, kind=I4P)
   endsubroutine fm_block_continue

   subroutine fm_block_close(self, doc, node, lines_first, lines_last, stat, errmsg)
   !< The lines between the delimiters, each ended by a line feed, as the literal (the opening line's rest is the
   !< language, not content).
   class(vp_frontmatter_extension), intent(in)    :: self           !< Extension.
   type(markdown_document),         intent(inout) :: doc            !< Document.
   integer(I4P),                    intent(in)    :: node           !< The block.
   integer(I4P),                    intent(in)    :: lines_first(:) !< Content lines' first bytes.
   integer(I4P),                    intent(in)    :: lines_last(:)  !< Their last bytes.
   integer(I4P),                    intent(inout) :: stat           !< Status.
   character(:), allocatable,       intent(inout) :: errmsg         !< Message.
   character(:), allocatable                      :: content        !< Content.
   integer(I4P)                                   :: i              !< Line.

   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   if (doc%node_kind(node) /= NODE_VP_FRONTMATTER) return
   content = ''
   do i=1_I4P, size(lines_first, kind=I4P)
      if (lines_first(i) <= doc%line_last(1_I4P) + 1_I4P) cycle ! the opening line
      if (lines_last(i) >= lines_first(i)) then
         content = content//doc%source_slice(lines_first(i), lines_last(i))//LF
      else
         content = content//LF
      endif
   enddo
   call doc%set_literal(node, content)
   endsubroutine fm_block_close

   function fm_block_content(self, kind) result(content)
   !< Front matter takes lines.
   class(vp_frontmatter_extension), intent(in) :: self    !< Extension.
   integer(I4P),                    intent(in) :: kind    !< Kind.
   integer(I4P)                                :: content !< Content.

   content = merge(CONTENT_LINES, CONTENT_NONE, kind == NODE_VP_FRONTMATTER)
   endfunction fm_block_content

   subroutine fm_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< No HTML: the page is rendered without its front matter.
   class(vp_frontmatter_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: html     !< HTML.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.

   html = ''
   handled = doc%node_kind(node) == NODE_VP_FRONTMATTER
   associate(unused => [merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine fm_write_html

   subroutine fm_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< The front matter as the source wrote it.
   class(vp_frontmatter_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),         intent(in)    :: doc      !< Document.
   integer(I4P),                    intent(in)    :: node     !< Node.
   logical,                         intent(in)    :: entering !< Entering.
   character(:), allocatable,       intent(out)   :: markdown !< Markdown.
   logical,                         intent(out)   :: handled  !< Mine.
   integer(I4P),                    intent(inout) :: stat     !< Status.
   character(:), allocatable,       intent(inout) :: errmsg   !< Message.

   markdown = ''
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   handled = .false.
   if (doc%node_kind(node) /= NODE_VP_FRONTMATTER .and. starts_document(doc, node)) then ! what would open a front
      select case(doc%node_kind(node))                                                    ! matter, written otherwise
      case(NODE_THEMATIC_BREAK) ! as the source wrote it, after a blank line if it would open a front matter
         handled = .true.
         if (entering) then
            markdown = break_line(doc, node)
            if (starts_with_delimiter(markdown)) markdown = LF//markdown
            markdown = markdown//LF
         endif
      case(NODE_TEXT)
         handled = starts_with_delimiter(doc%literal(node))
         if (handled .and. entering) markdown = BSLASH//escape_markdown(doc%literal(node), line_start=.true.)
      endselect
      return
   endif
   handled = doc%node_kind(node) == NODE_VP_FRONTMATTER
   if (.not. (handled .and. entering)) return
   markdown = '---'//doc%string_slot(node, STRING_VP_FRONTMATTER_LANGUAGE)//LF//doc%literal(node)//'---'// &
              doc%string_slot(node, STRING_VP_FRONTMATTER_CLOSING)//LF
   endsubroutine fm_write_markdown

   ! private
   function starts_document(doc, node) result(starts)
   !< True if a node is written first in the document: its first block, or the first text of its first paragraph.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: node   !< Node.
   logical                             :: starts !< Result.
   integer(I4P)                        :: up     !< Its parent.

   starts = .false.
   if (doc%prev_sibling(node) /= 0_I4P) return
   up = doc%parent(node)
   if (up == doc%root()) then
      starts = .true.
   elseif (up /= 0_I4P) then
      if (doc%node_kind(up) /= NODE_PARAGRAPH .or. doc%parent(up) /= doc%root()) return
      starts = doc%prev_sibling(up) == 0_I4P
   endif
   endfunction starts_document

   pure function starts_with_delimiter(s) result(starts)
   !< True if a text starts with `---` not followed by `-`: on the first line, it would open a front matter.
   character(*), intent(in) :: s      !< Text.
   logical                  :: starts !< Result.

   starts = .false.
   if (len(s) < 3) return
   if (s(1:3) /= '---') return
   starts = .true.
   if (len(s) > 3) starts = s(4:4) /= '-'
   endfunction starts_with_delimiter

   function break_line(doc, node) result(line)
   !< A thematic break's line as the source wrote it (its last line, leading spaces kept), `---` without a source.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Thematic break.
   character(:), allocatable           :: line !< Line.
   integer                             :: k    !< Position.

   line = '---'
   if (doc%span_first(node) < 1_I4P .or. doc%span_last(node) < doc%span_first(node) .or. &
       doc%span_last(node) > doc%source_length()) return
   line = doc%source_slice(doc%span_first(node), doc%span_last(node))
   k = index(line, LF, back=.true.)
   if (k > 0) line = line(k+1:)
   if (verify(line, ' ') == 0) line = '---'
   endfunction break_line
endmodule baruch_ext_frontmatter
