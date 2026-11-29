!< BARUCH benchmark: the report the streaming writer writes, its content made beforehand from a seed.
module baruch_bench_report
!< BARUCH benchmark: the report the streaming writer writes, its content made beforehand from a seed.
!<
!< `make_report` makes the content of a report (plan szaghi/BARUCH#5, step 1.2), the same bytes with every compiler
!< (a 64-bit xorshift generator, integer arithmetic only): a title, then `sections` sections, each a level-2 heading,
!< two paragraphs (one plain text, escaped by the writer, one composed with the inline helpers and written raw), a
!< bullet list of 4 items, each a paragraph and an ordered list of 2 items, and a fenced code block of 6 lines; after
!< half of the sections, a level-2 heading and a table of `rows` rows and 4 columns. `write_report` writes it with a
!< `markdown_writer` into a file it opens, or into a unit the caller opened, and finishes the writer: that is all it
!< does, so its cost is the streaming writer's (the toggle of `scripts/profile.sh --stage stream`).
!<
!< What the report holds once read back is known beforehand (`report_content%headings`, `%lists`, `%items`, `%codes`,
!< `%rows`): the benchmark driver checks it.
use baruch
use penf,  only : I4P, I8P
implicit none
private
public :: report_content
public :: make_report
public :: write_report

integer(I4P), parameter :: ITEMS = 4_I4P   !< Items of a section's bullet list.
integer(I4P), parameter :: SUBITEMS = 2_I4P !< Items of each item's ordered list.
integer(I4P), parameter :: CODE_LINES = 6_I4P !< Lines of a section's code block.
integer(I4P), parameter :: COLUMNS = 4_I4P !< Columns of the table.
integer,      parameter :: CELL = 24       !< Length of a table cell.
character,    parameter :: LF = achar(10)  !< Line feed.

character(10), parameter :: WORDS(48) = [character(10) :: &
   'the', 'parser', 'reads', 'each', 'line', 'once', 'and', 'keeps', 'offsets', 'into', 'a', 'single', &
   'buffer', 'while', 'writer', 'walks', 'tree', 'emitting', 'markdown', 'in', 'recorded', 'style', 'solver', 'mesh', &
   'flux', 'residual', 'stencil', 'boundary', 'halo', 'rank', 'thread', 'kernel', 'cache', 'vector', 'register', &
   'compiler', 'flag', 'release', 'x*y', 'a_b', '<tag>', '[ref]', '#3', '1.', '`tick`', 'v=1+2', 'end.', '100%'] !< Words.

type :: text
   !< A text of any length.
   character(:), allocatable :: s !< Its bytes.
endtype text

type :: report_content
   !< The content of a report, and what it holds once read back.
   integer(I4P)                  :: sections = 0_I4P !< Sections.
   integer(I4P)                  :: rows = 0_I4P     !< Rows of the table.
   character(:),     allocatable :: title            !< The title.
   type(text),       allocatable :: heading(:)       !< The sections' headings.
   type(text),       allocatable :: plain(:)         !< The sections' plain paragraphs.
   type(text),       allocatable :: composed(:)      !< The sections' composed paragraphs (Markdown).
   type(text),       allocatable :: item(:,:)        !< The items' paragraphs, by item and section.
   type(text),       allocatable :: subitem(:,:,:)   !< The sub-items, by sub-item, item and section.
   type(text),       allocatable :: code(:)          !< The sections' code.
   character(CELL),  allocatable :: header(:)        !< The table's header.
   character(CELL),  allocatable :: cells(:,:)       !< The table's cells, by column and row.
   integer(I4P)                  :: headings = 0_I4P !< Headings read back.
   integer(I4P)                  :: lists = 0_I4P    !< Lists read back.
   integer(I4P)                  :: items = 0_I4P    !< List items read back.
   integer(I4P)                  :: codes = 0_I4P    !< Code blocks read back.
endtype report_content

contains
   subroutine make_report(content, sections, rows, seed)
   !< Make the content of a report from a seed.
   type(report_content), intent(out) :: content  !< Content.
   integer(I4P),         intent(in)  :: sections !< Sections.
   integer(I4P),         intent(in)  :: rows     !< Rows of the table.
   integer(I8P),         intent(in)  :: seed     !< Seed (nonzero).
   integer(I8P)                      :: state    !< Generator state.
   integer(I4P)                      :: s        !< Section.
   integer(I4P)                      :: i        !< Item.
   integer(I4P)                      :: k        !< Counter.
   integer(I4P)                      :: w        !< A drawn integer.
   character(:), allocatable         :: code     !< Code (and the composed paragraph).
   type(markdown_writer)             :: md       !< A writer, for its inline helpers.

   state = seed
   if (state == 0_I8P) state = 88172645463325252_I8P
   content%sections = sections
   content%rows = rows
   content%title = 'Benchmark report: '//words_of(state, 4_I4P, 8_I4P)
   allocate(content%heading(sections), content%plain(sections), content%composed(sections), content%code(sections))
   allocate(content%item(ITEMS, sections), content%subitem(SUBITEMS, ITEMS, sections))
   do s=1, sections
      content%heading(s)%s = 'Section '//istr(s)//': '//words_of(state, 2_I4P, 6_I4P)
      content%plain(s)%s = words_of(state, 30_I4P, 60_I4P)//'.'
      ! one generator call per statement: the order of the calls inside an expression is the processor's
      code = md%md_text(words_of(state, 5_I4P, 15_I4P))
      code = code//' '//md%md_strong(words_of(state, 1_I4P, 3_I4P))
      code = code//' '//md%md_code(words_of(state, 1_I4P, 2_I4P))
      code = code//' '//md%md_link(words_of(state, 1_I4P, 3_I4P), 'https://example.org/'//istr(s))
      code = code//' '//md%md_emph(words_of(state, 2_I4P, 6_I4P))
      content%composed(s)%s = code//'.'
      do i=1, ITEMS
         content%item(i, s)%s = words_of(state, 3_I4P, 9_I4P)
         do k=1, SUBITEMS
            content%subitem(k, i, s)%s = words_of(state, 2_I4P, 7_I4P)
         enddo
      enddo
      code = ''
      do k=1, CODE_LINES
         code = code//'   call step('//istr(k)//', '//trim(WORDS(pick(state, size(WORDS, kind=I4P))))//')'//LF
      enddo
      content%code(s)%s = code
   enddo
   allocate(content%header(COLUMNS), content%cells(COLUMNS, rows))
   content%header = [character(CELL) :: 'row', 'name', 'value', 'note']
   do k=1, rows
      content%cells(1, k) = istr(k)
      w = pick(state, size(WORDS, kind=I4P))
      content%cells(2, k) = trim(WORDS(w))//'_'//istr(pick(state, 999_I4P))
      w = pick(state, 1000000_I4P)
      content%cells(3, k) = istr(w)//'.'//istr(pick(state, 999_I4P))
      content%cells(4, k) = words_of(state, 1_I4P, 2_I4P)
   enddo
   content%headings = 1_I4P + sections + 1_I4P
   content%lists = sections * (1_I4P + ITEMS)
   content%items = sections * ITEMS * (1_I4P + SUBITEMS)
   content%codes = sections
   endsubroutine make_report

   subroutine write_report(content, stat, errmsg, path, unit)
   !< Write a report with the streaming writer, into the file `path` (opened by the writer) or the open `unit`, and
   !< finish the writer.
   type(report_content),      intent(in)           :: content !< Content.
   integer(I4P),              intent(out)          :: stat    !< Status.
   character(:), allocatable, intent(out)          :: errmsg  !< Message.
   character(*),              intent(in), optional :: path    !< File.
   integer,                   intent(in), optional :: unit    !< Unit, open for writing.
   type(markdown_writer)                           :: w       !< Writer.
   integer(I4P)                                    :: s       !< Section.
   integer(I4P)                                    :: i       !< Item.
   integer(I4P)                                    :: k       !< Counter.

   if (present(path)) then
      call w%open(path, stat=stat, errmsg=errmsg)
   else
      call w%open(unit, stat=stat, errmsg=errmsg)
   endif
   if (stat /= BARUCH_OK) return
   call w%heading(1_I4P, content%title, stat=stat, errmsg=errmsg)
   do s=1, content%sections
      if (stat /= BARUCH_OK) exit
      if (s == content%sections / 2_I4P + 1_I4P) then
         call w%heading(2_I4P, 'The table', stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK) call w%begin_table(content%header, stat=stat, errmsg=errmsg)
         do k=1, content%rows
            if (stat /= BARUCH_OK) exit
            call w%table_row(content%cells(:, k), stat=stat, errmsg=errmsg)
         enddo
         if (stat == BARUCH_OK) call w%end_table(stat=stat, errmsg=errmsg)
      endif
      if (stat == BARUCH_OK) call w%heading(2_I4P, content%heading(s)%s, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call w%paragraph(content%plain(s)%s, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call w%paragraph(content%composed(s)%s, raw=.true., stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call w%begin_list(stat=stat, errmsg=errmsg)
      do i=1, ITEMS
         if (stat == BARUCH_OK) call w%begin_item(stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK) call w%paragraph(content%item(i, s)%s, stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK) call w%begin_list(ordered=.true., stat=stat, errmsg=errmsg)
         do k=1, SUBITEMS
            if (stat == BARUCH_OK) call w%item(content%subitem(k, i, s)%s, stat=stat, errmsg=errmsg)
         enddo
         if (stat == BARUCH_OK) call w%end_list(stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK) call w%end_item(stat=stat, errmsg=errmsg)
      enddo
      if (stat == BARUCH_OK) call w%end_list(stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call w%code_block(content%code(s)%s, info='fortran', stat=stat, errmsg=errmsg)
   enddo
   if (stat == BARUCH_OK) then
      call w%finish(stat=stat, errmsg=errmsg)
   elseif (w%is_open()) then
      call w%finish()
   endif
   endsubroutine write_report

   ! private procedures
   function pick(state, n) result(k)
   !< Advance the generator (xorshift64) and return an integer of 1 to `n`.
   integer(I8P), intent(inout) :: state !< Generator state.
   integer(I4P), intent(in)    :: n     !< Range.
   integer(I4P)                :: k     !< Integer of 1 to `n`.

   state = ieor(state, ishft(state, 13))
   state = ieor(state, ishft(state, -7))
   state = ieor(state, ishft(state, 17))
   k = int(modulo(ishft(state, -1), int(n, I8P)), I4P) + 1_I4P
   endfunction pick

   function words_of(state, low, high) result(phrase)
   !< Return `low` to `high` words, blank-separated.
   integer(I8P), intent(inout) :: state !< Generator state.
   integer(I4P), intent(in)    :: low   !< Fewest words.
   integer(I4P), intent(in)    :: high  !< Most words.
   character(:), allocatable   :: phrase !< Words.
   integer(I4P)                :: n     !< Words.
   integer(I4P)                :: k     !< Counter.

   n = low - 1_I4P + pick(state, high - low + 1_I4P)
   phrase = trim(WORDS(pick(state, size(WORDS, kind=I4P))))
   do k=2, n
      phrase = phrase//' '//trim(WORDS(pick(state, size(WORDS, kind=I4P))))
   enddo
   endfunction words_of

   pure function istr(n) result(s)
   !< Return an integer as its decimal digits.
   integer(I4P), intent(in)  :: n !< Integer.
   character(:), allocatable :: s !< Digits.
   character(16)             :: buf !< Buffer.

   write(buf, '(I0)') n
   s = trim(buf)
   endfunction istr
endmodule baruch_bench_report
