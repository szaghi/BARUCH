call report%heading(2, 'Parameters')
call report%begin_list
call report%item(report%md_code('n = '//itoa(N)), raw=.true.)
call report%item(report%md_code('tolerance = '//rtoa(TOLERANCE)), raw=.true.)
call report%item(report%md_code('max_iterations = '//itoa(MAX_ITERATIONS)), raw=.true.)
call report%end_list
