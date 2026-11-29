!run residual_table residual_table
!run residual_table-file cat residuals.md
program residual_table
!< Cookbook: a residual table written row by row while the run goes; the file read in the middle of the run (as a
!< previewer, `tail -f` or another program would) is a document of the rows written so far.
use, intrinsic :: iso_fortran_env, only : real64
use baruch
implicit none
type(markdown_writer)   :: report  !< The report.
type(markdown_document) :: doc     !< The file, read while the run goes.
type(markdown_options)  :: options !< CommonMark, no extension.
character(10)           :: row(3)  !< A row.
real(real64)            :: rho, energy !< Two residuals.
integer                 :: step    !< Time step.

!region table
call report%open('residuals.md')
call report%heading(2, 'Residuals')
call report%begin_table([character(10) :: 'step', 'rho', 'energy'], widths=[4, 8, 8], &
                        align=[GFM_ALIGN_RIGHT, GFM_ALIGN_RIGHT, GFM_ALIGN_RIGHT])
rho = 1.0_real64
energy = 2.0_real64
do step=1, 6
   rho = rho * 0.31_real64
   energy = energy * 0.27_real64
   write(row(1), '(I0)') step
   write(row(2), '(ES9.2)') rho
   write(row(3), '(ES9.2)') energy
   call report%table_row(row)
   if (step == 3) call peek
enddo
call report%end_table
call report%finish
!endregion table

contains
   !region peek
   subroutine peek()
   !< Read the report while it is being written: every row so far is in the file.
   call doc%load_file('residuals.md')
   call options%parse(doc)
   print '(A,I0,A)', 'after step 3 the file has ', doc%lines_number(), ' lines:'
   write(*, '(A)', advance='no') doc%source()
   endsubroutine peek
   !endregion peek
endprogram residual_table
