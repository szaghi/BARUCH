!< BARUCH test: the library inside an OpenMP program, 8 threads each reading and writing their own documents.
program baruch_test_threads
!< BARUCH test: the library inside an OpenMP program, 8 threads each reading and writing their own documents.
!<
!< The gate of plan step 4.2 (settled design 8: no mutable module state, reentrant procedures, units from `newunit=`).
!< Each of the 652 CommonMark examples (`src/tests/spec/commonmark-0.31.2`, read from the project's root) is parsed
!< twice, with two options objects shared by every thread (CommonMark alone, and with three test extensions: a block
!< container, an inline trigger whose `post_process` edits the tree, a delimiter character), rendered as HTML, written
!< back as Markdown, and reported by a streaming writer into a file of its own, read back as bytes. The work runs once
!< serially, then in an OpenMP parallel loop of 8 threads (`schedule(static, 1)`: each thread takes every 8th
!< example), and every output of the parallel run must be byte-identical to the serial one.
!<
!< Built without OpenMP (every mode but `tests-gnu-omp`) the loop runs serially and the test still checks the outputs.
!< The data-race check is `-fsanitize=thread`, run by hand (plan step 4.2's log).
use baruch
use baruch_test_extensions, only : note_extension, xvar_extension, mark_extension
use penf,                   only : I4P
!$ use omp_lib,             only : omp_get_thread_num, omp_get_num_threads
implicit none
character(*), parameter :: DIR = 'src/tests/spec/commonmark-0.31.2/' !< Fixtures, from the project's root.
integer,      parameter :: EXAMPLES = 652     !< Examples.
integer,      parameter :: THREADS = 8        !< OpenMP threads.

type :: outputs
   !< What one example gives.
   character(:), allocatable :: html     !< HTML, CommonMark alone.
   character(:), allocatable :: markdown !< Written back, CommonMark alone.
   character(:), allocatable :: ext_html !< HTML, with the extensions.
   character(:), allocatable :: ext_md   !< Written back, with the extensions.
   character(:), allocatable :: report   !< The streaming writer's report, read back.
   integer(I4P)              :: stat = 0_I4P !< The first nonzero status met, 0 if none.
endtype outputs

type :: text
   !< A source.
   character(:), allocatable :: chars !< Bytes.
endtype text

type(markdown_options)    :: core              !< CommonMark alone.
type(markdown_options)    :: ext               !< With the test extensions.
type(text),   allocatable :: sources(:)        !< The examples' sources.
type(outputs), allocatable :: serial(:)        !< The serial run.
type(outputs), allocatable :: parallel(:)      !< The parallel run.
integer,      allocatable :: owner(:)          !< The thread that did each example.
character(4)              :: stem              !< Example number on four digits.
integer                   :: team              !< Threads of the parallel region.
integer                   :: k                 !< Counter.
integer                   :: failures          !< Failed checks.
logical                   :: openmp            !< Built with OpenMP.

failures = 0
openmp = .false.
!$ openmp = .true.
call core%register(note_extension(), enabled=.false.)
call ext%register(note_extension())
call ext%register(xvar_extension())
call ext%register(mark_extension())
allocate(sources(EXAMPLES), serial(EXAMPLES), parallel(EXAMPLES), owner(EXAMPLES))
do k=1, EXAMPLES
   write(stem, '(I4.4)') k
   sources(k)%chars = file_bytes(DIR//'examples/'//stem//'.md')
   call check(len(sources(k)%chars) > 0, 'example '//stem//' read')
enddo
do k=1, EXAMPLES
   call work(k, sources(k)%chars, core, ext, serial(k))
enddo
owner = 0
team = 1
!$omp parallel do num_threads(THREADS) default(none) shared(sources, core, ext, parallel, owner, team) &
!$omp private(k) schedule(static, 1)
do k=1, EXAMPLES
   call work(k, sources(k)%chars, core, ext, parallel(k))
   !$ owner(k) = omp_get_thread_num()
   !$ if (k == 1) team = omp_get_num_threads()
enddo
!$omp end parallel do
do k=1, EXAMPLES
   write(stem, '(I4.4)') k
   call check(serial(k)%stat == 0 .and. parallel(k)%stat == 0, 'example '//stem//': a status')
   call check(same(serial(k)%html, parallel(k)%html), 'example '//stem//': HTML differs')
   call check(same(serial(k)%markdown, parallel(k)%markdown), 'example '//stem//': Markdown differs')
   call check(same(serial(k)%ext_html, parallel(k)%ext_html), 'example '//stem//': HTML (extensions) differs')
   call check(same(serial(k)%ext_md, parallel(k)%ext_md), 'example '//stem//': Markdown (extensions) differs')
   call check(same(serial(k)%report, parallel(k)%report), 'example '//stem//': report differs')
   call check(len(serial(k)%report) > 0, 'example '//stem//': empty report')
enddo
if (openmp) then
   call check(team == THREADS, 'the parallel region has '//str(team)//' threads, not '//str(THREADS))
   do k=0, THREADS - 1
      call check(count(owner == k) > 0, 'thread '//str(k)//' did no example')
   enddo
   print '(A,I0,A,I0,A)', 'threads: ', team, ' OpenMP threads, ', EXAMPLES, &
      ' examples each parsed (CommonMark, extensions), rendered, written back and stream-written: '// &
      'byte-identical to the serial run'
else
   print '(A,I0,A)', 'threads: no OpenMP in this build, ', EXAMPLES, ' examples run twice serially, identical'
endif
if (failures > 0) then
   print '(A,I0,A)', 'baruch_test_threads: ', failures, ' failure(s)'
   error stop 1
endif
print '(A)', 'baruch_test_threads: ok'

contains
   subroutine work(k, source, core, ext, out)
   !< Everything one example gives: parse, render and write back with both options, then a streaming report into a
   !< file of its own, read back and removed.
   integer,                intent(in)    :: k      !< Example.
   character(*),           intent(in)    :: source !< Its source.
   type(markdown_options), intent(in)    :: core   !< CommonMark alone.
   type(markdown_options), intent(in)    :: ext    !< With the extensions.
   type(outputs),          intent(inout) :: out    !< Outputs.
   type(markdown_document)               :: doc    !< The example, CommonMark alone.
   type(markdown_document)               :: edoc   !< The example, with the extensions.
   type(markdown_writer)                 :: report !< Its report.
   character(:), allocatable             :: path   !< The report's file.
   character(12)                         :: row(3) !< A row.
   integer(I4P)                          :: stat   !< Status.

   out%stat = 0_I4P
   call doc%load(source)
   call core%parse(doc, stat=stat)
   call keep(out, stat)
   call core%render_html(doc, out%html, stat=stat)
   call keep(out, stat)
   call core%write_markdown(doc, out%markdown, stat=stat)
   call keep(out, stat)
   call edoc%load(source)
   call ext%parse(edoc, stat=stat)
   call keep(out, stat)
   call ext%render_html(edoc, out%ext_html, stat=stat)
   call keep(out, stat)
   call ext%write_markdown(edoc, out%ext_md, canonical=.true., stat=stat)
   call keep(out, stat)
   path = 'baruch_test_threads_'//str(k)//'.md'
   call report%open(path, stat=stat)
   call keep(out, stat)
   call report%heading(2, 'Example '//str(k))
   call report%paragraph(doc%source())
   call report%begin_list
   call report%item(report%md_code('nodes = '//str(int(doc%nodes_number()))), raw=.true.)
   call report%begin_item
   call report%paragraph('blocks')
   call report%begin_quote
   call report%paragraph(str(int(doc%children_number(doc%root())))//' blocks')
   call report%end_quote
   call report%end_item
   call report%end_list
   call report%begin_table([character(12) :: 'html', 'markdown', 'extensions'], widths=[4_I4P, 8_I4P, 10_I4P])
   row(1) = str(len(out%html))
   row(2) = str(len(out%markdown))
   row(3) = str(len(out%ext_md))
   call report%table_row(row)
   call report%end_table
   call report%code_block(out%html, 'html')
   call report%finish(stat=stat)
   call keep(out, stat)
   out%report = file_bytes(path)
   call remove(path)
   endsubroutine work

   subroutine keep(out, s)
   !< Keep the first nonzero status of an example.
   type(outputs), intent(inout) :: out !< Outputs.
   integer(I4P),  intent(in)    :: s   !< Status.

   if (out%stat == 0_I4P) out%stat = s
   endsubroutine keep

   function file_bytes(path) result(bytes)
   !< Return a file's bytes, empty if it cannot be read.
   character(*), intent(in)  :: path  !< File.
   character(:), allocatable :: bytes !< Bytes.
   integer                   :: u     !< Unit.
   integer                   :: n     !< Size.
   integer                   :: ios   !< I/O status.

   open(newunit=u, file=path, access='stream', form='unformatted', action='read', status='old', iostat=ios)
   if (ios /= 0) then
      bytes = ''
      return
   endif
   inquire(unit=u, size=n)
   allocate(character(max(n, 0)) :: bytes)
   if (n > 0) read(u, iostat=ios) bytes
   close(u)
   endfunction file_bytes

   subroutine remove(path)
   !< Remove a file.
   character(*), intent(in) :: path !< File.
   integer                  :: u    !< Unit.
   integer                  :: ios  !< I/O status.

   open(newunit=u, file=path, status='old', iostat=ios)
   if (ios == 0) close(u, status='delete')
   endsubroutine remove

   pure function same(a, b) result(is)
   !< Return true if two texts are byte-identical.
   character(*), intent(in) :: a, b !< Texts.
   logical                  :: is   !< Result.

   is = len(a) == len(b)
   if (is) is = a == b
   endfunction same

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
endprogram baruch_test_threads
