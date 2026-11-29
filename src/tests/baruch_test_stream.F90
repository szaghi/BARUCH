!< BARUCH test: the streaming writer, its documents read back, its errors, and a writer killed between two blocks.
program baruch_test_stream
!< BARUCH test: the streaming writer, its documents read back, its errors, and a writer killed between two blocks.
!<
!< The gate of plan step 4.1. With no argument (as `scripts/run_tests.sh` and `fpm test` run it, from the project's
!< root, where its files are written and removed): 33 scripted documents are read back equal (`markdown_document%equal`)
!< to their expected Markdown, the last 3 (tables with `align=`, plan szaghi/BARUCH#8 step 1.1) also byte for byte,
!< parsed with the GFM table extension to cells holding their column's alignment, and the first of them written again
!< by the tree writer to the same bytes; misuses (a mismatched `end_*`, a wrong cell count, containers left open at `finish`, a
!< writer not open, sinks that cannot take text) set `stat` and write nothing; the helpers and `escape_markdown`'s
!< `line_end`; the tree writer's `crlf`; and, for k = 1 to 6, a child process (this program, `child k FILE`) killed by
!< SIGKILL right after its k-th block leaves a file whose re-read has exactly k blocks, the first k of the script.
!<
!< `rows N FILE` writes a table of N rows and prints the resident set size (`VmRSS`, Linux) every N/10 rows: the
!< memory check of `scripts/stream_memory.sh`, kept out of the deterministic run.
use baruch
use baruch_writer, only : escape_markdown
use penf,          only : I4P, R8P
implicit none
character,    parameter :: LF = achar(10)           !< Line feed.
character,    parameter :: CR = achar(13)           !< Carriage return.
character,    parameter :: BS = achar(92)           !< Backslash (not a literal: nvfortran reads it as an escape).
character(*), parameter :: FILE = 'baruch_test_stream.md' !< The documents' file, in the working directory.
integer,      parameter :: DOCUMENTS = 33           !< Scripted documents.
integer,      parameter :: PLAIN_DOCUMENTS = 30     !< The documents before the aligned tables.
integer(I4P), parameter :: ALIGNS(4, 3) = reshape([GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT,  &
                                                   GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT,  &
                                                   GFM_ALIGN_RIGHT, GFM_ALIGN_CENTER, GFM_ALIGN_LEFT, GFM_ALIGN_NONE], &
                                                  [4, 3]) !< The columns' alignments of the aligned tables.
integer,      parameter :: CRASH_BLOCKS = 6         !< Blocks of the crash script.
character(256)          :: arg                      !< A command argument.
integer                 :: failures                 !< Failed checks.

failures = 0
call get_command_argument(1, arg)
select case(trim(arg))
case('child')
   call child
case('rows')
   call rows
case default
   call test_documents
   call test_errors
   call test_helpers
   call test_crash
   if (failures > 0) then
      print '(A,I0,A)', 'baruch_test_stream: ', failures, ' failure(s)'
      error stop 1
   endif
   print '(A)', 'baruch_test_stream: ok'
endselect

contains
   subroutine test_documents()
   !< Each scripted document reads back equal to its expected Markdown; the aligned tables (the documents after
   !< PLAIN_DOCUMENTS) are also their expected bytes, and their cells, parsed with the GFM table extension, hold their
   !< column's alignment; the first aligned table, parsed and written by the tree writer, gives its bytes again.
   character(:), allocatable :: expected !< The expected Markdown.
   character(:), allocatable :: rewrite  !< The tree writer's Markdown of the first aligned table.
   integer                   :: k        !< Counter.
   integer                   :: good     !< Documents read back equal.
   integer                   :: aligned  !< Columns of the aligned tables read back with their alignment.
   logical                   :: ok       !< A document read back equal.

   good = 0
   aligned = 0
   do k=1, DOCUMENTS
      call script(k, expected)
      ok = reads_back(FILE, expected, 'document '//str(k))
      if (k > PLAIN_DOCUMENTS) then
         if (.not. same_bytes(file_bytes(FILE), expected)) then
            call check(.false., 'document '//str(k)//': bytes'//LF//'--- written:'//LF//file_bytes(FILE)// &
                       '--- expected:'//LF//expected)
            ok = .false.
         endif
         aligned = aligned + aligned_columns(FILE, ALIGNS(:, k - PLAIN_DOCUMENTS), 'document '//str(k))
         if (k == PLAIN_DOCUMENTS + 1) then
            rewrite = tree_rewrite(FILE)
            call check(same_bytes(rewrite, expected), 'document '//str(k)//': the tree writer writes it again as'// &
                       LF//rewrite)
         endif
      endif
      if (ok) good = good + 1
   enddo
   call remove(FILE)
   print '(A,I0,A,I0,A)', 'documents: ', good, '/', DOCUMENTS, ' read back equal to their expected trees'
   print '(A,I0,A,I0,A)', 'aligned columns: ', aligned, '/', size(ALIGNS), ' read back (GFM) with their alignment'
   endsubroutine test_documents

   subroutine script(k, expected)
   !< Write the k-th scripted document into FILE; return the Markdown it must read back as.
   integer,                   intent(in)  :: k        !< Document.
   character(:), allocatable, intent(out) :: expected !< The expected Markdown.
   type(markdown_writer)                  :: w        !< Writer.
   character(:), allocatable              :: errmsg   !< Message.
   character(:), allocatable              :: bytes    !< The file's bytes.
   integer(I4P)                           :: stat     !< Status.
   character(16)                          :: cells(2) !< A table row.
   character(16)                          :: quad(4)  !< A row of an aligned table.
   integer                                :: u        !< Unit.
   integer                                :: d        !< Counter.

   call w%open(FILE, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_OK, 'document '//str(k)//': open')
   select case(k)
   case(1) ! headings: escapes, a closing sequence, an empty one, white space at the ends
      call w%heading(1, 'Run #1 *ok*')
      call w%heading(2, 'a #')
      call w%heading(3, '#')
      call w%heading(6, '')
      call w%heading(2, '  lead and trail  ')
      expected = '# Run #1 '//BS//'*ok'//BS//'*'//LF//'## a '//BS//'#'//LF//'### '//BS//'#'//LF//'######'//LF// &
                 '## &#32;&#32;lead and trail&#32;&#32;'//LF
   case(2) ! paragraphs: what would open a block, a hard break, a setext underline, inline syntax
      call w%paragraph('# not heading'//LF//'- not a list'//LF//'line'//BS//LF//'=== '//LF//'end  ')
      call w%paragraph('> q, <div>, [a] [b](c), &amp;, `x`, *y*, _z_')
      expected = BS//'# not heading'//LF//BS//'- not a list'//LF//'line'//BS//BS//LF//BS//'===&#32;'//LF// &
                 'end&#32;&#32;'//LF//LF//BS//'> q, '//BS//'<div>, '//BS//'['//'a'//BS//'] '//BS//'[b'//BS//']'// &
                 '(c), '//BS//'&amp;, '//BS//'`x'//BS//'`, '//BS//'*y'//BS//'*, '//BS//'_z'//BS//'_'//LF
   case(3) ! a tight bullet list
      call w%begin_list
      call w%item('one')
      call w%item('two')
      call w%item('*three*')
      call w%end_list
      expected = '- one'//LF//'- two'//LF//'- '//BS//'*three'//BS//'*'//LF
   case(4) ! a loose list
      call w%begin_list(tight=.false.)
      call w%item('a')
      call w%item('b')
      call w%end_list
      expected = '- a'//LF//LF//'- b'//LF
   case(5) ! ordered lists: a start, two in a row
      call w%begin_list(ordered=.true., start=7_I4P)
      call w%item('x')
      call w%item('y')
      call w%end_list
      call w%begin_list(ordered=.true., start=0_I4P)
      call w%item('z')
      call w%end_list
      expected = '7. x'//LF//'8. y'//LF//LF//'0) z'//LF
   case(6) ! lists three deep
      call w%begin_list
      call w%begin_item
      call w%paragraph('a')
      call w%begin_list
      call w%begin_item
      call w%paragraph('b')
      call w%begin_list
      call w%item('c')
      call w%end_list
      call w%end_item
      call w%end_list
      call w%end_item
      call w%end_list
      expected = '- a'//LF//'  - b'//LF//'    - c'//LF
   case(7) ! bullet lists in a row: the markers alternate
      do d=1, 4
         call w%begin_list
         call w%item(achar(96 + d))
         call w%end_list
      enddo
      expected = '- a'//LF//LF//'* b'//LF//LF//'+ c'//LF//LF//'- d'//LF
   case(8) ! a block quote
      call w%begin_quote
      call w%paragraph('p')
      call w%heading(2, 'h')
      call w%end_quote
      expected = '> p'//LF//'>'//LF//'> ## h'//LF
   case(9) ! nested block quotes
      call w%begin_quote
      call w%begin_quote
      call w%paragraph('deep')
      call w%end_quote
      call w%paragraph('outer')
      call w%end_quote
      expected = '> > deep'//LF//'>'//LF//'> outer'//LF
   case(10) ! a tight item: a block quote ending with a paragraph, then a paragraph (closed by an empty `>` line)
      call w%begin_list
      call w%begin_item
      call w%begin_quote
      call w%paragraph('q')
      call w%end_quote
      call w%paragraph('after')
      call w%end_item
      call w%item('next')
      call w%end_list
      expected = '- > q'//LF//'  >'//LF//'  after'//LF//'- next'//LF
   case(11) ! a tight item: an ordered list from 3 cannot interrupt a paragraph (a blank line: the list is loose)
      call w%begin_list
      call w%begin_item
      call w%paragraph('a')
      call w%begin_list(ordered=.true., start=3_I4P)
      call w%item('b')
      call w%end_list
      call w%end_item
      call w%end_list
      expected = '- a'//LF//LF//'  3. b'//LF
   case(12) ! an empty item, an empty quote, an empty list (nothing)
      call w%begin_list
      call w%begin_item
      call w%end_item
      call w%item('x')
      call w%end_list
      call w%begin_quote
      call w%end_quote
      call w%begin_list
      call w%end_list
      call w%paragraph('p')
      expected = '-'//LF//'- x'//LF//LF//'>'//LF//LF//'p'//LF
   case(13) ! thematic breaks, behind a `-` and a `*` bullet
      call w%begin_list
      call w%begin_item
      call w%thematic_break
      call w%end_item
      call w%end_list
      call w%begin_list
      call w%begin_item
      call w%thematic_break
      call w%end_item
      call w%end_list
      call w%thematic_break
      expected = '- ***'//LF//LF//'* ___'//LF//LF//'***'//LF
   case(14) ! code blocks: a fence inside, a backtick in the info string, no final line feed, empty
      call w%code_block('x = 1'//LF//'```'//LF, 'fortran')
      call w%code_block('y'//LF, 'a`b')
      call w%code_block('no newline')
      call w%code_block('')
      expected = '````fortran'//LF//'x = 1'//LF//'```'//LF//'````'//LF//LF//'~~~ a`b'//LF//'y'//LF//'~~~'//LF//LF// &
                 '```'//LF//'no newline'//LF//'```'//LF//LF//'```'//LF//'```'//LF
   case(15) ! code in a tight item, and in a block quote in it
      call w%begin_list
      call w%begin_item
      call w%paragraph('run:')
      call w%code_block('make'//LF, 'sh')
      call w%begin_quote
      call w%code_block('q'//LF)
      call w%end_quote
      call w%end_item
      call w%item('next')
      call w%end_list
      expected = '- run:'//LF//'  ```sh'//LF//'  make'//LF//'  ```'//LF//'  > ```'//LF//'  > q'//LF//'  > ```'//LF// &
                 '- next'//LF
   case(16) ! a table (a paragraph to CommonMark), then a paragraph
      call w%begin_table([character(8) :: 'step', 'residual'])
      call w%table_row([character(8) :: '1', '1.0e-03'])
      call w%table_row([character(8) :: '2', '5.0e-04'])
      call w%end_table
      call w%paragraph('after')
      expected = '| step | residual |'//LF//'| --- | --- |'//LF//'| 1 | 1.0e-03 |'//LF//'| 2 | 5.0e-04 |'//LF//LF// &
                 'after'//LF
   case(17) ! a table with widths, cells escaped
      call w%begin_table([character(8) :: 'a|b', '*c*'], widths=[5_I4P, 6_I4P])
      call w%table_row([character(8) :: 'x', '|'])
      call w%end_table
      expected = '| a'//BS//'|b  | '//BS//'*c'//BS//'*  |'//LF//'| ----- | ------ |'//LF//'| x     | '//BS//'|     |'//LF
   case(18) ! raw cells
      call w%begin_table([character(8) :: 'name', 'code'])
      ! the cells in a variable: gfortran 16.2 passes a constructor of function results with the first one's length
      ! (notes/gfortran-ctor-typespec-deferred-actual.f90)
      cells(1) = w%md_text('a*b')
      cells(2) = w%md_code('x y')
      call w%table_row(cells, raw=.true.)
      call w%end_table
      expected = '| name | code |'//LF//'| --- | --- |'//LF//'| a'//BS//'*b | `x y` |'//LF
   case(19) ! code spans
      call w%paragraph(w%md_code('a`b')//' '//w%md_code('`x`')//' '//w%md_code(' y ')//' '//w%md_code('z'//LF//'w'), &
                       raw=.true.)
      expected = '``a`b`` `` `x` `` `  y  ` `z w`'//LF
   case(20) ! links
      call w%paragraph('see '//w%md_link('the [docs]', 'https://e.x/a b', 'T "q"')//' and '//w%md_link('x', '/p(1)')// &
                       ' and '//w%md_link('e', ''), raw=.true.)
      expected = 'see [the '//BS//'[docs'//BS//']](<https://e.x/a b> "T '//BS//'"q'//BS//'"") and [x](/p'//BS//'(1'// &
                 BS//')) and [e](<>)'//LF
   case(21) ! emphasis and strong, nested
      call w%paragraph(w%md_emph('e')//' '//w%md_strong('s')//' '//w%md_emph(w%md_strong('both'), raw=.true.)//' '// &
                       w%md_strong(w%md_emph('x'), raw=.true.), raw=.true.)
      expected = '*e* **s** _**both**_ __*x*__'//LF
   case(22) ! texts composed with links; the white space at a raw line's ends
      call w%paragraph(w%md_text('a [b] ')//w%md_link('c', '/d')//w%md_text(' wow!')//w%md_link('e', '/f'), raw=.true.)
      call w%paragraph(w%md_text('# x '), raw=.true.)
      expected = 'a '//BS//'[b'//BS//'] [c](/d) wow'//BS//'![e](/f)'//LF//LF//BS//'# x&#32;'//LF
   case(23) ! a definition written raw: a text's brackets stay text
      call w%raw('[x]: /url')
      call w%paragraph('[x] stays text')
      call w%paragraph(w%md_link('x', '/url'), raw=.true.)
      expected = '[x]: /url'//LF//LF//BS//'[x'//BS//'] stays text'//LF//LF//'[x](/url)'//LF
   case(24) ! a tight item: a heading, a paragraph, a code block
      call w%begin_list
      call w%begin_item
      call w%heading(3, 'h')
      call w%paragraph('p')
      call w%code_block('c'//LF)
      call w%end_item
      call w%end_list
      expected = '- ### h'//LF//'  p'//LF//'  ```'//LF//'  c'//LF//'  ```'//LF
   case(25) ! a paragraph's CRLF and empty lines; texts with no line
      call w%paragraph('a'//CR//LF//LF//'b'//LF)
      call w%paragraph('')
      call w%paragraph(LF//LF)
      expected = 'a'//LF//'b'//LF
   case(26) ! CRLF line endings
      call w%finish
      call w%open(FILE, crlf=.true.)
      call w%heading(1, 'crlf')
      call w%begin_quote
      call w%begin_list
      call w%item('a'//LF//'b')
      call w%end_list
      call w%end_quote
      expected = '# crlf'//LF//LF//'> - a'//LF//'>   b'//LF
   case(27) ! a formatted unit the caller opened
      call w%finish
      open(newunit=u, file=FILE, form='formatted', action='write', status='replace')
      call w%open(u, stat=stat)
      call check(stat == BARUCH_OK, 'document 27: open a formatted unit')
      call w%begin_quote
      call w%begin_list
      call w%item('a'//LF//'b')
      call w%end_list
      call w%end_quote
      call w%finish
      write(u, '(A)') 'the unit stays open'
      close(u)
      expected = '> - a'//LF//'>   b'//LF//'the unit stays open'//LF
      return
   case(28) ! an unformatted stream unit the caller opened
      call w%finish
      open(newunit=u, file=FILE, access='stream', form='unformatted', action='write', status='replace')
      call w%open(u)
      call w%heading(2, 'stream')
      call w%begin_list
      call w%item('s')
      call w%end_list
      call w%finish
      close(u)
      expected = '## stream'//LF//LF//'- s'//LF
      return
   case(29) ! 1000 nested block quotes (the frames grow)
      do d=1, 1000
         call w%begin_quote
      enddo
      call w%paragraph('deep')
      do d=1, 1000
         call w%end_quote
      enddo
      expected = repeat('>', 1000)//' deep'//LF
   case(30) ! a run report
      call w%heading(1, 'Run report')
      call w%paragraph('Solver '//w%md_code('bdf2')//', '//w%md_strong('dt')//' = 1.0e-03.', raw=.true.)
      call w%heading(2, 'Parameters')
      call w%begin_list
      call w%item(w%md_code('cfl = 0.8'), raw=.true.)
      call w%item(w%md_code('steps = 3'), raw=.true.)
      call w%end_list
      call w%heading(2, 'Residuals')
      call w%begin_table([character(8) :: 'step', 'residual'], widths=[4_I4P, 9_I4P])
      do d=1, 3
         cells(1) = str(d)
         cells(2) = real_str(10.0_R8P**(-d))
         call w%table_row(cells)
      enddo
      call w%end_table
      call w%begin_quote
      call w%paragraph('Converged: residual < 1.0e-03.')
      call w%end_quote
      expected = '# Run report'//LF//LF//'Solver `bdf2`, **dt** = 1.0e-03.'//LF//LF//'## Parameters'//LF//LF// &
                 '- `cfl = 0.8`'//LF//'- `steps = 3`'//LF//LF//'## Residuals'//LF//LF//'| step | residual  |'//LF// &
                 '| ---- | --------- |'//LF//'| 1    | 1.000E-01 |'//LF//'| 2    | 1.000E-02 |'//LF// &
                 '| 3    | 1.000E-03 |'//LF//LF//'> Converged: residual < 1.0e-03.'//LF
   case(31) ! the four alignments, unpadded: the tree writer's delimiter row
      call w%begin_table([character(6) :: 'none', 'left', 'center', 'right'], align=ALIGNS(:, 1))
      call w%table_row([character(1) :: 'a', 'b', 'c', 'd'])
      call w%end_table
      expected = '| none | left | center | right |'//LF//'| --- | :-- | :-: | --: |'//LF//'| a | b | c | d |'//LF
   case(32) ! the four alignments, widths 5: the cells padded on their aligned side, the odd space on the right
      call w%begin_table([character(1) :: 'n', 'l', 'c', 'r'], widths=[5_I4P, 5_I4P, 5_I4P, 5_I4P], &
                         align=ALIGNS(:, 2))
      call w%table_row([character(1) :: 'x', 'x', 'x', 'x'])
      call w%table_row([character(2) :: 'ab', 'ab', 'ab', 'ab'])
      call w%end_table
      expected = '| n     | l     |   c   |     r |'//LF//'| ----- | :---- | :---: | ----: |'//LF// &
                 '| x     | x     |   x   |     x |'//LF//'| ab    | ab    |  ab   |    ab |'//LF
   case(33) ! raw cells aligned, padded and not
      quad(1) = w%md_strong('n')
      quad(2) = w%md_code('c')
      quad(3) = w%md_emph('e')
      quad(4) = 'p|q'
      call w%begin_table(quad, widths=[7_I4P, 7_I4P, 0_I4P, 0_I4P], raw=.true., align=ALIGNS(:, 3))
      quad(1) = w%md_text('a*b')
      quad(2) = w%md_code('x y')
      quad(3) = w%md_link('l', 'u')
      quad(4) = ''
      call w%table_row(quad, raw=.true.)
      call w%end_table
      expected = '|   **n** |   `c`   | *e* | p'//BS//'|q |'//LF//'| ------: | :-----: | :-- | --- |'//LF// &
                 '|    a'//BS//'*b |  `x y`  | [l](u) |  |'//LF
   endselect
   call w%finish(stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_OK, 'document '//str(k)//': finish')
   if (k == 26) then
      bytes = file_bytes(FILE)
      call check(count_char(bytes, CR) == count_char(bytes, LF) .and. count_char(bytes, LF) > 0, &
                 'document 26: every line ends with CRLF')
   endif
   endsubroutine script

   subroutine test_errors()
   !< Misuses set `stat` (and `errmsg`) and write nothing; what was written reads back.
   type(markdown_writer)     :: w      !< Writer.
   type(markdown_writer)     :: other  !< A second writer, open at the same time.
   character(:), allocatable :: errmsg !< Message.
   integer(I4P)              :: stat   !< Status.
   integer                   :: u      !< Unit.

   ! not open
   call w%heading(1, 'x', stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT .and. index(errmsg, 'not open') > 0, 'errors: a writer not open: '//errmsg)
   call w%finish(stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: finish a writer not open')
   call check(.not. w%is_open(), 'errors: is_open before open')
   ! files and units that cannot take the text
   call w%open('no/such/dir/x.md', stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_IO .and. .not. w%is_open(), 'errors: a file that cannot be opened: '//errmsg)
   open(newunit=u, file=FILE, status='replace')
   close(u)
   call w%open(u, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_IO, 'errors: a unit not open: '//errmsg)
   open(newunit=u, file=FILE, action='read', status='old')
   call w%open(u, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_IO, 'errors: a unit open for reading: '//errmsg)
   close(u)
   open(newunit=u, file=FILE, form='unformatted', access='sequential', status='replace')
   call w%open(u, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_IO, 'errors: an unformatted sequential unit: '//errmsg)
   close(u, status='delete')
   ! misuses while open: nothing written
   call w%open(FILE, stat=stat)
   call check(stat == BARUCH_OK .and. w%is_open(), 'errors: open')
   call w%open(FILE, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: open twice: '//errmsg)
   call other%open(FILE//'.other', stat=stat)
   call check(stat == BARUCH_OK, 'errors: a second writer open at the same time')
   call other%paragraph('other')
   call other%finish
   call remove(FILE//'.other')
   call w%heading(0_I4P, 'x', stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: heading level 0')
   call w%heading(7_I4P, 'x', stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: heading level 7')
   call w%begin_list(ordered=.true., start=-1_I4P, stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: list start -1')
   call w%begin_item(stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: an item outside a list: '//errmsg)
   call w%begin_quote
   call w%end_list(stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT .and. index(errmsg, 'block quote') > 0, 'errors: end_list in a quote: '// &
              errmsg)
   call w%end_item(stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: end_item in a quote')
   call w%begin_list
   call w%paragraph('x', stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: a paragraph in a list, not in an item: '//errmsg)
   call w%begin_item
   call w%end_list(stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: end_list with an item open')
   call w%paragraph('in the item')
   call w%end_item
   call w%end_list(stat=stat)
   call check(stat == BARUCH_OK, 'errors: end_list')
   call w%table_row([character(1) :: 'a'], stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: a row with no table')
   call w%end_table(stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: end_table with no table')
   call w%begin_table([character(1) :: 'a', 'b'], widths=[1_I4P], stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: two columns, one width')
   call misaligned([GFM_ALIGN_RIGHT], 'two columns, one alignment')
   call misaligned([GFM_ALIGN_NONE, 4_I4P], 'an alignment out of 0..3')
   call w%begin_table([character(1) :: 'a', 'b'])
   call w%table_row([character(1) :: 'x'], stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: a row of 1 cell in a table of 2: '//errmsg)
   call w%table_row([character(1) :: 'x', 'y', 'z'], stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: a row of 3 cells in a table of 2')
   call w%paragraph('x', stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: a paragraph with a table open')
   call w%end_quote(stat=stat)
   call check(stat == BARUCH_ERR_ARGUMENT, 'errors: end_quote with a table open')
   call w%table_row([character(1) :: 'x', 'y'])
   call w%end_table
   call w%begin_list
   call w%begin_item
   call check(w%containers() == 3_I4P, 'errors: three containers open')
   call w%finish(stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_ERR_ARGUMENT .and. index(errmsg, 'an item, a list, a block quote') > 0, &
              'errors: containers left open at finish: '//errmsg)
   call check(.not. w%is_open(), 'errors: finished all the same')
   call check(reads_back(FILE, '> - in the item'//LF//'>'//LF//'> | a | b |'//LF//'> | --- | --- |'//LF// &
                         '> | x | y |'//LF, 'errors'), 'errors: what was written reads back')
   ! a writer finished can open again
   call w%open(FILE, stat=stat)
   call w%paragraph('again')
   call w%finish(stat=stat)
   call check(stat == BARUCH_OK .and. reads_back(FILE, 'again'//LF, 'errors: again'), 'errors: open again')
   call remove(FILE)
   endsubroutine test_errors

   subroutine misaligned(align, what)
   !< A table begun with a misused `align=` gives `BARUCH_ERR_ARGUMENT` and writes nothing: the file holds the paragraph
   !< written before it, and only it.
   integer(I4P), intent(in)  :: align(:) !< The alignments, of two columns.
   character(*), intent(in)  :: what     !< What is checked.
   type(markdown_writer)     :: w        !< Writer.
   character(:), allocatable :: errmsg   !< Message.
   integer(I4P)              :: stat     !< Status.
   integer(I4P)              :: status   !< The misused call's status.

   call w%open(FILE//'.align', stat=stat)
   call w%paragraph('before')
   call w%begin_table([character(1) :: 'a', 'b'], align=align, stat=status, errmsg=errmsg)
   call w%finish(stat=stat)
   call check(status == BARUCH_ERR_ARGUMENT .and. stat == BARUCH_OK .and. &
              same_bytes(file_bytes(FILE//'.align'), 'before'//LF), 'errors: '//what//': '//errmsg)
   call remove(FILE//'.align')
   endsubroutine misaligned

   function aligned_columns(path, align, what) result(n)
   !< Return the columns of a file's table whose every cell, the file parsed with the GFM table extension, holds the
   !< column's alignment; print what differs.
   character(*), intent(in) :: path            !< File.
   integer(I4P), intent(in) :: align(:)        !< The columns' alignments.
   character(*), intent(in) :: what            !< What is checked.
   integer                  :: n               !< Result.
   type(markdown_document)  :: doc             !< Document.
   type(markdown_options)   :: options         !< Options.
   logical                  :: ok(size(align)) !< A column's cells hold its alignment.
   integer(I4P)             :: table, row      !< The table, a row.
   integer(I4P)             :: cell            !< A cell.
   integer                  :: k               !< Column.
   integer(I4P)             :: stat            !< Status.

   n = 0
   call options%register(gfm_table_extension())
   call doc%load_file(path, stat=stat)
   call options%parse(doc)
   table = doc%first_child(doc%root())
   if (stat /= BARUCH_OK .or. doc%node_kind(table) /= NODE_GFM_TABLE) then
      call check(.false., what//': not a GFM table')
      return
   endif
   ok = doc%int_slot(table, SLOT_GFM_TABLE_COLUMNS) == size(align)
   row = doc%first_child(table)
   do while (row /= 0_I4P)
      cell = doc%first_child(row)
      k = 0
      do while (cell /= 0_I4P)
         k = k + 1
         if (k <= size(align)) ok(k) = ok(k) .and. doc%int_slot(cell, SLOT_GFM_CELL_ALIGN) == align(k)
         cell = doc%next_sibling(cell)
      enddo
      if (k /= size(align)) ok = .false.
      row = doc%next_sibling(row)
   enddo
   n = count(ok)
   call check(n == size(align), what//': '//str(n)//' of '//str(size(align))//' columns read back with their alignment')
   endfunction aligned_columns

   function tree_rewrite(path) result(md)
   !< Return a file parsed with the GFM table extension and written by the tree writer.
   character(*), intent(in)  :: path    !< File.
   character(:), allocatable :: md      !< Markdown.
   type(markdown_document)   :: doc     !< Document.
   type(markdown_options)    :: options !< Options.

   call options%register(gfm_table_extension())
   call doc%load_file(path)
   call options%parse(doc)
   call options%write_markdown(doc, md)
   endfunction tree_rewrite

   pure function same_bytes(a, b) result(same)
   !< Return true if two strings are the same bytes (the intrinsic comparison pads the shorter one with blanks).
   character(*), intent(in) :: a, b !< Strings.
   logical                  :: same !< Result.

   same = len(a) == len(b)
   if (same) same = a == b
   endfunction same_bytes

   subroutine test_helpers()
   !< The helpers' Markdown exactly; `escape_markdown`'s `line_end`; the tree writer's `crlf`.
   type(markdown_writer)     :: w        !< Writer (its helpers need no open writer).
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options.
   character(:), allocatable :: lf_md    !< Written with LF.
   character(:), allocatable :: crlf_md  !< Written with CRLF.

   call check(w%md_code('') == '' .and. w%md_emph('') == '' .and. w%md_strong('') == '', 'helpers: empty texts')
   call check(w%md_text('  a*b  ') == '  a'//BS//'*b  ', 'helpers: md_text keeps its ends: '//w%md_text('  a*b  '))
   call check(w%md_text('   ') == '   ', 'helpers: md_text of white space')
   call check(w%md_code('``') == '` `` `', 'helpers: md_code of backticks: '//w%md_code('``'))
   call check(w%md_link('a', 'b') == '[a](b)', 'helpers: md_link: '//w%md_link('a', 'b'))
   call check(escape_markdown('a  ', line_end=.true.) == 'a&#32;&#32;', 'escape_markdown: trailing spaces')
   call check(escape_markdown('a'//BS, line_end=.true.) == 'a'//BS//BS, 'escape_markdown: a final backslash')
   call check(escape_markdown('a  ') == 'a  ', 'escape_markdown: no line end, as before')
   call doc%load('# t'//LF//LF//'- a'//LF//'- b'//LF)
   call options%parse(doc)
   call options%write_markdown(doc, lf_md)
   call options%write_markdown(doc, crlf_md, crlf=.true.)
   call check(len(crlf_md) == len(lf_md) + count_char(lf_md, LF) .and. count_char(crlf_md, CR) == count_char(lf_md, LF), &
              'write_markdown: crlf')
   call options%write_markdown_file(doc, FILE, crlf=.true.)
   call check(file_bytes(FILE) == crlf_md, 'write_markdown_file: crlf')
   call remove(FILE)
   endsubroutine test_helpers

   subroutine test_crash()
   !< For k = 1 to CRASH_BLOCKS: a child killed right after its k-th block leaves exactly k blocks, the script's first.
   character(1024)           :: exe      !< This program.
   character(:), allocatable :: path     !< The child's file.
   character(:), allocatable :: expected !< The first k blocks of the script.
   type(markdown_document)   :: doc      !< The file read back.
   type(markdown_options)    :: options  !< Options.
   integer                   :: k        !< Blocks before the kill.
   integer                   :: exitstat !< The child's exit status.
   integer                   :: cmdstat  !< The command's status.
   integer                   :: good     !< Children leaving exactly k blocks.

   call get_command_argument(0, exe)
   good = 0
   do k=1, CRASH_BLOCKS
      path = 'baruch_test_stream_crash_'//str(k)//'.md'
      call remove(path)
      exitstat = 0
      cmdstat = 0
      ! the shell's stderr to /dev/null: its report of the child's death ("Killed") is no failure
      call execute_command_line('exec 2> /dev/null; "'//trim(exe)//'" child '//str(k)//' '//path, exitstat=exitstat, &
                                cmdstat=cmdstat)
      expected = crash_expected(k)
      call doc%load_file(path)
      call options%parse(doc)
      if (doc%children_number(doc%root()) == k .and. reads_back(path, expected, 'crash '//str(k))) then
         good = good + 1
      else
         call check(.false., 'crash: killed after block '//str(k)//', '//str(doc%children_number(doc%root()))// &
                    ' blocks read back (exit status '//str(exitstat)//', command status '//str(cmdstat)//'): '// &
                    file_bytes(path))
      endif
      call remove(path)
   enddo
   print '(A,I0,A,I0,A)', 'crash: ', good, '/', CRASH_BLOCKS, ' children killed after block k left exactly k blocks'
   endsubroutine test_crash

   subroutine child()
   !< `child k FILE`: write the crash script's blocks into FILE, get killed (SIGKILL) right after the k-th; a block
   !< written after the kill (it failed) makes the parent's count wrong.
   type(markdown_writer) :: w     !< Writer.
   character(256)        :: path  !< The file.
   integer               :: k     !< Blocks before the kill.
   integer               :: b     !< Block.

   call get_command_argument(2, arg)
   read(arg, *) k
   call get_command_argument(3, path)
   call w%open(trim(path))
   do b=1, CRASH_BLOCKS
      call crash_block(w, b)
      if (b == k) call execute_command_line('kill -9 $PPID')
   enddo
   call w%paragraph('the kill failed: this block is one too many')
   call w%finish
   endsubroutine child

   subroutine crash_block(w, b)
   !< Write the b-th block of the crash script: the last, a table, is left open.
   type(markdown_writer), intent(inout) :: w !< Writer.
   integer,               intent(in)    :: b !< Block.

   select case(b)
   case(1)
      call w%heading(1, 'Crash report')
   case(2)
      call w%paragraph('Written block by block.')
   case(3)
      call w%begin_list
      call w%item('one')
      call w%begin_item
      call w%paragraph('two')
      call w%begin_list
      call w%item('nested')
      call w%end_list
      call w%end_item
      call w%end_list
   case(4)
      call w%code_block('x = 1'//LF, 'fortran')
   case(5)
      call w%begin_quote
      call w%paragraph('quoted')
      call w%end_quote
   case(6)
      call w%begin_table([character(8) :: 'step', 'residual'])
      call w%table_row([character(8) :: '1', '1.0e-03'])
      call w%table_row([character(8) :: '2', '5.0e-04'])
   endselect
   endsubroutine crash_block

   function crash_expected(k) result(md)
   !< Return the Markdown of the crash script's first k blocks.
   integer, intent(in)       :: k  !< Blocks.
   character(:), allocatable :: md !< Markdown.
   character(96)             :: blocks(CRASH_BLOCKS) !< Each block.
   integer                   :: b  !< Block.

   blocks(1) = '# Crash report'
   blocks(2) = 'Written block by block.'
   blocks(3) = '- one'//LF//'- two'//LF//'  - nested'
   blocks(4) = '```fortran'//LF//'x = 1'//LF//'```'
   blocks(5) = '> quoted'
   blocks(6) = '| step | residual |'//LF//'| --- | --- |'//LF//'| 1 | 1.0e-03 |'//LF//'| 2 | 5.0e-04 |'
   md = ''
   do b=1, k
      md = md//trim(blocks(b))//LF//LF
   enddo
   endfunction crash_expected

   subroutine rows()
   !< `rows N FILE`: write a table of N rows into FILE, printing the resident set size every N/10 rows.
   type(markdown_writer) :: w     !< Writer.
   character(256)        :: path  !< The file.
   character(10)         :: cells(2) !< A row.
   integer               :: n     !< Rows.
   integer               :: r     !< Row.

   call get_command_argument(2, arg)
   read(arg, *) n
   call get_command_argument(3, path)
   call w%open(trim(path))
   call w%heading(1, 'Rows')
   call w%begin_table([character(8) :: 'row', 'value'], widths=[8_I4P, 10_I4P])
   do r=1, n
      cells(1) = str(r)
      cells(2) = real_str(1.0_R8P / r)
      call w%table_row(cells)
      if (mod(r, max(1, n / 10)) == 0) print '(A,I0,A,I0)', 'rows ', r, ' rss_kb ', rss_kb()
   enddo
   call w%end_table
   call w%finish
   endsubroutine rows

   function rss_kb() result(kb)
   !< Return the resident set size in kB (`VmRSS` of /proc/self/status), -1 if unknown.
   integer        :: kb   !< Resident set size.
   character(256) :: line !< A line.
   integer        :: u    !< Unit.
   integer        :: ios  !< I/O status.

   kb = -1
   open(newunit=u, file='/proc/self/status', action='read', status='old', iostat=ios)
   if (ios /= 0) return
   do
      read(u, '(A)', iostat=ios) line
      if (ios /= 0) exit
      if (line(1:6) == 'VmRSS:') then
         read(line(7:), *, iostat=ios) kb
         exit
      endif
   enddo
   close(u)
   endfunction rss_kb

   ! helpers
   function reads_back(path, expected, what) result(ok)
   !< Return true if a file reads back to the same tree as the expected Markdown; else print both.
   character(*), intent(in)  :: path       !< File.
   character(*), intent(in)  :: expected   !< Expected Markdown.
   character(*), intent(in)  :: what       !< What is checked.
   logical                   :: ok         !< Result.
   type(markdown_document)   :: doc, exp_  !< The file, the expected document.
   type(markdown_options)    :: options    !< Options.
   character(:), allocatable :: difference !< Where they differ.
   integer(I4P)              :: stat       !< Status.

   call doc%load_file(path, stat=stat)
   call options%parse(doc)
   call exp_%load(expected)
   call options%parse(exp_)
   ok = stat == BARUCH_OK
   if (ok) ok = doc%equal(exp_, difference=difference)
   if (.not. ok) then
      if (.not. allocated(difference)) difference = 'cannot read '//path
      call check(.false., what//': '//difference//LF//'--- written:'//LF//file_bytes(path)//'--- expected:'//LF// &
                 expected)
   endif
   endfunction reads_back

   function file_bytes(path) result(bytes)
   !< Return a file's bytes, empty if it cannot be read.
   character(*), intent(in)  :: path  !< File.
   character(:), allocatable :: bytes !< Bytes.
   integer                   :: u     !< Unit.
   integer                   :: n     !< Size.
   integer                   :: ios   !< I/O status.

   bytes = ''
   open(newunit=u, file=path, access='stream', form='unformatted', action='read', status='old', iostat=ios)
   if (ios /= 0) return
   inquire(unit=u, size=n)
   if (n > 0) then
      deallocate(bytes)
      allocate(character(n) :: bytes)
      read(u, iostat=ios) bytes
   endif
   close(u)
   endfunction file_bytes

   subroutine remove(path)
   !< Remove a file if it exists.
   character(*), intent(in) :: path   !< File.
   logical                  :: exists !< It exists.
   integer                  :: u      !< Unit.

   inquire(file=path, exist=exists)
   if (.not. exists) return
   open(newunit=u, file=path, status='old')
   close(u, status='delete')
   endsubroutine remove

   pure function count_char(text, c) result(n)
   !< Return the occurrences of a character in a text.
   character(*), intent(in) :: text !< Text.
   character,    intent(in) :: c    !< Character.
   integer                  :: n    !< Occurrences.
   integer                  :: k    !< Position.

   n = 0
   do k=1, len(text)
      if (text(k:k) == c) n = n + 1
   enddo
   endfunction count_char

   subroutine check(condition, message)
   !< Count and report a failed check.
   logical,      intent(in) :: condition !< Must hold.
   character(*), intent(in) :: message   !< What is checked.

   if (.not. condition) then
      failures = failures + 1
      print '(A)', 'FAIL: '//message
   endif
   endsubroutine check

   pure function str(i) result(s)
   !< Return an integer as text.
   integer, intent(in)       :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(16)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction str

   pure function real_str(x) result(s)
   !< Return a real as text, `ES10.3`.
   real(R8P), intent(in)     :: x   !< Real.
   character(:), allocatable :: s   !< Text.
   character(16)             :: buf !< Buffer.

   write(buf, '(ES10.3)') x
   s = trim(adjustl(buf))
   endfunction real_str
endprogram baruch_test_stream
