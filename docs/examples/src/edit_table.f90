!run edit_table edit_table; diff results.md results-new.md
program edit_table
!< Cookbook: change one cell of a GFM table and write the page back: the diff is that one line.
use baruch
implicit none
type(markdown_document)   :: doc     !< The page.
type(markdown_options)    :: options !< CommonMark and GFM tables.
character(:), allocatable :: errmsg  !< Message.
integer                   :: table   !< The table.
integer                   :: row     !< A row.
integer                   :: cell    !< A cell.
integer                   :: stat    !< Status.

!region edit
call options%register(gfm_table_extension())
call doc%load_file('results.md')
call options%parse(doc)
table = doc%first_child(doc%root())
do while (table /= 0 .and. doc%node_kind(table) /= NODE_GFM_TABLE)
   table = doc%next_sibling(table)
enddo
row = doc%first_child(table) ! the row of "SOR (1.9)"
do while (doc%literal(doc%first_child(doc%first_child(row))) /= 'SOR (1.9)')
   row = doc%next_sibling(row)
enddo
cell = doc%next_sibling(doc%first_child(row)) ! its "Steps" cell
call doc%set_literal(doc%first_child(cell), '58')
call options%write_markdown_file(doc, 'results-new.md', stat=stat, errmsg=errmsg)
if (stat /= BARUCH_OK) print '(A)', errmsg
!endregion edit
endprogram edit_table
