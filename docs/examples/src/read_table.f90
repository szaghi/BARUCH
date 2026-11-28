!run read_table read_table
program read_table
!< Cookbook: read the GFM table of a page into arrays: a name, an integer and a real per row.
use baruch
implicit none
type(markdown_document)        :: doc      !< The page.
type(markdown_options)         :: options  !< CommonMark and GFM tables.
character(:),      allocatable :: errmsg   !< Message.
character(:),      allocatable :: text     !< A cell's text.
character(len=16), allocatable :: solver(:) !< First column.
integer,           allocatable :: steps(:) !< Second column.
real,              allocatable :: residual(:) !< Third column.
integer                        :: table    !< The table.
integer                        :: row      !< A row.
integer                        :: cell     !< A cell.
integer                        :: rows     !< Body rows.
integer                        :: r        !< Counter.
integer                        :: stat     !< Status.

!region read
call options%register(gfm_table_extension())
call doc%load_file('runs.md', stat=stat, errmsg=errmsg)
if (stat /= BARUCH_OK) error stop errmsg
call options%parse(doc)
table = doc%first_child(doc%root()) ! the first table of the page
do while (table /= 0 .and. doc%node_kind(table) /= NODE_GFM_TABLE)
   table = doc%next_sibling(table)
enddo
rows = doc%children_number(table) - 1 ! the header row first
allocate(solver(rows), steps(rows), residual(rows))
row = doc%next_sibling(doc%first_child(table))
do r=1, rows
   cell = doc%first_child(row)
   solver(r) = cell_text(cell)
   cell = doc%next_sibling(cell)
   text = cell_text(cell)
   read(text, *) steps(r)
   cell = doc%next_sibling(cell)
   text = cell_text(cell)
   read(text, *) residual(r)
   row = doc%next_sibling(row)
enddo
!endregion read
do r=1, rows
   print '(A16,I6,ES10.2)', solver(r), steps(r), residual(r)
enddo

contains
   !region cell_text
   function cell_text(cell) result(text)
   !< The text of a cell: its text nodes and code spans, in order (emphasis and links walked through).
   integer, intent(in)       :: cell !< Cell.
   character(:), allocatable :: text !< Its text.
   integer                   :: n    !< A node inside it.

   text = ''
   n = doc%first_child(cell)
   do while (n /= 0)
      if (doc%node_kind(n) == NODE_TEXT .or. doc%node_kind(n) == NODE_CODE) text = text//doc%literal(n)
      if (doc%first_child(n) /= 0) then ! depth first, inside the cell
         n = doc%first_child(n)
         cycle
      endif
      do while (n /= cell)
         if (doc%next_sibling(n) /= 0) exit
         n = doc%parent(n)
      enddo
      if (n == cell) exit
      n = doc%next_sibling(n)
   enddo
   endfunction cell_text
   !endregion cell_text
endprogram read_table
