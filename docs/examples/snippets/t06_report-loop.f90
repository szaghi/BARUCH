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
