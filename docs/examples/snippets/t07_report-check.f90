call doc%load_file('run-report.md')
call options%parse(doc)
print '(A,I0,A)', 'run-report.md: ', doc%children_number(doc%root()), ' blocks'
