if (residual < TOLERANCE) then
   call report%begin_quote
   call report%paragraph('Converged after '//itoa(it)//' iterations: residual '//rtoa(residual)//' < '// &
                         rtoa(TOLERANCE)//'.')
   call report%end_quote
else
   call report%begin_quote
   call report%paragraph('Not converged after '//itoa(MAX_ITERATIONS)//' iterations.')
   call report%end_quote
endif
call report%heading(2, 'Input')
call report%code_block('[solver]'//new_line('a')//'n = '//itoa(N)//new_line('a')//'tolerance = '//rtoa(TOLERANCE)// &
                       new_line('a'), info='ini')
call report%finish(stat=stat, errmsg=errmsg)
if (stat /= 0) print '(A)', errmsg
