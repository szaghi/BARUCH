!< BARUCH throughput driver: time the parse, the HTML rendering and the Markdown writing of one file, best of N.
program baruch_bench
!< BARUCH throughput driver: time the parse, the HTML rendering and the Markdown writing of one file, best of N.
!<
!< Run by `scripts/bench.sh` and `scripts/profile.sh` (plans szaghi/BARUCH#1, step 7.1, and #5, step 1.2; reference
!< pages docs/reference/performance.md and performance-analysis.md):
!<
!<    baruch_bench [--extension NAME]... [--repeat N] [--html OUTPUT] FILE
!<    baruch_bench [--extension NAME]... [--repeat N] --stage load|parse|render|write FILE
!<    baruch_bench [--repeat N] --stream REPORT
!<    baruch_bench [--repeat N] --stage stream [--sink file|null] --stream REPORT
!<
!< The driver reads `FILE` whole into memory (not timed), then times, with `system_clock` (wall clock), `N` times each
!< (default 5) and keeps the best:
!<
!< - parse: `markdown_document%load` of the bytes in memory, then `markdown_options%parse` (bytes to tree);
!< - render: `markdown_options%render_html` of the parsed tree into a `character` (an HTML fragment);
!< - write: `markdown_options%write_markdown` of the parsed tree into a `character` (the recorded style).
!<
!< It prints one line, `bytes B parse S render S write S html H markdown M` (seconds; `H` and `M` the bytes produced),
!< and with `--html OUTPUT` writes the rendered HTML there (stream access, replaced), for a comparison with another
!< implementation. `--extension NAME` registers a built-in extension, by the names of `baruch_spec_driver`, or `noop`:
!< the driver's own extension whose every hook answers "not mine" (`baruch_bench_noop`), what the hook dispatch costs.
!<
!< `--stage STAGE` runs one stage alone, for a sampling profiler: what the stage needs is done first, untimed (load:
!< nothing; parse: the load; render and write: the load and the parse; stream: the report's content), then the stage
!< runs `N` times. Here `parse` is `markdown_options%parse` alone, the load left out. It prints `stage STAGE bytes B
!< repeat N best S total S` (B the input's bytes, the report's for stream; seconds), then the document's counts: `lines
!< L` (load), and for parse, render and write `lines L nodes N texts T text X output O` (live nodes, text nodes, the
!< bytes of their literals, the bytes of the HTML or Markdown written, 0 for the parse).
!<
!< `--stream REPORT` times the streaming writer (`markdown_writer`): a report of about 10 MB (`baruch_bench_report`:
!< headings, paragraphs, nested lists, code blocks, a table of 100000 rows; the content made beforehand, untimed) is
!< written `N` times into the file `REPORT` (opened by the writer, replaced) and `N` times into a unit open on
!< `/dev/null` (the writer without the disk), the best of each kept. The file is then read back with the GFM table
!< extension and its headings, lists, items, code blocks and table rows counted against the content's. It prints
!< `stream bytes B file S null S headings H lists L items I codes C rows R` and fails (status 1) when a count differs.
!< With `--stage stream` the report is written `N` times into `REPORT`, or with `--sink null` into `/dev/null`.
!<
!< An error is reported on standard error with exit status 1; a misuse stops with status 2.
!<
!< With no argument the driver does nothing and exits 0: it lives in `src/tests/bench/`, so the test modes build it into
!< `exe/` with every compiler, and `scripts/run_tests.sh` counts it as a test that builds and starts.
use, intrinsic :: iso_fortran_env, only : error_unit, int64, real64
use baruch
use baruch_bench_noop,             only : noop_extension
use baruch_bench_report,           only : report_content, make_report, write_report
use penf,                          only : I4P, I8P
implicit none
character(:), allocatable :: arg      !< A command-line argument.
character(:), allocatable :: path     !< The file timed.
character(:), allocatable :: html_out !< File for the rendered HTML ('' none).
character(:), allocatable :: source   !< The file's bytes.
character(:), allocatable :: html     !< HTML rendered.
character(:), allocatable :: markdown !< Markdown written.
character(:), allocatable :: errmsg   !< Message.
character(:), allocatable :: stage    !< The stage run alone ('' none).
character(:), allocatable :: report   !< The streaming writer's report file ('' none).
character(:), allocatable :: sink     !< The sink of `--stage stream`: file or null.
integer                   :: a        !< Argument counter.
integer                   :: r        !< Repetition counter.
integer                   :: repeat   !< Repetitions.
integer                   :: u        !< Unit.
integer                   :: ios      !< I/O status.
integer(I4P)              :: stat     !< Status.
real(real64)              :: best(3)  !< Best times: parse, render, write [s].
real(real64)              :: t        !< One time [s].
type(markdown_options)    :: options  !< Options: CommonMark, and the extensions named by `--extension`.
type(markdown_document)   :: doc      !< Document.
type(report_content)      :: content  !< The report's content.
integer, parameter        :: REPORT_SECTIONS = 4600 !< Sections of the report.
integer, parameter        :: REPORT_ROWS = 100000   !< Rows of the report's table.
integer(I8P), parameter   :: REPORT_SEED = 20261128_I8P !< Seed of the report's content.

if (command_argument_count() == 0) stop
path = ''
html_out = ''
stage = ''
report = ''
sink = 'file'
repeat = 5
a = 1
do while (a <= command_argument_count())
   call get_argument(a, arg)
   select case(arg)
   case('--repeat')
      if (a == command_argument_count()) call usage('--repeat needs a number')
      call get_argument(a + 1, arg)
      read(arg, *, iostat=ios) repeat
      if (ios /= 0 .or. repeat < 1) call usage('--repeat needs a positive number')
      a = a + 2
   case('--html')
      if (a == command_argument_count()) call usage('--html needs a file')
      call get_argument(a + 1, html_out)
      a = a + 2
   case('--stage')
      if (a == command_argument_count()) call usage('--stage needs a stage')
      call get_argument(a + 1, stage)
      select case(stage)
      case('load', 'parse', 'render', 'write', 'stream')
      case default
         call usage('unknown stage "'//stage//'"')
      endselect
      a = a + 2
   case('--stream')
      if (a == command_argument_count()) call usage('--stream needs a file')
      call get_argument(a + 1, report)
      a = a + 2
   case('--sink')
      if (a == command_argument_count()) call usage('--sink needs file or null')
      call get_argument(a + 1, sink)
      if (sink /= 'file' .and. sink /= 'null') call usage('--sink needs file or null')
      a = a + 2
   case('--extension')
      if (a == command_argument_count()) call usage('--extension needs a name')
      call get_argument(a + 1, arg)
      call register(arg)
      a = a + 2
   case default
      if (arg(1:min(1, len(arg))) == '-') call usage('unknown option "'//arg//'"')
      if (len(path) > 0) call usage('one FILE only')
      path = arg
      a = a + 1
   endselect
enddo
if (len(report) > 0 .or. stage == 'stream') then
   if (len(path) > 0) call usage('--stream takes no FILE')
   if (len(report) == 0) call usage('--stage stream needs --stream REPORT')
   call make_report(content, int(REPORT_SECTIONS, I4P), int(REPORT_ROWS, I4P), REPORT_SEED)
   if (stage == 'stream') then
      call run_stage
   else
      call run_stream
   endif
else
   if (len(path) == 0) call usage('no FILE given')
   call read_whole(path, source, stat, errmsg)
   if (stat /= BARUCH_OK) call fail('cannot read "'//path//'": '//errmsg)
   if (len(stage) > 0) then
      call run_stage
   else
      call run_full
   endif
endif

contains
   subroutine run_full()
   !< Time the parse, the rendering and the writing, best of `repeat` each; print them.

   best = huge(1._real64)
   do r=1, repeat
      t = now()
      call doc%load(source, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call options%parse(doc, stat=stat, errmsg=errmsg)
      best(1) = min(best(1), now() - t)
      if (stat /= BARUCH_OK) call fail('cannot parse "'//path//'": '//errmsg)
   enddo
   do r=1, repeat
      t = now()
      call options%render_html(doc, html, stat=stat, errmsg=errmsg)
      best(2) = min(best(2), now() - t)
      if (stat /= BARUCH_OK) call fail('cannot render "'//path//'": '//errmsg)
   enddo
   do r=1, repeat
      t = now()
      call options%write_markdown(doc, markdown, stat=stat, errmsg=errmsg)
      best(3) = min(best(3), now() - t)
      if (stat /= BARUCH_OK) call fail('cannot write "'//path//'": '//errmsg)
   enddo

   if (len(html_out) > 0) then
      open(newunit=u, file=html_out, access='stream', form='unformatted', action='write', status='replace', iostat=ios)
      if (ios == 0) write(u, iostat=ios) html
      if (ios == 0) close(u)
      if (ios /= 0) call fail('cannot write "'//html_out//'"')
   endif
   write(*, '(A,I0,3(A,ES12.5),2(A,I0))') 'bytes ', len(source), ' parse ', best(1), ' render ', best(2), &
                                         ' write ', best(3), ' html ', len(html), ' markdown ', len(markdown)
   endsubroutine run_full

   subroutine run_stage()
   !< Run one stage `repeat` times after its untimed setup; print the best and the total time.
   real(real64) :: total !< Total time [s].
   real(real64) :: one   !< Best time [s].
   integer      :: nu    !< Unit on /dev/null.
   integer      :: bytes !< Bytes of the input (of the report for stream).

   bytes = 0
   nu = -1
   select case(stage)
   case('parse', 'render', 'write')
      call doc%load(source, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) call fail('cannot load "'//path//'": '//errmsg)
      if (stage /= 'parse') then
         call options%parse(doc, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) call fail('cannot parse "'//path//'": '//errmsg)
      endif
   case('stream')
      if (sink == 'null') call open_null(nu)
   endselect
   total = 0._real64
   one = huge(1._real64)
   do r=1, repeat
      t = now()
      select case(stage)
      case('load')
         call doc%load(source, stat=stat, errmsg=errmsg)
      case('parse')
         call options%parse(doc, stat=stat, errmsg=errmsg)
      case('render')
         call options%render_html(doc, html, stat=stat, errmsg=errmsg)
      case('write')
         call options%write_markdown(doc, markdown, stat=stat, errmsg=errmsg)
      case('stream')
         if (nu == -1) then
            call write_report(content, stat, errmsg, path=report)
         else
            call write_report(content, stat, errmsg, unit=nu)
         endif
      endselect
      t = now() - t
      total = total + t
      one = min(one, t)
      if (stat /= BARUCH_OK) call fail('stage '//stage//' failed: '//errmsg)
   enddo
   if (stage == 'stream') then
      if (nu /= -1) close(nu)
      bytes = file_size(report)
      if (bytes <= 0) then
         ! the report's size: written once into the file when the stage wrote it into /dev/null and the file is not
         ! there (when it is, it holds the same bytes: the content is fixed by the seed); a profiler collecting inside
         ! write_report would count this write too, so profile.sh writes the file first
         call write_report(content, stat, errmsg, path=report)
         if (stat /= BARUCH_OK) call fail('cannot write "'//report//'": '//errmsg)
         bytes = file_size(report)
      endif
   else
      bytes = len(source)
   endif
   write(*, '(A,A,A,I0,A,I0,2(A,ES12.5))', advance='no') 'stage ', stage, ' bytes ', bytes, ' repeat ', repeat, &
                                                         ' best ', one, ' total ', total
   select case(stage)
   case('load', 'parse')
      write(*, '(A,I0)', advance='no') ' lines ', doc%lines_number()
      if (stage == 'parse') call counts(0)
   case('render')
      call counts(len(html))
   case('write')
      call counts(len(markdown))
   endselect
   write(*, '(A)') ''
   endsubroutine run_stage

   subroutine counts(output)
   !< Append the parsed document's counts to the stage line: its lines, live nodes, text nodes and their bytes, and
   !< the bytes of the stage's output (0 for the parse): what a cost per line, per node or per text byte divides by.
   integer, intent(in) :: output !< Bytes of the output.
   integer(I4P)        :: n      !< Node.
   integer(I8P)        :: texts  !< Text nodes.
   integer(I8P)        :: tbytes !< Bytes of the text nodes' literals.

   texts = 0_I8P
   tbytes = 0_I8P
   do n=1_I4P, doc%last_node()
      if (doc%node_kind(n) == NODE_TEXT) then
         texts = texts + 1_I8P
         tbytes = tbytes + len(doc%literal(n), kind=I8P)
      endif
   enddo
   if (stage /= 'parse') write(*, '(A,I0)', advance='no') ' lines ', doc%lines_number()
   write(*, '(4(A,I0))', advance='no') ' nodes ', doc%nodes_number(), ' texts ', texts, ' text ', tbytes, &
                                        ' output ', output
   endsubroutine counts

   subroutine run_stream()
   !< Time the streaming writer into a file and into /dev/null, then read the file back and check its counts.
   real(real64)            :: tfile   !< Best time into the file [s].
   real(real64)            :: tnull   !< Best time into /dev/null [s].
   integer                 :: nu      !< Unit on /dev/null.
   integer(I4P)            :: counts(5) !< Headings, lists, items, code blocks, table rows read back.
   integer(I4P)            :: n       !< Node.
   type(markdown_options)  :: gfm     !< Options with the GFM table extension.
   type(markdown_document) :: back    !< The report read back.

   tfile = huge(1._real64)
   do r=1, repeat
      t = now()
      call write_report(content, stat, errmsg, path=report)
      tfile = min(tfile, now() - t)
      if (stat /= BARUCH_OK) call fail('cannot write "'//report//'": '//errmsg)
   enddo
   call open_null(nu)
   tnull = huge(1._real64)
   do r=1, repeat
      t = now()
      call write_report(content, stat, errmsg, unit=nu)
      tnull = min(tnull, now() - t)
      if (stat /= BARUCH_OK) call fail('cannot write into /dev/null: '//errmsg)
   enddo
   close(nu)
   call read_whole(report, source, stat, errmsg)
   if (stat /= BARUCH_OK) call fail('cannot read "'//report//'": '//errmsg)
   call gfm%register(gfm_table_extension(), stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call back%load(source, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call gfm%parse(back, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) call fail('cannot parse "'//report//'": '//errmsg)
   counts = 0_I4P
   do n=1, back%last_node()
      select case(back%node_kind(n))
      case(NODE_HEADING)
         counts(1) = counts(1) + 1_I4P
      case(NODE_LIST)
         counts(2) = counts(2) + 1_I4P
      case(NODE_ITEM)
         counts(3) = counts(3) + 1_I4P
      case(NODE_CODE_BLOCK)
         counts(4) = counts(4) + 1_I4P
      case(NODE_GFM_TABLE_ROW)
         counts(5) = counts(5) + 1_I4P
      endselect
   enddo
   counts(5) = counts(5) - 1_I4P ! the header row
   write(*, '(A,I0,2(A,ES12.5),5(A,I0))') 'stream bytes ', len(source), ' file ', tfile, ' null ', tnull, &
      ' headings ', counts(1), ' lists ', counts(2), ' items ', counts(3), ' codes ', counts(4), ' rows ', counts(5)
   if (any(counts /= [content%headings, content%lists, content%items, content%codes, content%rows])) &
      call fail('the report read back does not hold what was written: expected headings '// &
                trim(str_of(content%headings))//' lists '//trim(str_of(content%lists))//' items '// &
                trim(str_of(content%items))//' codes '//trim(str_of(content%codes))//' rows '// &
                trim(str_of(content%rows)))
   endsubroutine run_stream

   subroutine open_null(u)
   !< Open /dev/null for writing, an unformatted stream unit.
   integer, intent(out) :: u   !< Unit.
   integer              :: ios !< I/O status.

   open(newunit=u, file='/dev/null', access='stream', form='unformatted', action='write', status='old', iostat=ios)
   if (ios /= 0) call fail('cannot open /dev/null')
   endsubroutine open_null

   function file_size(name) result(bytes)
   !< Return the size of a file in bytes, -1 if it cannot be known.
   character(*), intent(in) :: name  !< File.
   integer                  :: bytes !< Size.
   logical                  :: there !< It exists.

   bytes = -1
   inquire(file=name, exist=there)
   if (there) inquire(file=name, size=bytes)
   endfunction file_size

   pure function str_of(n) result(s)
   !< Return an integer as decimal digits, left-adjusted.
   integer(I4P), intent(in) :: n !< Integer.
   character(16)            :: s !< Digits.

   write(s, '(I0)') n
   endfunction str_of

   function now() result(seconds)
   !< Return the wall clock [s], from `system_clock` with 64-bit counts.
   real(real64)   :: seconds !< Wall clock [s].
   integer(int64) :: count   !< Clock count.
   integer(int64) :: rate    !< Counts per second.

   call system_clock(count, rate)
   seconds = real(count, real64) / real(rate, real64)
   endfunction now

   subroutine register(name)
   !< Register a built-in extension by its name.
   character(*), intent(in) :: name !< Extension name.

   select case(name)
   case('table')
      call options%register(gfm_table_extension(), stat=stat, errmsg=errmsg)
   case('strikethrough')
      call options%register(gfm_strikethrough_extension(), stat=stat, errmsg=errmsg)
   case('tasklist')
      call options%register(gfm_tasklist_extension(), stat=stat, errmsg=errmsg)
   case('autolink')
      call options%register(gfm_autolink_extension(), stat=stat, errmsg=errmsg)
   case('alert')
      call options%register(gfm_alert_extension(), stat=stat, errmsg=errmsg)
   case('footnote')
      call options%register(gfm_footnote_extension(), stat=stat, errmsg=errmsg)
   case('container')
      call options%register(vp_container_extension(), stat=stat, errmsg=errmsg)
   case('math')
      call options%register(vp_math_extension(), stat=stat, errmsg=errmsg)
   case('frontmatter')
      call options%register(vp_frontmatter_extension(), stat=stat, errmsg=errmsg)
   case('anchor')
      call options%register(vp_anchor_extension(), stat=stat, errmsg=errmsg)
   case('attrs')
      call options%register(vp_attrs_extension(), stat=stat, errmsg=errmsg)
   case('import')
      call options%register(vp_import_extension(), stat=stat, errmsg=errmsg)
   case('toc')
      call options%register(vp_toc_extension(), stat=stat, errmsg=errmsg)
   case('fence_title')
      call options%register(vp_fence_title_extension(), stat=stat, errmsg=errmsg)
   case('underline')
      call options%register(md4c_underline_extension(), stat=stat, errmsg=errmsg)
   case('noop')
      call options%register(noop_extension(), stat=stat, errmsg=errmsg)
   case default
      call usage('unknown extension "'//name//'"')
   endselect
   if (stat /= BARUCH_OK) call usage('cannot register "'//name//'": '//errmsg)
   endsubroutine register

   subroutine get_argument(n, arg)
   !< Return a command-line argument, of any length.
   integer,                   intent(in)  :: n   !< Argument number.
   character(:), allocatable, intent(out) :: arg !< Argument.
   integer                                :: l   !< Length.

   call get_command_argument(n, length=l)
   allocate(character(l) :: arg)
   if (l > 0) call get_command_argument(n, value=arg)
   endsubroutine get_argument

   subroutine read_whole(path, bytes, stat, errmsg)
   !< Read a file whole.
   character(*),              intent(in)  :: path   !< File.
   character(:), allocatable, intent(out) :: bytes  !< Contents.
   integer(I4P),              intent(out) :: stat   !< Status.
   character(:), allocatable, intent(out) :: errmsg !< Message.
   character(256)                         :: iomsg  !< I/O message.
   integer                                :: u      !< Unit.
   integer                                :: n      !< Size.
   integer                                :: ios    !< Status.

   errmsg = ''
   open(newunit=u, file=path, access='stream', form='unformatted', action='read', status='old', iostat=ios, &
        iomsg=iomsg)
   if (ios == 0) then
      inquire(unit=u, size=n)
      allocate(character(max(n, 0)) :: bytes)
      if (n > 0) read(u, iostat=ios, iomsg=iomsg) bytes
      close(u)
   else
      bytes = ''
   endif
   stat = int(ios, I4P)
   if (ios /= 0) errmsg = trim(iomsg)
   endsubroutine read_whole

   subroutine fail(message)
   !< Report an error and stop with status 1.
   character(*), intent(in) :: message !< What failed.

   write(error_unit, '(A)') 'baruch_bench: '//message
   stop 1
   endsubroutine fail

   subroutine usage(message)
   !< Report a misuse and stop with status 2 (a plain STOP: no backtrace, the message says it all).
   character(*), intent(in) :: message !< What is wrong.

   write(error_unit, '(A)') 'baruch_bench: '//message
   write(error_unit, '(A)') 'usage: baruch_bench [--extension NAME]... [--repeat N] [--html OUTPUT] FILE'
   write(error_unit, '(A)') '       baruch_bench [--extension NAME]... [--repeat N] --stage load|parse|render|write FILE'
   write(error_unit, '(A)') '       baruch_bench [--repeat N] [--stage stream [--sink file|null]] --stream REPORT'
   stop 2
   endsubroutine usage
endprogram baruch_bench
