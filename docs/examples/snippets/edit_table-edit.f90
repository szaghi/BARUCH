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
