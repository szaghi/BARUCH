subroutine peek()
!< Read the report while it is being written: every row so far is in the file.
call doc%load_file('residuals.md')
call options%parse(doc)
print '(A,I0,A)', 'after step 3 the file has ', doc%lines_number(), ' lines:'
write(*, '(A)', advance='no') doc%source()
endsubroutine peek
