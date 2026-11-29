!run t06_report t06_report
!run t06_report-file cat run-report.md
program t06_report
!< Tutorial chapter 6: a solver-like loop writing its run report with the streaming writer, block by block, while it
!< runs; the report is then read back as a document.
use, intrinsic :: iso_fortran_env, only : real64
use baruch
implicit none
integer,      parameter   :: N = 16              !< Interior points.
integer,      parameter   :: MAX_ITERATIONS = 2000 !< Iterations at most.
integer,      parameter   :: EVERY = 100         !< Iterations between two rows of the residual table.
real(real64), parameter   :: TOLERANCE = 1.0e-3_real64 !< Residual to reach.
type(markdown_writer)     :: report              !< The run report.
type(markdown_document)   :: doc                 !< The report, read back.
type(markdown_options)    :: options             !< CommonMark, no extension.
character(:), allocatable :: errmsg              !< Message.
character(12)             :: row(2)              !< A row of the residual table.
real(real64)              :: u(0:N+1), v(0:N+1)  !< The solution, before and after an iteration.
real(real64)              :: h                   !< Grid spacing.
real(real64)              :: residual            !< Residual norm.
integer                   :: stat                !< Status.
integer                   :: it                  !< Iteration.
integer                   :: i                   !< Point.

!region open
call report%open('run-report.md', stat=stat, errmsg=errmsg)
if (stat /= 0) then
   print '(A)', errmsg
   stop 1
endif
call report%heading(1, 'Run report: poisson-1d')
call report%paragraph('Solver '//report%md_strong('Jacobi')//' on '//report%md_code('-u'''' = 1')// &
                      ', u(0) = u(1) = 0.', raw=.true.)
!endregion open

!region parameters
call report%heading(2, 'Parameters')
call report%begin_list
call report%item(report%md_code('n = '//itoa(N)), raw=.true.)
call report%item(report%md_code('tolerance = '//rtoa(TOLERANCE)), raw=.true.)
call report%item(report%md_code('max_iterations = '//itoa(MAX_ITERATIONS)), raw=.true.)
call report%end_list
!endregion parameters

!region loop
call report%heading(2, 'Residuals')
call report%begin_table([character(12) :: 'iteration', 'residual'], widths=[9, 8], &
                        align=[GFM_ALIGN_RIGHT, GFM_ALIGN_RIGHT])
h = 1.0_real64 / (N + 1)
u = 0.0_real64
do it=1, MAX_ITERATIONS
   v = u
   do i=1, N
      u(i) = 0.5_real64 * (v(i-1) + v(i+1) + h * h)
   enddo
   residual = maxval(abs(u(2:N-1) - 0.5_real64 * (u(1:N-2) + u(3:N) + h * h))) / (h * h)
   if (mod(it, EVERY) == 0 .or. residual < TOLERANCE) then
      row(1) = itoa(it)
      row(2) = rtoa(residual)
      call report%table_row(row)
   endif
   if (residual < TOLERANCE) exit
enddo
call report%end_table
!endregion loop

!region close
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
!endregion close

!region check
call doc%load_file('run-report.md')
call options%parse(doc)
print '(A,I0,A)', 'run-report.md: ', doc%children_number(doc%root()), ' blocks'
!endregion check

contains
   function itoa(i) result(s)
   !< An integer as text.
   integer, intent(in)       :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(16)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction itoa

   function rtoa(x) result(s)
   !< A real as text, two digits after the point.
   real(real64), intent(in)  :: x   !< Real.
   character(:), allocatable :: s   !< Text.
   character(16)             :: buf !< Buffer.

   write(buf, '(ES9.2)') x
   s = trim(adjustl(buf))
   endfunction rtoa
endprogram t06_report
