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
