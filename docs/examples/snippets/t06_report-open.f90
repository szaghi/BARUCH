call report%open('run-report.md', stat=stat, errmsg=errmsg)
if (stat /= 0) then
   print '(A)', errmsg
   stop 1
endif
call report%heading(1, 'Run report: poisson-1d')
call report%paragraph('Solver '//report%md_strong('Jacobi')//' on '//report%md_code('-u'''' = 1')// &
                      ', u(0) = u(1) = 0.', raw=.true.)
