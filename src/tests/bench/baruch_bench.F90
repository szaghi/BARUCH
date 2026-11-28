!< BARUCH throughput driver: time the parse, the HTML rendering and the Markdown writing of one file, best of N.
program baruch_bench
!< BARUCH throughput driver: time the parse, the HTML rendering and the Markdown writing of one file, best of N.
!<
!< Run by `scripts/bench.sh` (plan szaghi/BARUCH#1, step 7.1; reference page docs/reference/performance.md):
!<
!<    baruch_bench [--extension NAME]... [--repeat N] [--html OUTPUT] FILE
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
!< implementation. `--extension NAME` registers a built-in extension, by the names of `baruch_spec_driver`. An error
!< is reported on standard error with exit status 1; a misuse stops with status 2.
!<
!< With no argument the driver does nothing and exits 0: it lives in `src/tests/bench/`, so the test modes build it into
!< `exe/` with every compiler, and `scripts/run_tests.sh` counts it as a test that builds and starts.
use, intrinsic :: iso_fortran_env, only : error_unit, int64, real64
use baruch
use penf,                          only : I4P
implicit none
character(:), allocatable :: arg      !< A command-line argument.
character(:), allocatable :: path     !< The file timed.
character(:), allocatable :: html_out !< File for the rendered HTML ('' none).
character(:), allocatable :: source   !< The file's bytes.
character(:), allocatable :: html     !< HTML rendered.
character(:), allocatable :: markdown !< Markdown written.
character(:), allocatable :: errmsg   !< Message.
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

if (command_argument_count() == 0) stop
path = ''
html_out = ''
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
if (len(path) == 0) call usage('no FILE given')

call read_whole(path, source, stat, errmsg)
if (stat /= BARUCH_OK) call fail('cannot read "'//path//'": '//errmsg)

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

contains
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
   stop 2
   endsubroutine usage
endprogram baruch_bench
