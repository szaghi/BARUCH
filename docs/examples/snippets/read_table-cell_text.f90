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
