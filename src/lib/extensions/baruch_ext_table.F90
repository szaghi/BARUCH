!< BARUCH, GFM tables: an extension written through the public interface only (plan step 5.1).
module baruch_ext_table
!< BARUCH, GFM tables: an extension written through the public interface only (plan step 5.1).
!<
!< The GFM spec 0.29-gfm, section "Tables (extension)", as cmark-gfm 0.29.0.gfm.14 reads it (`extensions/table.c`):
!<
!< - a **delimiter row** (cells of `-`, each optionally led and ended by `:`, separated by `|`, a leading and a trailing
!<   `|` optional) under a paragraph turns the paragraph's last line into the **header row** when the two have the same
!<   number of cells; the paragraph keeps its other lines. A paragraph whose last line did not match a delimiter row
!<   is not tried again (cmark-gfm's `TABLE_VISITED` flag);
!< - each following line that is not blank and that the core does not read as a block start (a block quote, a
!<   heading, a list item...) is a **body row**: cells beyond the header's count are dropped, missing ones are empty;
!< - a cell is the text between unescaped pipes, trimmed; `\|` is a pipe inside a cell (in a code span too), the
!<   backslash removed before the cell's inline content is parsed. The alignment of a column (`:--`, `:-:`, `--:`) is
!<   recorded in each of its cells.
!<
!< The extension's block start is tried after the core's (`block_start_after_core`: cmark-gfm's order), so the core
!< keeps its syntax: `---` under a paragraph is a setext underline, `- | -` a list item, and a row ends the table where
!< the core starts a block. During the parse a table holds transient blocks (a row line, its cell blocks of inline
!< content, `contains_inlines`); `post_process` turns them into the tree a client sees:
!<
!<    table (block)  >  table_row (inline kind, one line)  >  table_cell (inline kind)  >  inline content
!<
!< Rows and cells are registered as inline kinds so that the writer writes a row on one line (a block of inline
!< content, its inline nodes written in a row); the walk reports them as blocks (md4c's TR, TH/TD), the HTML is
!< cmark-gfm's (`<table>`, `<thead>`, `<tbody>`, `<tr>`, `<th align="...">`, `<td>`).
!<
!< Written back: `| a | b |` rows, the delimiter row after the header (`---`, `:--`, `:-:`, `--:`); the extension
!< declares `|` an inline trigger it never claims, so the writer escapes every `|` of a text (`\|`), in a table and out
!< of it (an unescaped one could make a table of a paragraph); a code span or raw HTML in a cell has its pipes escaped
!< by the extension (the cell reading removes the backslash before the inline parse). Not written back: a `|` in a
!< link's destination or title inside a cell, or in an autolink (the cell would split there).
use penf,             only : I4P
use baruch_document,  only : markdown_document
use baruch_extension, only : markdown_extension, CONTENT_BLOCKS, CONTENT_LINES, BLOCK_UNMATCHED, BLOCK_MATCHED
use baruch_kinds_nodes, only : NODE_PARAGRAPH, NODE_HEADING, NODE_LINK_REFERENCE_DEFINITION, NODE_TEXT, NODE_CODE, &
                              NODE_HTML_INLINE, NODE_ITEM, NODE_EXTENSION_FIRST
use baruch_walk,      only : EVENT_ENTER_BLOCK, EVENT_LEAVE_BLOCK
use baruch_status,    only : BARUCH_OK
implicit none
private
public :: gfm_table_extension
public :: NODE_GFM_TABLE, NODE_GFM_TABLE_ROW, NODE_GFM_TABLE_CELL
public :: SLOT_GFM_TABLE_COLUMNS, SLOT_GFM_ROW_HEADER, SLOT_GFM_CELL_ALIGN
public :: GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT

integer(I4P), parameter :: NODE_GFM_TABLE      = 1100_I4P !< A table (block).
integer(I4P), parameter :: NODE_GFM_TABLE_ROW  = 1101_I4P !< A row (inline kind, one line): the header row first.
integer(I4P), parameter :: NODE_GFM_TABLE_CELL = 1102_I4P !< A cell (inline kind) holding inline content.
integer(I4P), parameter :: KIND_ROW_LINE       = 1103_I4P !< Transient: a row's line while the blocks are parsed.
integer(I4P), parameter :: KIND_CELL_BLOCK     = 1104_I4P !< Transient: a cell, a block of inline content.

integer(I4P), parameter :: SLOT_GFM_TABLE_COLUMNS = 1_I4P !< Table: its columns (the header's cells).
integer(I4P), parameter :: SLOT_GFM_ROW_HEADER    = 1_I4P !< Row: 1 for the header row, 0 for a body row.
integer(I4P), parameter :: SLOT_GFM_CELL_ALIGN    = 1_I4P !< Cell: the alignment of its column, `GFM_ALIGN_*`.
integer(I4P), parameter :: SLOT_HEADER_FIRST      = 2_I4P !< Table, during the parse: first byte of the header line.
integer(I4P), parameter :: SLOT_HEADER_LAST       = 3_I4P !< Table, during the parse: last byte of the header line.
integer(I4P), parameter :: SLOT_AUTOCOMPLETED     = 4_I4P !< Table, during the parse: empty cells added to short rows.
integer(I4P), parameter :: STRING_ALIGNMENTS      = 2_I4P !< Table, during the parse: a `GFM_ALIGN_*` digit per column.

integer(I4P), parameter :: GFM_ALIGN_NONE   = 0_I4P !< No alignment (`---`).
integer(I4P), parameter :: GFM_ALIGN_LEFT   = 1_I4P !< Left (`:--`).
integer(I4P), parameter :: GFM_ALIGN_CENTER = 2_I4P !< Center (`:-:`).
integer(I4P), parameter :: GFM_ALIGN_RIGHT  = 3_I4P !< Right (`--:`).

integer(I4P), parameter :: AUTOCOMPLETED_MAX = 524288_I4P !< Empty cells added to short rows, at most (cmark-gfm's
                                                          !< `MAX_AUTOCOMPLETED_CELLS`): a row past it is not one.
character(*), parameter :: VISITED = 'gfm-table-visited' !< Paragraph attribute, during the parse: tried and failed.
character,    parameter :: LF = achar(10) !< Line feed.
character,    parameter :: BSLASH = achar(92) !< Backslash.

type, extends(markdown_extension) :: gfm_table_extension
   !< GFM tables: `name()` is "table".
   contains
      procedure, pass(self) :: name                   => table_name
      procedure, pass(self) :: register_kinds         => table_register_kinds
      procedure, pass(self) :: block_start            => table_block_start
      procedure, pass(self) :: block_start_after_core => table_block_start_after_core
      procedure, pass(self) :: block_continue         => table_block_continue
      procedure, pass(self) :: block_close            => table_block_close
      procedure, pass(self) :: block_content          => table_block_content
      procedure, pass(self) :: can_contain            => table_can_contain
      procedure, pass(self) :: contains_inlines       => table_contains_inlines
      procedure, pass(self) :: inline_triggers        => table_inline_triggers
      procedure, pass(self) :: post_process           => table_post_process
      procedure, pass(self) :: write_html             => table_write_html
      procedure, pass(self) :: write_markdown         => table_write_markdown
      procedure, pass(self) :: walk_event             => table_walk_event
      procedure, pass(self) :: interrupts_paragraph   => table_interrupts_paragraph
endtype gfm_table_extension

contains
   ! identity, kinds
   function table_name(self) result(name)
   !< Return "table".
   class(gfm_table_extension), intent(in) :: self !< Extension.
   character(:), allocatable              :: name !< Name.

   name = 'table'
   endfunction table_name

   subroutine table_register_kinds(self, doc, stat, errmsg)
   !< Register `table`, `table_row`, `table_cell` and the two transient kinds of the parse.
   class(gfm_table_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_GFM_TABLE, 'table', inline=.false., stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_GFM_TABLE_ROW, 'table_row', inline=.true., stat=stat, &
                                                 errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(NODE_GFM_TABLE_CELL, 'table_cell', inline=.true., stat=stat, &
                                                 errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(KIND_ROW_LINE, 'table_row_line', inline=.false., stat=stat, &
                                                 errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%register_kind(KIND_CELL_BLOCK, 'table_cell_block', inline=.false., stat=stat, &
                                                 errmsg=errmsg)
   endsubroutine table_register_kinds

   ! blocks
   function table_block_start_after_core(self) result(after)
   !< True: a table's lines are offered after the core's block starts, as cmark-gfm offers them.
   class(gfm_table_extension), intent(in) :: self  !< Extension.
   logical                                :: after !< Tried after the core.

   after = .true.
   endfunction table_block_start_after_core

   subroutine table_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                                paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open a table at a delimiter row under a paragraph (its last line the header), or a row line in a table.
   class(gfm_table_extension), intent(in)    :: self               !< Extension.
   type(markdown_document),    intent(inout) :: doc                !< Document.
   character(*),               intent(in)    :: line               !< Line.
   integer(I4P),               intent(in)    :: line_number        !< Line number.
   integer(I4P),               intent(in)    :: offset             !< First byte not consumed.
   integer(I4P),               intent(in)    :: column             !< Its column.
   integer(I4P),               intent(in)    :: indent             !< White space after it.
   integer(I4P),               intent(in)    :: container          !< Block it opens in.
   integer(I4P),               intent(in)    :: paragraph          !< Open paragraph.
   integer(I4P),               intent(in)    :: paragraph_first(:) !< Its lines.
   integer(I4P),               intent(in)    :: paragraph_last(:)  !< Its lines.
   integer(I4P),               intent(out)   :: node               !< New block.
   integer(I4P),               intent(out)   :: consumed           !< Bytes consumed.
   integer(I4P),               intent(out)   :: paragraph_taken    !< Paragraph lines taken.
   integer(I4P),               intent(inout) :: stat               !< Status.
   character(:), allocatable,  intent(inout) :: errmsg             !< Message.
   character(:), allocatable                 :: header             !< The paragraph's last line.
   integer(I4P), allocatable                 :: hc_first(:), hc_last(:) !< Header cells.
   integer(I4P), allocatable                 :: dc_first(:), dc_last(:) !< Delimiter cells.
   character(:), allocatable                 :: aligns             !< A digit per column.
   integer(I4P)                              :: ns                 !< First non-blank byte from the offset.
   integer(I4P)                              :: n                  !< Paragraph lines.
   integer(I4P)                              :: i                  !< Counter.
   integer(I4P)                              :: hs                 !< First non-blank byte of the header line.
   logical                                   :: ok                 !< A row.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   if (indent >= 4_I4P .or. container == 0_I4P) return
   ns = offset + skip_blank(line(offset:)) - 1_I4P
   if (ns > len(line, kind=I4P)) return ! a blank line
   if (paragraph == 0_I4P) then ! a row line of an open table
      if (doc%node_kind(container) /= NODE_GFM_TABLE) return
      if (doc%int_slot(container, SLOT_AUTOCOMPLETED) > AUTOCOMPLETED_MAX) return
      call parse_row(line(ns:), dc_first, dc_last, ok)
      if (.not. ok) return
      node = doc%new_node(KIND_ROW_LINE, stat=stat, errmsg=errmsg)
      return ! it takes the line: consumed 0, the rest of the line is its content
   endif
   ! a delimiter row under a paragraph
   if (doc%has_attribute(paragraph, VISITED)) return
   if (.not. is_delimiter_row(line(ns:))) return
   call parse_row(line(ns:), dc_first, dc_last, ok)
   if (.not. ok) return
   n = size(paragraph_first, kind=I4P)
   if (n == 0_I4P) return
   header = doc%source_slice(paragraph_first(n), paragraph_last(n))
   hs = skip_blank(header)
   ok = hs <= len(header, kind=I4P)
   if (ok) call parse_row(header(hs:), hc_first, hc_last, ok)
   if (ok) ok = size(hc_first) == size(dc_first)
   if (.not. ok) then ! cmark-gfm's TABLE_VISITED: this paragraph is not tried again
      call doc%set_attribute(paragraph, VISITED, '', stat=stat, errmsg=errmsg)
      return
   endif
   allocate(character(size(dc_first)) :: aligns)
   do i=1_I4P, size(dc_first, kind=I4P)
      aligns(i:i) = achar(48 + alignment(trim_cell(line(ns+dc_first(i)-1:ns+dc_last(i)-1))))
   enddo
   node = doc%new_node(NODE_GFM_TABLE, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_int_slot(node, SLOT_GFM_TABLE_COLUMNS, size(dc_first, kind=I4P))
   if (stat == BARUCH_OK) call doc%set_int_slot(node, SLOT_HEADER_FIRST, paragraph_first(n) + hs - 1_I4P)
   if (stat == BARUCH_OK) call doc%set_int_slot(node, SLOT_HEADER_LAST, paragraph_last(n))
   if (stat == BARUCH_OK) call doc%set_string_slot(node, STRING_ALIGNMENTS, aligns)
   consumed = len(line, kind=I4P) - offset + 1_I4P
   paragraph_taken = 1_I4P
   associate(unused => [line_number, column])
   endassociate
   endsubroutine table_block_start

   subroutine table_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, &
                                   stat, errmsg)
   !< A table continues on a line that is not blank and reads as a row (cmark-gfm's `matches`); a row line is one line.
   class(gfm_table_extension), intent(in)    :: self        !< Extension.
   type(markdown_document),    intent(inout) :: doc         !< Document.
   integer(I4P),               intent(in)    :: node        !< Open block.
   character(*),               intent(in)    :: line        !< Line.
   integer(I4P),               intent(in)    :: line_number !< Line number.
   integer(I4P),               intent(in)    :: offset      !< First byte not consumed.
   integer(I4P),               intent(in)    :: column      !< Its column.
   integer(I4P),               intent(in)    :: indent      !< White space after it.
   integer(I4P),               intent(out)   :: match       !< Answer.
   integer(I4P),               intent(out)   :: consumed    !< Bytes consumed.
   integer(I4P),               intent(inout) :: stat        !< Status.
   character(:), allocatable,  intent(inout) :: errmsg      !< Message.
   integer(I4P), allocatable                 :: c_first(:), c_last(:) !< Cells.
   integer(I4P)                              :: ns          !< First non-blank byte.
   logical                                   :: ok          !< A row.

   match = BLOCK_UNMATCHED
   consumed = 0_I4P
   if (doc%node_kind(node) /= NODE_GFM_TABLE) return
   ns = offset + skip_blank(line(offset:)) - 1_I4P
   if (ns > len(line, kind=I4P)) return
   call parse_row(line(ns:), c_first, c_last, ok)
   if (ok) match = BLOCK_MATCHED
   associate(unused => [line_number, column, indent, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine table_block_continue

   subroutine table_block_close(self, doc, node, lines_first, lines_last, stat, errmsg)
   !< A row line gets its cells (blocks of inline content, as many as the table's columns); a table gets its header
   !< row line, first, and its span from the header line.
   class(gfm_table_extension), intent(in)    :: self           !< Extension.
   type(markdown_document),    intent(inout) :: doc            !< Document.
   integer(I4P),               intent(in)    :: node           !< Block.
   integer(I4P),               intent(in)    :: lines_first(:) !< Its lines.
   integer(I4P),               intent(in)    :: lines_last(:)  !< Its lines.
   integer(I4P),               intent(inout) :: stat           !< Status.
   character(:), allocatable,  intent(inout) :: errmsg         !< Message.
   integer(I4P)                              :: header         !< Header row line.
   integer(I4P)                              :: table          !< The table of a row line.
   integer(I4P)                              :: made           !< Cells read from the line.

   select case(doc%node_kind(node))
   case(KIND_ROW_LINE)
      if (size(lines_first) == 0) return
      table = doc%parent(node)
      call add_cells(doc, node, table, lines_first(1), lines_last(1), made, stat, errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_int_slot(table, SLOT_AUTOCOMPLETED, doc%int_slot(table, SLOT_AUTOCOMPLETED) + &
                            doc%int_slot(table, SLOT_GFM_TABLE_COLUMNS) - made)
   case(NODE_GFM_TABLE)
      header = doc%new_node(KIND_ROW_LINE, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_int_slot(header, SLOT_GFM_ROW_HEADER, 1_I4P)
      call doc%set_span(header, doc%int_slot(node, SLOT_HEADER_FIRST), doc%int_slot(node, SLOT_HEADER_LAST))
      call doc%prepend_child(node, header, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call add_cells(doc, header, node, doc%int_slot(node, SLOT_HEADER_FIRST), doc%int_slot(node, SLOT_HEADER_LAST), &
                     made, stat, errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_span(node, doc%int_slot(node, SLOT_HEADER_FIRST), doc%span_last(node))
   endselect
   endsubroutine table_block_close

   function table_block_content(self, kind) result(content)
   !< A table holds rows (blocks while the parse runs); a row line takes its line.
   class(gfm_table_extension), intent(in) :: self    !< Extension.
   integer(I4P),               intent(in) :: kind    !< Kind.
   integer(I4P)                           :: content !< Content.

   content = CONTENT_BLOCKS
   if (kind == KIND_ROW_LINE) content = CONTENT_LINES
   endfunction table_block_content

   function table_can_contain(self, kind, child_kind) result(can)
   !< A table holds row lines only: any other block closes it.
   class(gfm_table_extension), intent(in) :: self       !< Extension.
   integer(I4P),               intent(in) :: kind       !< Kind.
   integer(I4P),               intent(in) :: child_kind !< Child kind.
   logical                                :: can        !< Result.

   can = kind == NODE_GFM_TABLE .and. child_kind == KIND_ROW_LINE
   endfunction table_can_contain

   function table_contains_inlines(self, kind) result(inlines)
   !< A cell's content is inline content.
   class(gfm_table_extension), intent(in) :: self    !< Extension.
   integer(I4P),               intent(in) :: kind    !< Kind.
   logical                                :: inlines !< Result.

   inlines = kind == KIND_CELL_BLOCK
   endfunction table_contains_inlines

   ! inlines
   function table_inline_triggers(self) result(chars)
   !< `|`, never claimed: declared so that the writer escapes it in text (a cell's or a paragraph's).
   class(gfm_table_extension), intent(in) :: self  !< Extension.
   character(:), allocatable              :: chars !< Triggers.

   chars = '|'
   endfunction table_inline_triggers

   ! post-processing
   subroutine table_post_process(self, doc, stat, errmsg)
   !< Turn each table's row lines and cell blocks into rows and cells of inline kinds; drop the parse's marks.
   class(gfm_table_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.
   integer(I4P)                              :: last   !< Last node before the edits.
   integer(I4P)                              :: n      !< Node.

   last = doc%last_node()
   do n=1_I4P, last
      if (.not. doc%is_node(n)) cycle
      select case(doc%node_kind(n))
      case(NODE_PARAGRAPH)
         if (doc%has_attribute(n, VISITED)) call doc%remove_attribute(n, VISITED)
      case(NODE_GFM_TABLE)
         call convert_table(doc, n, stat, errmsg)
         if (stat /= BARUCH_OK) return
      endselect
   enddo
   endsubroutine table_post_process

   ! output
   subroutine table_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< A table as cmark-gfm writes it: `<table>`, the header row in `<thead>`, the body rows in `<tbody>`, `<th>` and
   !< `<td>` with `align="left|center|right"`.
   class(gfm_table_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: html     !< HTML.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.
   character(:), allocatable                 :: tag      !< `th` or `td`.
   logical                                   :: header   !< A header row (or a cell of it).

   html = ''
   handled = .true.
   select case(doc%node_kind(node))
   case(NODE_GFM_TABLE)
      if (entering) then
         html = '<table>'//LF
      else
         html = '</table>'//LF
      endif
   case(NODE_GFM_TABLE_ROW)
      header = doc%int_slot(node, SLOT_GFM_ROW_HEADER) == 1_I4P
      if (entering) then
         if (header) then
            html = '<thead>'//LF
         elseif (first_body_row(doc, node)) then
            html = '<tbody>'//LF
         endif
         html = html//'<tr>'//LF
      else
         html = '</tr>'//LF
         if (header) then
            html = html//'</thead>'//LF
         elseif (doc%next_sibling(node) == 0_I4P) then
            html = html//'</tbody>'//LF
         endif
      endif
   case(NODE_GFM_TABLE_CELL)
      tag = 'td'
      if (doc%parent(node) /= 0_I4P) then
         if (doc%int_slot(doc%parent(node), SLOT_GFM_ROW_HEADER) == 1_I4P) tag = 'th'
      endif
      if (entering) then
         select case(doc%int_slot(node, SLOT_GFM_CELL_ALIGN))
         case(GFM_ALIGN_LEFT)
            html = '<'//tag//' align="left">'
         case(GFM_ALIGN_CENTER)
            html = '<'//tag//' align="center">'
         case(GFM_ALIGN_RIGHT)
            html = '<'//tag//' align="right">'
         case default
            html = '<'//tag//'>'
         endselect
      else
         html = '</'//tag//'>'//LF
      endif
   case default
      handled = .false.
   endselect
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine table_write_html

   subroutine table_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< A table as `| a | b |` rows, the delimiter row after the header; in a cell, a code span or raw HTML with its pipes
   !< escaped.
   class(gfm_table_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: markdown !< Markdown.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = .true.
   select case(doc%node_kind(node))
   case(NODE_GFM_TABLE) ! a block of inline content: its rows are written as lines
      if (.not. entering) then
         if (absorbs_next(doc, node)) markdown = LF ! a blank line, or the next block's first line is a row
      endif
   case(NODE_GFM_TABLE_ROW)
      if (entering) then
         if (doc%prev_sibling(node) /= 0_I4P) markdown = LF
         if (doc%first_child(node) == 0_I4P) markdown = markdown//'|' ! a row with no cell, built by hand
      elseif (doc%int_slot(node, SLOT_GFM_ROW_HEADER) == 1_I4P) then
         markdown = LF//delimiter_line(doc, node)
      endif
   case(NODE_GFM_TABLE_CELL)
      call cell_pieces(doc, node, entering, markdown)
   case(NODE_CODE)
      handled = in_cell(doc, node)
      if (handled .and. entering) markdown = code_span(escape_pipes(doc%literal(node)))
   case(NODE_HTML_INLINE)
      handled = in_cell(doc, node)
      if (handled .and. entering) markdown = escape_pipes(doc%literal(node))
   case default
      handled = .false.
   endselect
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine table_write_markdown

   subroutine table_walk_event(self, doc, node, entering, event, handled)
   !< Rows and cells are reported as blocks (md4c's TR, TH/TD), though their kinds are inline.
   class(gfm_table_extension), intent(in)  :: self     !< Extension.
   type(markdown_document),    intent(in)  :: doc      !< Document.
   integer(I4P),               intent(in)  :: node     !< Node.
   logical,                    intent(in)  :: entering !< Entering.
   integer(I4P),               intent(out) :: event    !< Event.
   logical,                    intent(out) :: handled  !< Mine.

   event = 0_I4P
   handled = doc%node_kind(node) == NODE_GFM_TABLE_ROW .or. doc%node_kind(node) == NODE_GFM_TABLE_CELL
   if (handled) event = merge(EVENT_ENTER_BLOCK, EVENT_LEAVE_BLOCK, entering)
   endsubroutine table_walk_event

   function table_interrupts_paragraph(self, kind) result(interrupts)
   !< True for a table: written on the line after a paragraph, its header row joins the paragraph as its last line,
   !< the delimiter row under it takes that line back and the paragraph keeps the others; the table reads as itself.
   class(gfm_table_extension), intent(in) :: self       !< Extension.
   integer(I4P),               intent(in) :: kind       !< Kind.
   logical                                :: interrupts !< Result.

   interrupts = kind == NODE_GFM_TABLE
   endfunction table_interrupts_paragraph

   ! private
   subroutine cell_pieces(doc, cell, entering, markdown)
   !< What a row writes around a cell's content: before it, the source's bytes between the previous cell's content (or
   !< the line's start) and this one's, after the last, the source's bytes to the line's end, when the row's source
   !< line still reads as that many cells and the bytes are what a row needs there (pipes and white space); else
   !< `| `, ` | `, ` |`. So a table keeps its padding, and an edited cell changes its line only.
   type(markdown_document),   intent(in)  :: doc      !< Document.
   integer(I4P),              intent(in)  :: cell     !< Cell.
   logical,                   intent(in)  :: entering !< Before its content (else after it).
   character(:), allocatable, intent(out) :: markdown !< Markdown.
   integer(I4P)                           :: row      !< Its row.
   integer(I4P)                           :: i        !< Its column.
   integer(I4P)                           :: n        !< The row's cells.
   integer(I4P)                           :: c        !< A cell.
   integer(I4P), allocatable              :: t1(:), t2(:) !< Each cell's content in the source (t2 < t1: empty).
   character(:), allocatable              :: piece    !< The source's bytes.
   logical                                :: ok       !< The row's source can be used.

   row = doc%parent(cell)
   n = doc%children_number(row)
   i = 0_I4P
   c = cell
   do while (c /= 0_I4P)
      i = i + 1_I4P
      c = doc%prev_sibling(c)
   enddo
   call source_cells(doc, row, n, t1, t2, ok)
   if (entering) then
      if (i == 1_I4P) then
         markdown = '| '
         if (.not. ok) return
         piece = doc%source_slice(doc%span_first(row), t1(1) - 1_I4P)
         if (verify(piece, ' '//achar(9)//'|') > 0 .or. count_pipes(piece) > 1_I4P) return
         if (count_pipes(piece) == 0_I4P) then ! no leading pipe: only before a letter (nothing a block starts with)
            if (.not. starts_with_letter(doc, cell)) return
         endif
         markdown = piece
      else
         markdown = ' | '
         if (.not. ok) return
         piece = doc%source_slice(t2(i-1) + 1_I4P, t1(i) - 1_I4P)
         if (verify(piece, ' '//achar(9)//'|') > 0 .or. count_pipes(piece) /= 1_I4P) return
         markdown = piece
      endif
   else
      markdown = ''
      if (doc%next_sibling(cell) /= 0_I4P) return
      markdown = ' |'
      if (.not. ok) return
      piece = doc%source_slice(t2(n) + 1_I4P, doc%span_last(row))
      if (verify(piece, ' '//achar(9)//'|') > 0 .or. count_pipes(piece) > 1_I4P) return
      if (count_pipes(piece) == 0_I4P .and. doc%first_child(cell) == 0_I4P) return ! an empty last cell needs its pipe
      markdown = piece
   endif
   endsubroutine cell_pieces

   subroutine source_cells(doc, row, n, t1, t2, ok)
   !< The bounds of each cell's content (trimmed) in the source line of a row (its span), read as the parser reads a
   !< row; `ok` false when the row has no span or its line reads as another number of cells than `n`.
   type(markdown_document),   intent(in)  :: doc    !< Document.
   integer(I4P),              intent(in)  :: row    !< Row.
   integer(I4P),              intent(in)  :: n      !< Its cells.
   integer(I4P), allocatable, intent(out) :: t1(:)  !< First byte of each cell's content.
   integer(I4P), allocatable, intent(out) :: t2(:)  !< Last byte (t2 < t1: an empty cell, t1 after its blanks).
   logical,                   intent(out) :: ok     !< Usable.
   character(:), allocatable              :: line   !< The row's line.
   integer(I4P), allocatable              :: c_first(:), c_last(:) !< Its cells.
   integer(I4P)                           :: a, b   !< Trimmed bounds.
   integer(I4P)                           :: ns     !< First non-blank byte.
   integer(I4P)                           :: i      !< Cell.
   integer(I4P)                           :: base   !< Source byte before the line's first.

   allocate(t1(n), t2(n))
   ok = .false.
   if (doc%span_first(row) < 1_I4P .or. doc%span_last(row) < doc%span_first(row) .or. &
       doc%span_last(row) > doc%source_length()) return
   line = doc%source_slice(doc%span_first(row), doc%span_last(row))
   if (index(line, LF) > 0) return
   ns = skip_blank(line)
   if (ns > len(line, kind=I4P)) return
   call parse_row(line(ns:), c_first, c_last, ok)
   if (.not. ok) return
   ok = size(c_first, kind=I4P) == n
   if (.not. ok) return
   base = doc%span_first(row) + ns - 2_I4P
   do i=1_I4P, n
      call trim_bounds(line(ns+c_first(i)-1:ns+c_last(i)-1), a, b)
      t1(i) = base + c_first(i) + a - 1_I4P
      t2(i) = base + c_first(i) + b - 1_I4P
   enddo
   endsubroutine source_cells

   function delimiter_line(doc, header) result(line)
   !< The delimiter row after a header row: the source's (the line after the header row's, its container prefixes
   !< left out, trailing white space dropped) when it reads as the same columns and alignments; else `| --- |` cells.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: header !< Header row.
   character(:), allocatable           :: line   !< Delimiter row.
   character(:), allocatable           :: source !< The source's line.
   integer(I4P), allocatable           :: c_first(:), c_last(:) !< Its cells.
   integer(I4P)                        :: a, b   !< Its bounds.
   integer(I4P)                        :: c      !< A cell of the header row.
   integer(I4P)                        :: i      !< Column.
   logical                             :: ok     !< Usable.

   line = '|'
   c = doc%first_child(header)
   do while (c /= 0_I4P)
      select case(doc%int_slot(c, SLOT_GFM_CELL_ALIGN))
      case(GFM_ALIGN_LEFT)
         line = line//' :-- |'
      case(GFM_ALIGN_CENTER)
         line = line//' :-: |'
      case(GFM_ALIGN_RIGHT)
         line = line//' --: |'
      case default
         line = line//' --- |'
      endselect
      c = doc%next_sibling(c)
   enddo
   if (doc%first_child(header) == 0_I4P) line = line//' --- |' ! a header with no cell, built by hand
   ! the source's
   a = doc%span_last(header)
   if (a < 1_I4P .or. a >= doc%source_length()) return
   do while (a <= doc%source_length())
      if (doc%source_slice(a, a) == LF) exit
      a = a + 1_I4P
   enddo
   a = a + 1_I4P
   b = a
   do while (b <= doc%source_length())
      if (doc%source_slice(b, b) == LF) exit
      b = b + 1_I4P
   enddo
   if (b <= a) return
   source = doc%source_slice(a, b - 1_I4P)
   i = verify(source, '> '//achar(9)) ! the container prefixes: block quote markers, indentation
   if (i == 0) return
   source = trim(source(i:))
   if (.not. is_delimiter_row(source)) return
   call parse_row(source, c_first, c_last, ok)
   if (.not. ok .or. size(c_first) /= doc%children_number(header)) return
   c = doc%first_child(header)
   do i=1, size(c_first)
      if (alignment(trim_cell(source(c_first(i):c_last(i)))) /= doc%int_slot(c, SLOT_GFM_CELL_ALIGN)) return
      c = doc%next_sibling(c)
   enddo
   line = source
   endfunction delimiter_line

   pure function count_pipes(s) result(n)
   !< The pipes of a string.
   character(*), intent(in) :: s !< String.
   integer(I4P)             :: n !< Pipes.
   integer(I4P)             :: k !< Position.

   n = 0_I4P
   do k=1_I4P, len(s, kind=I4P)
      if (s(k:k) == '|') n = n + 1_I4P
   enddo
   endfunction count_pipes

   function starts_with_letter(doc, cell) result(is)
   !< True if a cell's content starts with a text whose first character is an ASCII letter.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: cell !< Cell.
   logical                             :: is   !< Result.
   character(:), allocatable           :: text !< Its first text.

   is = .false.
   if (doc%first_child(cell) == 0_I4P) return
   if (doc%node_kind(doc%first_child(cell)) /= NODE_TEXT) return
   text = doc%literal(doc%first_child(cell))
   if (len(text) == 0) return
   is = (text(1:1) >= 'a' .and. text(1:1) <= 'z') .or. (text(1:1) >= 'A' .and. text(1:1) <= 'Z')
   endfunction starts_with_letter

   function absorbs_next(doc, table) result(absorbs)
   !< True if the block after a table would be read as its rows when written on the next line (a paragraph, a
   !< definition, a heading that may be written setext, an extension's block), and the writer would not separate them
   !< with a blank line: the source shows none between them, or there is no source and the table is in an item of a
   !< tight list.
   type(markdown_document), intent(in) :: doc     !< Document.
   integer(I4P),            intent(in) :: table   !< Table.
   logical                             :: absorbs !< Result.
   integer(I4P)                        :: next    !< The next block.
   integer(I4P)                        :: a, b    !< The source between them.
   integer(I4P)                        :: k       !< Position.
   integer(I4P)                        :: ends    !< Line endings between them.
   integer(I4P)                        :: up      !< The table's parent.

   absorbs = .false.
   next = doc%next_sibling(table)
   if (next == 0_I4P) return
   select case(doc%node_kind(next))
   case(NODE_PARAGRAPH, NODE_HEADING, NODE_LINK_REFERENCE_DEFINITION)
   case default
      if (doc%node_kind(next) < NODE_EXTENSION_FIRST) return
   endselect
   a = doc%span_last(table)
   b = doc%span_first(next)
   if (a < 1_I4P .or. b <= a .or. b > doc%source_length()) then ! no source: the writer separates them with a blank
      up = doc%parent(table)                                     ! line, but in an item of a tight list
      absorbs = doc%node_kind(up) == NODE_ITEM
      if (absorbs) absorbs = doc%list_tight(doc%parent(up))
      return
   endif
   ends = 0_I4P
   do k=a+1_I4P, b-1_I4P
      if (doc%source_slice(k, k) == LF) ends = ends + 1_I4P
   enddo
   absorbs = ends < 2_I4P
   endfunction absorbs_next

   pure function skip_blank(s) result(i)
   !< Return the first byte of `s` that is not a space or a tab (`len(s) + 1` if none).
   character(*), intent(in) :: s !< String.
   integer(I4P)             :: i !< Position.

   i = 1_I4P
   do while (i <= len(s, kind=I4P))
      if (s(i:i) /= ' ' .and. s(i:i) /= achar(9)) exit
      i = i + 1_I4P
   enddo
   endfunction skip_blank

   pure function is_spacechar(c) result(is)
   !< True for cmark-gfm's `spacechar`: space, tab, vertical tab, form feed.
   character, intent(in) :: c  !< Character.
   logical                :: is !< Result.

   is = c == ' ' .or. c == achar(9) .or. c == achar(11) .or. c == achar(12)
   endfunction is_spacechar

   pure function cell_end(s, i) result(n)
   !< cmark-gfm's `table_cell_end` at `s(i:)`: a pipe and the spacechars after it; 0 if no pipe.
   character(*), intent(in) :: s !< Row.
   integer(I4P), intent(in) :: i !< Position.
   integer(I4P)             :: n !< Bytes.

   n = 0_I4P
   if (i > len(s, kind=I4P)) return
   if (s(i:i) /= '|') return
   n = 1_I4P
   do while (i + n <= len(s, kind=I4P))
      if (.not. is_spacechar(s(i+n:i+n))) exit
      n = n + 1_I4P
   enddo
   endfunction cell_end

   pure function cell_content(s, i) result(n)
   !< cmark-gfm's `table_cell` at `s(i:)`, `(escaped_char | [^|])+` matched longest by re2c: every byte up to a pipe
   !< that no backslash precedes (a backslash is a byte of the cell, or escapes the pipe after it); 0 if none.
   character(*), intent(in) :: s !< Row.
   integer(I4P), intent(in) :: i !< Position.
   integer(I4P)             :: n !< Bytes.
   integer(I4P)             :: k !< Position.

   k = i
   do while (k <= len(s, kind=I4P))
      if (s(k:k) == '|') then
         if (k == i) exit
         if (s(k-1:k-1) /= BSLASH) exit
      endif
      k = k + 1_I4P
   enddo
   n = k - i
   endfunction cell_content

   pure subroutine parse_row(s, c_first, c_last, ok)
   !< Read a row (cmark-gfm's `row_from_string` on one line): an optional leading pipe, then cells separated by
   !< pipes; `c_first(i):c_last(i)` the bytes of cell `i` before trimming. `ok` false for a row of no cell.
   character(*),              intent(in)  :: s          !< The line, from its first non-blank byte.
   integer(I4P), allocatable, intent(out) :: c_first(:) !< First byte of each cell.
   integer(I4P), allocatable, intent(out) :: c_last(:)  !< Last byte of each.
   logical,                   intent(out) :: ok         !< A row.
   integer(I4P), allocatable              :: grown(:)   !< Grown bounds.
   integer(I4P)                           :: o          !< Position.
   integer(I4P)                           :: cm, pm     !< Cell and pipe bytes.
   integer(I4P)                           :: n          !< Cells.

   allocate(c_first(8), c_last(8))
   n = 0_I4P
   o = 1_I4P + cell_end(s, 1_I4P)
   do while (o <= len(s, kind=I4P))
      cm = cell_content(s, o)
      pm = cell_end(s, o + cm)
      if (cm > 0_I4P .or. pm > 0_I4P) then
         n = n + 1_I4P
         if (n > size(c_first, kind=I4P)) then
            allocate(grown(2 * size(c_first)))
            grown(1:size(c_first)) = c_first
            call move_alloc(grown, c_first)
            allocate(grown(2 * size(c_last)))
            grown(1:size(c_last)) = c_last
            call move_alloc(grown, c_last)
         endif
         c_first(n) = o
         c_last(n) = o + cm - 1_I4P
      endif
      o = o + cm + pm
      if (pm == 0_I4P) exit
   enddo
   c_first = c_first(1:n)
   c_last = c_last(1:n)
   ok = n > 0_I4P
   endsubroutine parse_row

   pure function is_delimiter_row(s) result(is)
   !< cmark-gfm's `table_start`: `[|]? marker ([|] marker)* [|]? spacechar*` to the end of the line, a marker being
   !< `spacechar* :? -+ :? spacechar*`.
   character(*), intent(in) :: s  !< The line, from its first non-blank byte.
   logical                  :: is !< Result.
   integer(I4P)             :: o  !< Position.
   integer(I4P)             :: m  !< Marker bytes.
   integer(I4P)             :: markers !< Markers read.

   is = .false.
   o = 1_I4P
   if (len(s) == 0) return
   if (s(1:1) == '|') o = 2_I4P
   markers = 0_I4P
   do
      m = marker(o)
      if (m == 0_I4P) exit
      markers = markers + 1_I4P
      o = o + m
      if (o > len(s, kind=I4P)) exit
      if (s(o:o) /= '|') exit
      o = o + 1_I4P
   enddo
   if (markers == 0_I4P) return
   do while (o <= len(s, kind=I4P))
      if (.not. is_spacechar(s(o:o))) return
      o = o + 1_I4P
   enddo
   is = .true.

   contains
      pure function marker(i) result(n)
      !< The bytes of a marker at `s(i:)`, 0 if none.
      integer(I4P), intent(in) :: i !< Position.
      integer(I4P)             :: n !< Bytes.
      integer(I4P)             :: k !< Position.
      integer(I4P)             :: d !< Dashes.

      n = 0_I4P
      k = i
      do while (k <= len(s, kind=I4P))
         if (.not. is_spacechar(s(k:k))) exit
         k = k + 1_I4P
      enddo
      if (k <= len(s, kind=I4P)) then
         if (s(k:k) == ':') k = k + 1_I4P
      endif
      d = 0_I4P
      do while (k <= len(s, kind=I4P))
         if (s(k:k) /= '-') exit
         k = k + 1_I4P
         d = d + 1_I4P
      enddo
      if (d == 0_I4P) return
      if (k <= len(s, kind=I4P)) then
         if (s(k:k) == ':') k = k + 1_I4P
      endif
      do while (k <= len(s, kind=I4P))
         if (.not. is_spacechar(s(k:k))) exit
         k = k + 1_I4P
      enddo
      n = k - i
      endfunction marker
   endfunction is_delimiter_row

   pure function trim_cell(s) result(t)
   !< Return a cell's bytes without the white space at both ends (cmark's `cmark_strbuf_trim`).
   character(*), intent(in)  :: s !< Cell.
   character(:), allocatable :: t !< Trimmed.
   integer(I4P)              :: a, b !< Bounds.

   call trim_bounds(s, a, b)
   t = s(a:b)
   endfunction trim_cell

   pure subroutine trim_bounds(s, a, b)
   !< The bounds of `s` without the white space (space, tab, LF, VT, FF, CR) at both ends; `b = a - 1` if all white.
   character(*), intent(in)  :: s    !< String.
   integer(I4P), intent(out) :: a, b !< Bounds.

   a = 1_I4P
   b = len(s, kind=I4P)
   do while (a <= b)
      if (index(' '//achar(9)//achar(10)//achar(11)//achar(12)//achar(13), s(a:a)) == 0) exit
      a = a + 1_I4P
   enddo
   do while (b >= a)
      if (index(' '//achar(9)//achar(10)//achar(11)//achar(12)//achar(13), s(b:b)) == 0) exit
      b = b - 1_I4P
   enddo
   endsubroutine trim_bounds

   pure function alignment(cell) result(align)
   !< The alignment a delimiter cell gives its column.
   character(*), intent(in) :: cell  !< Delimiter cell, trimmed.
   integer(I4P)             :: align !< `GFM_ALIGN_*`.
   logical                  :: left, right !< Colons.

   align = GFM_ALIGN_NONE
   if (len(cell) == 0) return
   left = cell(1:1) == ':'
   right = cell(len(cell):len(cell)) == ':'
   if (left .and. right) then
      align = GFM_ALIGN_CENTER
   elseif (left) then
      align = GFM_ALIGN_LEFT
   elseif (right) then
      align = GFM_ALIGN_RIGHT
   endif
   endfunction alignment

   pure function unescape_pipes(s) result(u)
   !< Return a cell's bytes with the backslash of each `\|` removed (cmark-gfm's `unescape_pipes`).
   character(*), intent(in)  :: s !< Cell.
   character(:), allocatable :: u !< Unescaped.
   integer(I4P)              :: r, w !< Read and write positions.

   allocate(character(len(s)) :: u)
   w = 0_I4P
   r = 1_I4P
   do while (r <= len(s, kind=I4P))
      if (s(r:r) == BSLASH .and. r < len(s, kind=I4P)) then
         if (s(r+1:r+1) == '|') r = r + 1_I4P
      endif
      w = w + 1_I4P
      u(w:w) = s(r:r)
      r = r + 1_I4P
   enddo
   u = u(1:w)
   endfunction unescape_pipes

   pure function escape_pipes(s) result(e)
   !< Return a text with a backslash before each pipe: what `unescape_pipes` reads back as the text.
   character(*), intent(in)  :: s !< Text.
   character(:), allocatable :: e !< Escaped.
   integer(I4P)              :: k !< Position.
   integer(I4P)              :: w !< Bytes written.

   allocate(character(len(s) + count_pipes(s)) :: e)
   w = 0_I4P
   do k=1_I4P, len(s, kind=I4P)
      if (s(k:k) == '|') then
         e(w+1:w+2) = BSLASH//'|'
         w = w + 2_I4P
      else
         e(w+1:w+1) = s(k:k)
         w = w + 1_I4P
      endif
   enddo
   endfunction escape_pipes

   pure function code_span(content) result(span)
   !< Return a code span holding `content` as its literal: the shortest backtick string the content does not hold, a
   !< space inside each delimiter when the content starts or ends with a backtick, or with a space at both ends (not
   !< all spaces).
   character(*), intent(in)  :: content !< Literal.
   character(:), allocatable :: span    !< Code span.
   integer(I4P)              :: ticks   !< Backticks of the delimiters.
   integer(I4P)              :: run     !< A run of backticks in the content.
   integer(I4P)              :: k       !< Position.
   logical                   :: taken   !< A run of `ticks` backticks is in the content.
   logical                   :: pad     !< Spaces inside the delimiters.

   ticks = 1_I4P
   do
      taken = .false.
      run = 0_I4P
      do k=1_I4P, len(content, kind=I4P) + 1_I4P
         if (k <= len(content, kind=I4P)) then
            if (content(k:k) == '`') then
               run = run + 1_I4P
               cycle
            endif
         endif
         if (run == ticks) taken = .true.
         run = 0_I4P
      enddo
      if (.not. taken) exit
      ticks = ticks + 1_I4P
   enddo
   pad = .false.
   if (len(content) > 0) then
      pad = content(1:1) == '`' .or. content(len(content):len(content)) == '`'
      if (.not. pad) pad = content(1:1) == ' ' .and. content(len(content):len(content)) == ' ' .and. &
                           verify(content, ' ') > 0
   endif
   if (pad) then
      span = repeat('`', ticks)//' '//content//' '//repeat('`', ticks)
   else
      span = repeat('`', ticks)//content//repeat('`', ticks)
   endif
   endfunction code_span

   function in_cell(doc, node) result(is)
   !< True if a node is inside a table cell.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Node.
   logical                             :: is   !< Result.
   integer(I4P)                        :: up   !< Ancestor.

   is = .false.
   up = doc%parent(node)
   do while (up /= 0_I4P)
      if (doc%node_kind(up) == NODE_GFM_TABLE_CELL) then
         is = .true.
         return
      endif
      if (doc%node_kind(up) < NODE_EXTENSION_FIRST .and. .not. doc%kind_is_inline(doc%node_kind(up))) return
      up = doc%parent(up)
   enddo
   endfunction in_cell

   function first_body_row(doc, row) result(is)
   !< True if a body row has no body row before it.
   type(markdown_document), intent(in) :: doc !< Document.
   integer(I4P),            intent(in) :: row !< Row.
   logical                             :: is  !< Result.
   integer(I4P)                        :: p   !< A row before it.

   is = .true.
   p = doc%prev_sibling(row)
   do while (p /= 0_I4P)
      if (doc%int_slot(p, SLOT_GFM_ROW_HEADER) /= 1_I4P) then
         is = .false.
         return
      endif
      p = doc%prev_sibling(p)
   enddo
   endfunction first_body_row

   subroutine add_cells(doc, row, table, first, last, made, stat, errmsg)
   !< Give a row line its cell blocks: the cells of the source bytes `first:last` (as many as the table's columns),
   !< each holding a text of its content (trimmed, `\|` unescaped), then empty cells up to the columns. `made` the
   !< cells read.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: row    !< Row line.
   integer(I4P),              intent(in)    :: table  !< Its table.
   integer(I4P),              intent(in)    :: first  !< First byte of the line's content.
   integer(I4P),              intent(in)    :: last   !< Last byte.
   integer(I4P),              intent(out)   :: made   !< Cells read from the line.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   character(:), allocatable                :: line   !< The bytes.
   character(:), allocatable                :: aligns !< The columns' alignments.
   integer(I4P), allocatable                :: c_first(:), c_last(:) !< Cells.
   integer(I4P)                             :: columns !< The table's columns.
   integer(I4P)                             :: ns     !< First non-blank byte.
   integer(I4P)                             :: i      !< Column.
   integer(I4P)                             :: a, b   !< A cell's trimmed bounds in the line.
   integer(I4P)                             :: cell   !< Cell block.
   integer(I4P)                             :: text   !< Its text.
   logical                                  :: ok     !< A row.

   made = 0_I4P
   columns = doc%int_slot(table, SLOT_GFM_TABLE_COLUMNS)
   aligns = doc%string_slot(table, STRING_ALIGNMENTS)
   line = doc%source_slice(first, last)
   ns = skip_blank(line)
   ok = .false.
   if (ns <= len(line, kind=I4P)) call parse_row(line(ns:), c_first, c_last, ok)
   if (.not. ok) allocate(c_first(0), c_last(0))
   do i=1_I4P, columns
      cell = doc%new_node(KIND_CELL_BLOCK, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      if (i <= len(aligns, kind=I4P)) call doc%set_int_slot(cell, SLOT_GFM_CELL_ALIGN, &
                                                            iachar(aligns(i:i), kind=I4P) - 48_I4P)
      call doc%append_child(row, cell, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      if (i > size(c_first, kind=I4P)) cycle
      made = made + 1_I4P
      call trim_bounds(line(ns+c_first(i)-1:ns+c_last(i)-1), a, b)
      a = ns + c_first(i) - 2_I4P + a ! the bounds in `line`
      b = ns + c_first(i) - 2_I4P + b
      if (b < a) cycle ! an empty cell
      call doc%set_span(cell, first + a - 1_I4P, first + b - 1_I4P)
      text = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_literal(text, unescape_pipes(line(a:b)), stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
      call doc%set_span(text, first + a - 1_I4P, first + b - 1_I4P)
      call doc%append_child(cell, text, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   enddo
   endsubroutine add_cells

   subroutine convert_table(doc, table, stat, errmsg)
   !< Replace a table's row lines and cell blocks by rows and cells of inline kinds, their content moved; reset the
   !< table's slots of the parse.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: table  !< Table.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   integer(I4P)                             :: r, nr  !< A row line and the next.
   integer(I4P)                             :: c, nc  !< A cell block and the next.
   integer(I4P)                             :: k, nk  !< A content node and the next.
   integer(I4P)                             :: row    !< New row.
   integer(I4P)                             :: cell   !< New cell.

   r = doc%first_child(table)
   do while (r /= 0_I4P)
      nr = doc%next_sibling(r)
      if (doc%node_kind(r) == KIND_ROW_LINE) then
         row = doc%new_node(NODE_GFM_TABLE_ROW, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         call doc%set_int_slot(row, SLOT_GFM_ROW_HEADER, doc%int_slot(r, SLOT_GFM_ROW_HEADER))
         call doc%set_span(row, doc%span_first(r), doc%span_last(r))
         c = doc%first_child(r)
         do while (c /= 0_I4P)
            nc = doc%next_sibling(c)
            cell = doc%new_node(NODE_GFM_TABLE_CELL, stat=stat, errmsg=errmsg)
            if (stat /= BARUCH_OK) return
            call doc%set_int_slot(cell, SLOT_GFM_CELL_ALIGN, doc%int_slot(c, SLOT_GFM_CELL_ALIGN))
            if (doc%span_last(c) >= doc%span_first(c) .and. doc%span_first(c) > 0_I4P) &
               call doc%set_span(cell, doc%span_first(c), doc%span_last(c))
            k = doc%first_child(c)
            do while (k /= 0_I4P)
               nk = doc%next_sibling(k)
               call doc%append_child(cell, k, stat=stat, errmsg=errmsg)
               if (stat /= BARUCH_OK) return
               k = nk
            enddo
            call doc%append_child(row, cell, stat=stat, errmsg=errmsg)
            if (stat /= BARUCH_OK) return
            c = nc
         enddo
         call doc%insert_before(r, row, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         call doc%unlink(r, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
      r = nr
   enddo
   call doc%set_int_slot(table, SLOT_HEADER_FIRST, 0_I4P)
   call doc%set_int_slot(table, SLOT_HEADER_LAST, 0_I4P)
   call doc%set_int_slot(table, SLOT_AUTOCOMPLETED, 0_I4P)
   call doc%set_string_slot(table, STRING_ALIGNMENTS, '')
   endsubroutine convert_table
endmodule baruch_ext_table
