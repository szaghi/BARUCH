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
