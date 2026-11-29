!< BARUCH, the streaming writer: Markdown written block by block while a program runs, for reports.
module baruch_stream
!< BARUCH, the streaming writer: Markdown written block by block while a program runs, for reports.
!<
!< `markdown_writer` writes into a file it opens (`open(path)`) or a unit the caller opened (`open(unit)`), with no
!< tree: what it is given is written at once, and **flushed after each block**, so the file read at any moment (or left
!< by a program killed between two blocks) is a document of the blocks written so far.
!<
!< **Containers** are a stack (`begin_quote`/`end_quote`, `begin_list`/`end_list`, `begin_item`/`end_item`): each is
!< a line prefix, written lazily on the first line of its content (`> `, an item's marker, then as many spaces). **Leaf
!< blocks** are one call each (`heading`, `paragraph`, `code_block`, `thematic_break`, `raw`; `item` is an item of one
!< paragraph). **Tables** are written row by row (`begin_table` writes the header, `table_row` one row, `end_table`
!< ends it): the column count is fixed by the header, cells are unpadded unless `widths=` asks; `align=` aligns each
!< column (`GFM_ALIGN_*`, as the tree's cells hold it: the delimiter row's colons, the padding on the aligned side).
!<
!< **Text** is escaped by the tree writer's escaper (`escape_markdown`, its most cautious reading: whatever is written
!< around a text, it reads back as that text), and every `[` too (a definition written with `raw` could make a pair a
!< link). With `raw=.true.` a block's content is Markdown, written as it is: the helpers `md_text`, `md_code`,
!< `md_link`, `md_emph`, `md_strong` compose it. Between blocks a blank line is written, but between the items of a
!< tight list and between the blocks of its items where the second cannot merge with the first.
!<
!< Errors (a misuse: a mismatched `end_*`, a cell count other than the header's, containers left open at `finish`, a
!< writer not open; an output that fails) are returned through `stat`/`errmsg`; a misused call writes nothing.
!< The writer holds its own state only: any number of writers can be open at once, in any thread.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : extension_slot
use baruch_ext_table,   only : GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT
use baruch_kinds_nodes, only : NODE_CODE_BLOCK
use baruch_writer,      only : write_markdown_document, escape_markdown
use baruch_status
implicit none
private
public :: markdown_writer

character, parameter :: LF = achar(10) !< Line feed.
character, parameter :: CR = achar(13) !< Carriage return.
character, parameter :: BS = achar(92) !< Backslash.

! frames: the document, then the open containers
integer(I4P), parameter :: FRAME_DOCUMENT = 0_I4P !< The document.
integer(I4P), parameter :: FRAME_QUOTE    = 1_I4P !< A block quote.
integer(I4P), parameter :: FRAME_LIST     = 2_I4P !< A list.
integer(I4P), parameter :: FRAME_ITEM     = 3_I4P !< A list item.
! what the last block written in a container leaves to the next one
integer(I4P), parameter :: LAST_NONE   = 0_I4P !< Nothing written in the container yet.
integer(I4P), parameter :: LAST_CLOSED = 1_I4P !< A block that a following line cannot continue.
integer(I4P), parameter :: LAST_OPEN   = 2_I4P !< A paragraph (a table, a raw block): a following line could continue it.
! what comes next, for the separation
integer(I4P), parameter :: NEXT_PARAGRAPH = 1_I4P !< A paragraph, a table, a raw block.
integer(I4P), parameter :: NEXT_CLOSED    = 2_I4P !< A heading, a code block, a thematic break, a block quote.
integer(I4P), parameter :: NEXT_LIST      = 3_I4P !< A list that can interrupt a paragraph (bullet, or ordered from 1).
integer(I4P), parameter :: NEXT_LIST_NOT  = 4_I4P !< An ordered list starting at another number.
integer(I4P), parameter :: NEXT_ITEM      = 5_I4P !< An item.
! the separation owed before a container's first line
integer(I4P), parameter :: SEP_NONE  = 0_I4P !< None.
integer(I4P), parameter :: SEP_BLANK = 1_I4P !< A blank line.
integer(I4P), parameter :: SEP_GLUED = 2_I4P !< None after an open paragraph, a blank line if the first line is a marker alone.

type :: stream_frame
   !< An open container (or the document): its prefixes and what was written in it.
   integer(I4P)              :: kind = FRAME_DOCUMENT !< `FRAME_*`.
   character(:), allocatable :: first                 !< Prefix of its first line.
   character(:), allocatable :: rest                  !< Prefix of its other lines.
   logical                   :: pending = .false.     !< Its first line is still to write.
   integer(I4P)              :: sep = SEP_NONE        !< Separation owed before its first line.
   integer(I4P)              :: last = LAST_NONE      !< What its last block leaves to the next.
   character                 :: prev_list = ' '       !< The marker of the list just ended in it, blank if none.
   ! a list
   logical                   :: ordered = .false.     !< Ordered.
   logical                   :: tight = .true.        !< Tight.
   character                 :: marker = '-'          !< Bullet, or the ordered delimiter.
   integer(I4P)              :: number = 1_I4P        !< The next item's number.
endtype stream_frame

type :: markdown_writer
   !< The streaming writer: Markdown written block by block into a file or a unit, flushed after each block.
   private
   integer                         :: unit = -1           !< Output unit.
   logical                         :: is_open_ = .false.  !< Open.
   logical                         :: owned = .false.     !< The unit is the writer's (a file it opened).
   logical                         :: binary = .false.    !< An unformatted stream unit (else formatted records).
   character(:),       allocatable :: eol                 !< Line ending.
   character(:),       allocatable :: name                !< The file, or `unit N`, for the messages.
   type(stream_frame), allocatable :: frames(:)           !< The document (0) and the open containers.
   integer(I4P)                    :: depth = 0_I4P       !< Open containers.
   integer(I4P)                    :: columns = 0_I4P     !< Columns of the open table, 0 if none.
   integer(I4P),       allocatable :: widths(:)           !< Widths of its cells, 0 for unpadded.
   integer(I4P),       allocatable :: aligns(:)           !< Alignments of its columns, `GFM_ALIGN_*`.
   character(:),       allocatable :: buf                 !< The current block's bytes.
   integer(I4P)                    :: used = 0_I4P        !< Bytes in `buf`.
   contains
      generic               :: open => open_file, open_unit !< Open on a file (created or replaced) or a unit.
      procedure, pass(self) :: finish            !< Flush, close a file the writer opened, check all is closed.
      procedure, pass(self) :: is_open           !< Return true between `open` and `finish`.
      procedure, pass(self) :: containers        !< Return the number of open containers.
      procedure, pass(self) :: begin_quote       !< Open a block quote.
      procedure, pass(self) :: end_quote         !< Close the block quote open last.
      procedure, pass(self) :: begin_list        !< Open a list, bullet or ordered, tight or loose.
      procedure, pass(self) :: end_list          !< Close the list open last.
      procedure, pass(self) :: begin_item        !< Open an item of the list open last.
      procedure, pass(self) :: end_item          !< Close the item open last.
      procedure, pass(self) :: item              !< Write an item holding one paragraph.
      procedure, pass(self) :: heading           !< Write an ATX heading.
      procedure, pass(self) :: paragraph         !< Write a paragraph.
      procedure, pass(self) :: code_block        !< Write a fenced code block.
      procedure, pass(self) :: thematic_break    !< Write a thematic break.
      procedure, pass(self) :: raw               !< Write Markdown as it is, as a block.
      procedure, pass(self) :: begin_table       !< Begin a table: the header row.
      procedure, pass(self) :: table_row         !< Write a row of the open table.
      procedure, pass(self) :: end_table         !< End the open table.
      procedure, nopass     :: md_text           !< Return a text escaped, to compose inline Markdown.
      procedure, nopass     :: md_code           !< Return a code span.
      procedure, nopass     :: md_link           !< Return an inline link.
      procedure, nopass     :: md_emph           !< Return an emphasis.
      procedure, nopass     :: md_strong         !< Return a strong emphasis.
      procedure, pass(self), private :: open_file  !< Open on a file.
      procedure, pass(self), private :: open_unit  !< Open on a unit.
endtype markdown_writer

contains
   ! life cycle
   subroutine open_file(self, path, crlf, stat, errmsg)
   !< Open the writer on a file, created or replaced, written byte for byte (stream access) with `newunit=`; line
   !< endings LF, or CRLF with `crlf=.true.`. A writer already open, or a file that cannot be opened, gives a status
   !< (`BARUCH_ERR_ARGUMENT`, `BARUCH_ERR_IO`).
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   character(*),              intent(in)            :: path   !< File.
   logical,                   intent(in),  optional :: crlf   !< CRLF line endings (default LF).
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(512)                                   :: iomsg  !< I/O message.
   integer                                          :: ios    !< I/O status.
   integer                                          :: u      !< Unit.

   if (self%is_open_) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%open: the writer is open on '//self%name// &
                        ': finish it first', stat, errmsg)
      return
   endif
   iomsg = ''
   open(newunit=u, file=path, access='stream', form='unformatted', action='write', status='replace', iostat=ios, &
        iomsg=iomsg)
   if (ios /= 0) then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%open: cannot open "'//path//'": '//trim(iomsg), stat, errmsg)
      return
   endif
   call start(self, u, .true., .true., '"'//path//'"', crlf)
   call status_ok(stat, errmsg)
   endsubroutine open_file

   subroutine open_unit(self, unit, crlf, stat, errmsg)
   !< Open the writer on a unit the caller opened for writing: a formatted unit gets one record per line, an
   !< unformatted stream unit the bytes; `finish` leaves it open. A unit that is not open, open for reading only, or
   !< unformatted but not stream gives `BARUCH_ERR_IO`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer,                   intent(in)            :: unit   !< Unit, open for writing.
   logical,                   intent(in),  optional :: crlf   !< CRLF line endings (default LF).
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(512)                                   :: iomsg  !< I/O message.
   character(16)                                    :: form   !< Its form.
   character(16)                                    :: acc    !< Its access.
   character(16)                                    :: act    !< Its action.
   character(:), allocatable                        :: what   !< The unit, for the messages.
   logical                                          :: opened !< It is open.
   integer                                          :: ios    !< I/O status.

   if (self%is_open_) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%open: the writer is open on '//self%name// &
                        ': finish it first', stat, errmsg)
      return
   endif
   what = 'unit '//istr(int(unit, I4P))
   iomsg = ''
   inquire(unit=unit, opened=opened, form=form, access=acc, action=act, iostat=ios, iomsg=iomsg)
   if (ios /= 0) then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%open: cannot inquire '//what//': '//trim(iomsg), stat, errmsg)
   elseif (.not. opened) then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%open: '//what//' is not open', stat, errmsg)
   elseif (trim(act) == 'READ') then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%open: '//what//' is open for reading only', stat, errmsg)
   elseif (trim(form) == 'UNFORMATTED' .and. trim(acc) /= 'STREAM') then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%open: '//what//' is unformatted but not stream: '// &
                        'it cannot take text', stat, errmsg)
   else
      call start(self, unit, .false., trim(form) == 'UNFORMATTED', what, crlf)
      call status_ok(stat, errmsg)
   endif
   endsubroutine open_unit

   subroutine finish(self, stat, errmsg)
   !< Finish the writing: close the file the writer opened (a unit the caller passed stays open). Containers or a
   !< table still open give `BARUCH_ERR_ARGUMENT` naming them; the writing is finished all the same (Markdown closes
   !< them at the end of the file). A writer not open gives `BARUCH_ERR_ARGUMENT`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(:), allocatable                        :: left   !< What is left open.
   character(512)                                   :: iomsg  !< I/O message.
   integer                                          :: ios    !< I/O status.
   integer(I4P)                                     :: k      !< Counter.

   if (.not. ready(self, 'finish', stat, errmsg)) return
   left = ''
   do k=self%depth, 1_I4P, -1_I4P
      left = left//', '//frame_name(self%frames(k)%kind)
   enddo
   if (self%columns > 0_I4P) left = ', table'//left
   ios = 0
   iomsg = ''
   if (self%owned) close(self%unit, iostat=ios, iomsg=iomsg)
   self%is_open_ = .false.
   self%owned = .false.
   self%unit = -1
   self%depth = 0_I4P
   self%columns = 0_I4P
   self%used = 0_I4P
   if (ios /= 0) then
      call status_error(BARUCH_ERR_IO, 'markdown_writer%finish: cannot close '//self%name//': '//trim(iomsg), stat, &
                        errmsg)
   elseif (len(left) > 0) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%finish: left open (innermost first): '//left(3:), stat, &
                        errmsg)
   else
      call status_ok(stat, errmsg)
   endif
   endsubroutine finish

   pure function is_open(self) result(is)
   !< Return true between `open` and `finish`.
   class(markdown_writer), intent(in) :: self !< Writer.
   logical                            :: is   !< Result.

   is = self%is_open_
   endfunction is_open

   pure function containers(self) result(number)
   !< Return the number of open containers (block quotes, lists, items).
   class(markdown_writer), intent(in) :: self   !< Writer.
   integer(I4P)                       :: number !< Containers.

   number = self%depth
   endfunction containers

   ! containers
   subroutine begin_quote(self, stat, errmsg)
   !< Open a block quote: the blocks until `end_quote` are inside it, behind `> `.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.

   if (.not. block_allowed(self, 'begin_quote', stat, errmsg)) return
   call push(self, FRAME_QUOTE, '> ', '> ', separation(self, NEXT_CLOSED))
   endsubroutine begin_quote

   subroutine end_quote(self, stat, errmsg)
   !< Close the block quote open last; an empty one is written as `>` alone. Anything else open last (a list, an item,
   !< a table) gives `BARUCH_ERR_ARGUMENT`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.
   logical                                          :: empty  !< Nothing was written in it.
   logical                                          :: open_  !< It ends with a paragraph.

   if (.not. closing(self, FRAME_QUOTE, 'end_quote', stat, errmsg)) return
   empty = self%frames(self%depth)%pending
   open_ = self%frames(self%depth)%last == LAST_OPEN
   if (empty) then ! its marker alone
      call emit(self, '')
   elseif (open_ .and. in_tight_item(self, self%depth - 1_I4P)) then
      ! a block after it in the tight item would continue its paragraph lazily; a blank line would loosen the list
      call emit(self, '')
   endif
   call pop(self, LAST_CLOSED)
   call output(self, 'end_quote', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine end_quote

   subroutine begin_list(self, ordered, start, tight, stat, errmsg)
   !< Open a list: bullet (default) or `ordered`, numbered from `start` (default 1, 0 to 999999999), `tight` (default)
   !< or loose; its items follow (`begin_item`, `item`). The marker is `-` (`1.`), or another one right after a list
   !< of the same marker (two lists in a row would be one).
   class(markdown_writer),    intent(inout)         :: self    !< Writer.
   logical,                   intent(in),  optional :: ordered !< Ordered (default false).
   integer(I4P),              intent(in),  optional :: start   !< The first item's number (default 1).
   logical,                   intent(in),  optional :: tight   !< Tight (default true).
   integer(I4P),              intent(out), optional :: stat    !< Status.
   character(:), allocatable, intent(out), optional :: errmsg  !< Message.
   logical                                          :: ord     !< Ordered.
   integer(I4P)                                     :: first   !< The first number.
   integer(I4P)                                     :: next    !< What it is, for the separation.
   character                                        :: prev    !< The marker of the list just before, if any.

   if (.not. block_allowed(self, 'begin_list', stat, errmsg)) return
   ord = .false.
   if (present(ordered)) ord = ordered
   first = 1_I4P
   if (present(start)) first = start
   if (ord .and. (first < 0_I4P .or. first > 999999999_I4P)) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_list: start '//istr(first)// &
                        ' is not 0 to 999999999', stat, errmsg)
      return
   endif
   next = NEXT_LIST
   if (ord .and. first /= 1_I4P) next = NEXT_LIST_NOT
   prev = self%frames(self%depth)%prev_list
   call push(self, FRAME_LIST, '', '', separation(self, next))
   associate(l => self%frames(self%depth))
      l%ordered = ord
      l%number = first
      if (present(tight)) l%tight = tight
      if (ord) then
         l%marker = '.'
         if (prev == '.') l%marker = ')'
      else
         l%marker = '-'
         if (prev == '-') l%marker = '*'
         if (prev == '*') l%marker = '+'
      endif
   endassociate
   endsubroutine begin_list

   subroutine end_list(self, stat, errmsg)
   !< Close the list open last (an item still open, or anything else open last, gives `BARUCH_ERR_ARGUMENT`). A list
   !< with no item writes nothing: Markdown has no empty list.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character                                        :: marker !< Its marker.
   logical                                          :: empty  !< No item was written.
   integer(I4P)                                     :: last   !< What its last item leaves.

   if (.not. closing(self, FRAME_LIST, 'end_list', stat, errmsg)) return
   marker = self%frames(self%depth)%marker
   empty = self%frames(self%depth)%pending
   last = self%frames(self%depth)%last
   call pop(self, last, keep=empty)
   if (.not. empty) self%frames(self%depth)%prev_list = marker
   call status_ok(stat, errmsg)
   endsubroutine end_list

   subroutine begin_item(self, stat, errmsg)
   !< Open an item of the list open last: the blocks until `end_item` are inside it, behind its marker (first line)
   !< and as many spaces (other lines). Outside a list (its items), `BARUCH_ERR_ARGUMENT`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(:), allocatable                        :: marker !< The item's marker and its space.

   if (.not. ready(self, 'begin_item', stat, errmsg)) return
   if (self%columns > 0_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_item: a table is open', stat, errmsg)
      return
   endif
   if (self%frames(self%depth)%kind /= FRAME_LIST) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_item: no list is open last ('// &
                        frame_name(self%frames(self%depth)%kind)//')', stat, errmsg)
      return
   endif
   associate(l => self%frames(self%depth))
      if (l%ordered) then
         marker = istr(l%number)//l%marker//' '
         l%number = l%number + 1_I4P
      else
         marker = l%marker//' '
      endif
   endassociate
   call push(self, FRAME_ITEM, marker, repeat(' ', len(marker)), separation(self, NEXT_ITEM))
   call status_ok(stat, errmsg)
   endsubroutine begin_item

   subroutine end_item(self, stat, errmsg)
   !< Close the item open last; an empty one is written as its marker alone. Anything else open last gives
   !< `BARUCH_ERR_ARGUMENT`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.
   integer(I4P)                                     :: last   !< What its last block leaves (an empty item: closed).

   if (.not. closing(self, FRAME_ITEM, 'end_item', stat, errmsg)) return
   if (self%frames(self%depth)%pending) call emit(self, '')
   last = max(LAST_CLOSED, self%frames(self%depth)%last)
   call pop(self, last)
   call output(self, 'end_item', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine end_item

   subroutine item(self, text, raw, stat, errmsg)
   !< Write an item of the list open last holding one paragraph: `begin_item`, `paragraph`, `end_item`.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   character(*),              intent(in)            :: text   !< The paragraph's text (Markdown with `raw`).
   logical,                   intent(in),  optional :: raw    !< The text is Markdown, written as it is.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.

   call self%begin_item(stat=ierr, errmsg=msg)
   if (ierr == BARUCH_OK) call self%paragraph(text, raw=raw, stat=ierr, errmsg=msg)
   if (ierr == BARUCH_OK) call self%end_item(stat=ierr, errmsg=msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine item

   ! leaf blocks
   subroutine heading(self, level, text, raw, stat, errmsg)
   !< Write an ATX heading of a level (1 to 6). The text is escaped (a line feed in it is written as a reference: an
   !< ATX heading is one line), and so is a `#` run ending it (a closing sequence otherwise).
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(in)            :: level  !< Level, 1 to 6.
   character(*),              intent(in)            :: text   !< Text (Markdown with `raw`).
   logical,                   intent(in),  optional :: raw    !< The text is Markdown, written as it is.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(:), allocatable                        :: md     !< The heading's content.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.
   integer(I4P)                                     :: k      !< Position.

   if (.not. block_allowed(self, 'heading', stat, errmsg)) return
   if (level < 1_I4P .or. level > 6_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%heading: level '//istr(level)//' is not 1 to 6', stat, &
                        errmsg)
      return
   endif
   if (is_raw(raw)) then
      md = ends_protected(one_line(text))
   else
      md = text_escaped(text, .true.)
      ! a final run of `#` after white space (or alone) would be a closing sequence
      k = len(md, kind=I4P)
      do while (k > 0_I4P)
         if (md(k:k) /= '#') exit
         k = k - 1_I4P
      enddo
      if (k < len(md, kind=I4P)) then
         if (k == 0_I4P) then
            md = BS//md
         elseif (md(k:k) == ' ' .or. md(k:k) == achar(9)) then
            md = md(1:k)//BS//md(k+1:)
         endif
      endif
   endif
   call separate(self, NEXT_CLOSED)
   if (len(md) > 0) then
      call emit(self, repeat('#', level)//' '//md)
   else
      call emit(self, repeat('#', level))
   endif
   call leaf_done(self, LAST_CLOSED)
   call output(self, 'heading', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine heading

   subroutine paragraph(self, text, raw, stat, errmsg)
   !< Write a paragraph. The text is escaped, line by line: a line feed in it is a line ending of the paragraph (a soft
   !< break); an empty line is left out (it would end the paragraph). A text with no line writes nothing.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   character(*),              intent(in)            :: text   !< Text (Markdown with `raw`).
   logical,                   intent(in),  optional :: raw    !< The text is Markdown, written as it is.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   character(:), allocatable                        :: line   !< A line.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.
   integer(I4P)                                     :: i, j   !< Bounds of a line.
   logical                                          :: first  !< The paragraph's first line.
   logical                                          :: r      !< Raw.

   if (.not. block_allowed(self, 'paragraph', stat, errmsg)) return
   r = is_raw(raw)
   first = .true.
   i = 1_I4P
   do while (i <= len(text, kind=I4P))
      j = index(text(i:), LF) + i - 1_I4P
      if (j < i) j = len(text, kind=I4P) + 1_I4P
      line = text(i:j-1)
      if (len(line) > 0) then
         if (line(len(line):len(line)) == CR) line = line(1:len(line)-1)
      endif
      i = j + 1_I4P
      if (len(line) == 0) cycle
      if (r) then
         line = ends_protected(line)
      else
         line = text_escaped(line, first)
      endif
      if (first) call separate(self, NEXT_PARAGRAPH)
      call emit(self, line)
      first = .false.
   enddo
   if (.not. first) call leaf_done(self, LAST_OPEN)
   call output(self, 'paragraph', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine paragraph

   subroutine code_block(self, code, info, stat, errmsg)
   !< Write a fenced code block, as the tree writer writes one (`baruch_writer`, canonical style): backticks, more than
   !< any backtick fence inside; tildes when the info string holds a backtick. A code not ending with a line feed gets
   !< one (the block's last line ends).
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   character(*),              intent(in)            :: code   !< Code, its lines ended by line feeds.
   character(*),              intent(in),  optional :: info   !< Info string (the language first).
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   type(markdown_document)                          :: doc    !< The block alone.
   type(extension_slot), allocatable                :: none(:) !< No extension (allocated: ifx 2026.2 -qopenmp,
                                                               !< szaghi/BARUCH#3 B3).
   character(:), allocatable                        :: md     !< It, written.
   integer(I4P)                                     :: node   !< The block.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.

   allocate(none(0))
   if (.not. block_allowed(self, 'code_block', stat, errmsg)) return
   call doc%initialize(capacity=2_I4P)
   node = doc%new_node(NODE_CODE_BLOCK)
   if (len(code) > 0) then
      if (code(len(code):len(code)) == LF) then
         call doc%set_literal(node, code)
      else
         call doc%set_literal(node, code//LF)
      endif
   endif
   if (present(info)) call doc%set_info(node, info)
   call doc%append_child(doc%root(), node)
   msg = ''
   call write_markdown_document(doc, none, .true., md, ierr, msg)
   call separate(self, NEXT_CLOSED)
   call emit_lines(self, md)
   call leaf_done(self, LAST_CLOSED)
   call output(self, 'code_block', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine code_block

   subroutine thematic_break(self, stat, errmsg)
   !< Write a thematic break: `***`, or `___` behind a `*` bullet (`* ***` would be a break of its own).
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   integer(I4P)                                     :: ierr   !< Status.
   character(:), allocatable                        :: msg    !< Message.
   integer(I4P)                                     :: k      !< Counter.
   character                                        :: c      !< The break's character.

   if (.not. block_allowed(self, 'thematic_break', stat, errmsg)) return
   c = '*'
   do k=1, self%depth
      if (self%frames(k)%pending .and. index(self%frames(k)%first, '*') > 0) c = '_'
   enddo
   call separate(self, NEXT_CLOSED)
   call emit(self, repeat(c, 3))
   call leaf_done(self, LAST_CLOSED)
   call output(self, 'thematic_break', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine thematic_break

   subroutine raw(self, markdown, stat, errmsg)
   !< Write Markdown as it is, as a block (its lines behind the containers' prefixes): what it means is the caller's.
   !< It is taken as a paragraph for what follows (a line after it could continue it). An empty text writes nothing.
   class(markdown_writer),    intent(inout)         :: self     !< Writer.
   character(*),              intent(in)            :: markdown !< Markdown.
   integer(I4P),              intent(out), optional :: stat     !< Status.
   character(:), allocatable, intent(out), optional :: errmsg   !< Message.
   integer(I4P)                                     :: ierr     !< Status.
   character(:), allocatable                        :: msg      !< Message.

   if (.not. block_allowed(self, 'raw', stat, errmsg)) return
   if (len(markdown) > 0) then
      call separate(self, NEXT_PARAGRAPH)
      call emit_lines(self, markdown)
      call leaf_done(self, LAST_OPEN)
   endif
   call output(self, 'raw', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine raw

   ! tables
   subroutine begin_table(self, header, widths, raw, align, stat, errmsg)
   !< Begin a table (GFM): the header row and the delimiter row, written and flushed. Its cells fix the column count;
   !< `widths` pads each column's cells to a width (default: unpadded). Cells are trimmed and escaped (a `|` too), or,
   !< with `raw`, Markdown written as it is (a `|` escaped, a line feed made a space). `align` gives each column an
   !< alignment, `GFM_ALIGN_NONE`, `_LEFT`, `_CENTER` or `_RIGHT` (default none): the delimiter row's colons (`---`,
   !< `:--`, `:-:`, `--:`, as wide as `widths` asks, at least 3), and a padded cell padded on its aligned side (right
   !< aligned: on the left; centred: on both sides, the odd space on the right; else on the right). `widths` or `align`
   !< of another size than the header, or an alignment out of 0..3, gives `BARUCH_ERR_ARGUMENT` and writes nothing.
   !< Until `end_table`, only rows.
   class(markdown_writer),    intent(inout)         :: self      !< Writer.
   character(*),              intent(in)            :: header(:) !< The header's cells.
   integer(I4P),              intent(in),  optional :: widths(:) !< Width of each column's cells.
   logical,                   intent(in),  optional :: raw       !< The cells are Markdown, written as they are.
   integer(I4P),              intent(in),  optional :: align(:)  !< Alignment of each column, `GFM_ALIGN_*`.
   integer(I4P),              intent(out), optional :: stat      !< Status.
   character(:), allocatable, intent(out), optional :: errmsg    !< Message.
   character(:), allocatable                        :: line      !< The delimiter row.
   integer(I4P)                                     :: ierr      !< Status.
   character(:), allocatable                        :: msg       !< Message.
   integer(I4P)                                     :: k         !< Counter.
   integer(I4P)                                     :: d         !< A delimiter's width.

   if (.not. block_allowed(self, 'begin_table', stat, errmsg)) return
   if (size(header) == 0) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_table: a table needs a column', stat, errmsg)
      return
   endif
   if (present(widths)) then
      if (size(widths) /= size(header)) then
         call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_table: '//istr(size(widths, kind=I4P))// &
                           ' widths for '//istr(size(header, kind=I4P))//' columns', stat, errmsg)
         return
      endif
   endif
   if (present(align)) then
      if (size(align) /= size(header)) then
         call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_table: '//istr(size(align, kind=I4P))// &
                           ' alignments for '//istr(size(header, kind=I4P))//' columns', stat, errmsg)
         return
      endif
      do k=1, size(align, kind=I4P)
         if (align(k) < GFM_ALIGN_NONE .or. align(k) > GFM_ALIGN_RIGHT) then
            call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%begin_table: alignment '//istr(align(k))// &
                              ' of column '//istr(k)//' (not a GFM_ALIGN_* value, 0 to 3)', stat, errmsg)
            return
         endif
      enddo
   endif
   self%columns = size(header, kind=I4P)
   if (allocated(self%widths)) deallocate(self%widths)
   allocate(self%widths(self%columns))
   self%widths = 0_I4P
   if (present(widths)) self%widths = max(0_I4P, widths)
   if (allocated(self%aligns)) deallocate(self%aligns)
   allocate(self%aligns(self%columns))
   self%aligns = GFM_ALIGN_NONE
   if (present(align)) self%aligns = align
   call separate(self, NEXT_PARAGRAPH)
   call emit(self, row_line(self, header, is_raw(raw)))
   line = '|'
   do k=1, self%columns
      d = max(3_I4P, self%widths(k))
      select case(self%aligns(k))
      case(GFM_ALIGN_LEFT)
         line = line//' :'//repeat('-', d - 1_I4P)//' |'
      case(GFM_ALIGN_CENTER)
         line = line//' :'//repeat('-', d - 2_I4P)//': |'
      case(GFM_ALIGN_RIGHT)
         line = line//' '//repeat('-', d - 1_I4P)//': |'
      case default
         line = line//' '//repeat('-', d)//' |'
      endselect
   enddo
   call emit(self, line)
   call leaf_done(self, LAST_OPEN)
   call output(self, 'begin_table', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine begin_table

   subroutine table_row(self, cells, raw, stat, errmsg)
   !< Write a row of the open table, flushed: as many cells as the header's (else `BARUCH_ERR_ARGUMENT`, nothing
   !< written), padded to the widths if any.
   class(markdown_writer),    intent(inout)         :: self     !< Writer.
   character(*),              intent(in)            :: cells(:) !< Cells.
   logical,                   intent(in),  optional :: raw      !< The cells are Markdown, written as they are.
   integer(I4P),              intent(out), optional :: stat     !< Status.
   character(:), allocatable, intent(out), optional :: errmsg   !< Message.
   integer(I4P)                                     :: ierr     !< Status.
   character(:), allocatable                        :: msg      !< Message.

   if (.not. ready(self, 'table_row', stat, errmsg)) return
   if (self%columns == 0_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%table_row: no table is open', stat, errmsg)
      return
   endif
   if (size(cells, kind=I4P) /= self%columns) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%table_row: '//istr(size(cells, kind=I4P))// &
                        ' cells in a table of '//istr(self%columns)//' columns', stat, errmsg)
      return
   endif
   call emit(self, row_line(self, cells, is_raw(raw)))
   call output(self, 'table_row', ierr, msg)
   call set_status(ierr, msg, stat, errmsg)
   endsubroutine table_row

   subroutine end_table(self, stat, errmsg)
   !< End the open table (none open: `BARUCH_ERR_ARGUMENT`). Nothing is written: a blank line ends a table.
   class(markdown_writer),    intent(inout)         :: self   !< Writer.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.

   if (.not. ready(self, 'end_table', stat, errmsg)) return
   if (self%columns == 0_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%end_table: no table is open', stat, errmsg)
      return
   endif
   self%columns = 0_I4P
   call status_ok(stat, errmsg)
   endsubroutine end_table

   ! helpers: inline Markdown
   function md_text(text) result(md)
   !< Return a text escaped so that it reads back as itself wherever it is put in a block's Markdown (`raw=.true.`):
   !< its white space at both ends as it is, the rest by `escape_markdown` as at a line's start and end, every bracket
   !< and a final `!` escaped too. The white space at the ends of a raw line is the block's to protect: `paragraph`,
   !< `heading`, `item` and the table cells write it as references.
   character(*), intent(in)  :: text !< Text.
   character(:), allocatable :: md   !< Markdown.
   integer(I4P)              :: i, j !< Bounds of the text within its white space.

   i = verify(text, ' '//achar(9), kind=I4P)
   if (i == 0_I4P) then
      md = text
      return
   endif
   j = verify(text, ' '//achar(9), back=.true., kind=I4P)
   md = text_escaped(text(i:j), .true.)
   if (md(len(md):len(md)) == '!' .and. mod(backslashes(md, len(md, kind=I4P)), 2_I4P) == 0_I4P) &
      md = md(1:len(md)-1)//BS//'!'
   md = text(1:i-1)//md//text(j+1:)
   endfunction md_text

   function md_code(code) result(md)
   !< Return a code span holding a code: the shortest backtick string the code does not hold, a space inside each when
   !< the code starts or ends with a backtick, or with a space at both ends. A line feed becomes a space (a code span
   !< reads line endings as spaces); an empty code returns an empty text (Markdown has no empty code span).
   character(*), intent(in)  :: code  !< Code.
   character(:), allocatable :: md    !< Markdown.
   character(:), allocatable :: c     !< The code, on one line.
   integer(I4P)              :: n     !< Backticks of the delimiters.
   integer(I4P)              :: k, r  !< Position, run length.
   logical                   :: pad   !< Pad with spaces.
   logical,      allocatable :: has(:) !< A run of each length is in the code.

   md = ''
   if (len(code) == 0) return
   c = one_line(code)
   allocate(has(len(c) + 1))
   has = .false.
   k = 1_I4P
   do while (k <= len(c, kind=I4P))
      if (c(k:k) == '`') then
         r = 0_I4P
         do while (k <= len(c, kind=I4P))
            if (c(k:k) /= '`') exit
            r = r + 1_I4P
            k = k + 1_I4P
         enddo
         has(r) = .true.
      else
         k = k + 1_I4P
      endif
   enddo
   n = 1_I4P
   do while (has(n))
      n = n + 1_I4P
   enddo
   pad = c(1:1) == '`' .or. c(len(c):len(c)) == '`'
   if (.not. pad .and. len(c) > 1) pad = c(1:1) == ' ' .and. c(len(c):len(c)) == ' ' .and. verify(c, ' ') > 0
   if (pad) c = ' '//c//' '
   md = repeat('`', n)//c//repeat('`', n)
   endfunction md_code

   function md_link(text, destination, title, raw) result(md)
   !< Return an inline link: its text escaped (Markdown with `raw`), its destination between `<` and `>` when it holds
   !< white space, a control character, `<` or `>`, or is empty, its title between `"`, each with its own escapes.
   character(*), intent(in)           :: text        !< The link's text (Markdown with `raw`).
   character(*), intent(in)           :: destination !< Destination.
   character(*), intent(in), optional :: title       !< Title.
   logical,      intent(in), optional :: raw         !< The text is Markdown, written as it is.
   character(:), allocatable          :: md          !< Markdown.
   character(:), allocatable          :: t           !< Text.
   logical                            :: angle       !< The destination goes between `<` and `>`.
   integer(I4P)                       :: k           !< Position.
   character                          :: c           !< A byte.

   if (is_raw(raw)) then
      t = text
   else
      t = text_escaped(text, .true.)
   endif
   md = '['//t//']('
   angle = len(destination) == 0
   do k=1, len(destination, kind=I4P)
      c = destination(k:k)
      if (iachar(c) <= 32 .or. iachar(c) == 127 .or. c == '<' .or. c == '>') angle = .true.
   enddo
   if (angle) md = md//'<'
   do k=1, len(destination, kind=I4P)
      c = destination(k:k)
      select case(c)
      case(BS, '&', '<', '>')
         md = md//BS//c
      case('(', ')')
         if (angle) then
            md = md//c
         else
            md = md//BS//c
         endif
      case(LF)
         md = md//'&#10;'
      case(CR)
         md = md//'&#13;'
      case default
         md = md//c
      endselect
   enddo
   if (angle) md = md//'>'
   if (present(title)) then
      md = md//' "'
      do k=1, len(title, kind=I4P)
         c = title(k:k)
         select case(c)
         case(BS, '&', '"')
            md = md//BS//c
         case(LF)
            md = md//'&#10;'
         case(CR)
            md = md//'&#13;'
         case default
            md = md//c
         endselect
      enddo
      md = md//'"'
   endif
   md = md//')'
   endfunction md_link

   function md_emph(text, raw) result(md)
   !< Return an emphasis: `*` around the text escaped (Markdown with `raw`; `_` when it starts or ends with `*`). As
   !< CommonMark's flanking rules say, a text starting or ending with white space is no emphasis, and one starting or
   !< ending with punctuation needs white space or punctuation outside it. An empty text returns an empty text.
   character(*), intent(in)           :: text !< Text (Markdown with `raw`).
   logical,      intent(in), optional :: raw  !< The text is Markdown, written as it is.
   character(:), allocatable          :: md   !< Markdown.

   md = delimited(text, is_raw(raw), 1_I4P)
   endfunction md_emph

   function md_strong(text, raw) result(md)
   !< Return a strong emphasis: `**` around the text escaped (Markdown with `raw`; `__` when it starts or ends with
   !< `*`), with the flanking rules of `md_emph`.
   character(*), intent(in)           :: text !< Text (Markdown with `raw`).
   logical,      intent(in), optional :: raw  !< The text is Markdown, written as it is.
   character(:), allocatable          :: md   !< Markdown.

   md = delimited(text, is_raw(raw), 2_I4P)
   endfunction md_strong

   ! private
   subroutine start(self, unit, owned, binary, name, crlf)
   !< Reset the writer's state, open on a unit.
   type(markdown_writer), intent(inout)        :: self   !< Writer.
   integer,               intent(in)           :: unit   !< Unit.
   logical,               intent(in)           :: owned  !< The writer opened it.
   logical,               intent(in)           :: binary !< An unformatted stream.
   character(*),          intent(in)           :: name   !< For the messages.
   logical,               intent(in), optional :: crlf   !< CRLF line endings.

   self%unit = unit
   self%owned = owned
   self%binary = binary
   self%name = name
   self%is_open_ = .true.
   self%eol = LF
   if (present(crlf)) then
      if (crlf) self%eol = CR//LF
   endif
   if (allocated(self%frames)) deallocate(self%frames)
   allocate(self%frames(0:7))
   self%frames(0) = stream_frame(kind=FRAME_DOCUMENT, first='', rest='')
   self%depth = 0_I4P
   self%columns = 0_I4P
   if (.not. allocated(self%buf)) allocate(character(1024) :: self%buf)
   self%used = 0_I4P
   endsubroutine start

   function ready(self, proc, stat, errmsg) result(ok)
   !< Return true if the writer is open, else set the status.
   type(markdown_writer),     intent(in)            :: self   !< Writer.
   character(*),              intent(in)            :: proc   !< The calling procedure.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   logical                                          :: ok     !< Open.

   ok = self%is_open_
   if (.not. ok) call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%'//proc//': the writer is not open', stat, &
                                   errmsg)
   endfunction ready

   function block_allowed(self, proc, stat, errmsg) result(ok)
   !< Return true if a block can start: the writer open, no table open, the container open last not a list (it holds
   !< items); else set the status.
   type(markdown_writer),     intent(in)            :: self   !< Writer.
   character(*),              intent(in)            :: proc   !< The calling procedure.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   logical                                          :: ok     !< A block can start.

   ok = ready(self, proc, stat, errmsg)
   if (.not. ok) return
   ok = .false.
   if (self%columns > 0_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%'//proc//': a table is open (end_table first)', stat, &
                        errmsg)
   elseif (self%frames(self%depth)%kind == FRAME_LIST) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%'//proc//': a list holds items only (begin_item first)', &
                        stat, errmsg)
   else
      ok = .true.
      call status_ok(stat, errmsg)
   endif
   endfunction block_allowed

   function closing(self, kind, proc, stat, errmsg) result(ok)
   !< Return true if the container open last is of a kind and no table is open; else set the status.
   type(markdown_writer),     intent(in)            :: self   !< Writer.
   integer(I4P),              intent(in)            :: kind   !< `FRAME_*`.
   character(*),              intent(in)            :: proc   !< The calling procedure.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.
   logical                                          :: ok     !< It can close.

   ok = ready(self, proc, stat, errmsg)
   if (.not. ok) return
   ok = .false.
   if (self%columns > 0_I4P) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%'//proc//': a table is open (end_table first)', stat, &
                        errmsg)
   elseif (self%frames(self%depth)%kind /= kind) then
      call status_error(BARUCH_ERR_ARGUMENT, 'markdown_writer%'//proc//': the container open last is '// &
                        frame_name(self%frames(self%depth)%kind)//', not '//frame_name(kind), stat, errmsg)
   else
      ok = .true.
      call status_ok(stat, errmsg)
   endif
   endfunction closing

   pure function frame_name(kind) result(name)
   !< Return the name of a frame's kind.
   integer(I4P), intent(in)  :: kind !< `FRAME_*`.
   character(:), allocatable :: name !< Name.

   select case(kind)
   case(FRAME_QUOTE)
      name = 'a block quote'
   case(FRAME_LIST)
      name = 'a list'
   case(FRAME_ITEM)
      name = 'an item'
   case default
      name = 'the document'
   endselect
   endfunction frame_name

   function in_tight_item(self, k) result(tight)
   !< Return true if frame `k` is an item of a tight list.
   type(markdown_writer), intent(in) :: self  !< Writer.
   integer(I4P),          intent(in) :: k     !< Frame.
   logical                           :: tight !< Result.

   tight = .false.
   if (k < 1_I4P) return
   if (self%frames(k)%kind == FRAME_ITEM) tight = self%frames(k-1)%tight
   endfunction in_tight_item

   function separation(self, next) result(sep)
   !< Return what separates the block that starts in the container open last from the block before it: none for the
   !< first; between the items of a tight list, none; between the blocks of an item of a tight list, none, unless the
   !< second would continue the first (a paragraph after a paragraph, a list that cannot interrupt one); else a blank
   !< line.
   type(markdown_writer), intent(in) :: self !< Writer.
   integer(I4P),          intent(in) :: next !< `NEXT_*`.
   integer(I4P)                      :: sep  !< `SEP_*`.

   associate(f => self%frames(self%depth))
      sep = SEP_NONE
      if (f%last == LAST_NONE) return
      sep = SEP_BLANK
      if (f%kind == FRAME_LIST) then
         if (f%tight) sep = SEP_NONE
      elseif (in_tight_item(self, self%depth)) then
         if (f%last == LAST_CLOSED) then
            sep = SEP_NONE
         else
            select case(next)
            case(NEXT_CLOSED)
               sep = SEP_NONE
            case(NEXT_LIST)
               sep = SEP_GLUED
            endselect
         endif
      endif
   endassociate
   endfunction separation

   subroutine separate(self, next)
   !< Write what separates a leaf block from the block before it in the container open last.
   type(markdown_writer), intent(inout) :: self !< Writer.
   integer(I4P),          intent(in)    :: next !< `NEXT_*`.

   if (separation(self, next) == SEP_BLANK) call put(self, rstrip(prefixes(self, self%depth))//self%eol)
   endsubroutine separate

   subroutine push(self, kind, first, rest, sep)
   !< Open a container frame.
   type(markdown_writer), intent(inout) :: self  !< Writer.
   integer(I4P),          intent(in)    :: kind  !< `FRAME_*`.
   character(*),          intent(in)    :: first !< Prefix of its first line.
   character(*),          intent(in)    :: rest  !< Prefix of the others.
   integer(I4P),          intent(in)    :: sep   !< Separation owed before its first line.
   type(stream_frame), allocatable      :: grown(:) !< Grown frames.

   if (self%depth == ubound(self%frames, 1)) then
      allocate(grown(0:2*self%depth+1))
      grown(0:self%depth) = self%frames(0:self%depth)
      call move_alloc(grown, self%frames)
   endif
   self%depth = self%depth + 1_I4P
   self%frames(self%depth) = stream_frame(kind=kind, first=first, rest=rest, pending=.true., sep=sep)
   endsubroutine push

   subroutine pop(self, last, keep)
   !< Close the container open last: its parent's last block is now it, leaving `last` (unless `keep`: it wrote nothing).
   type(markdown_writer), intent(inout)        :: self !< Writer.
   integer(I4P),          intent(in)           :: last !< What it leaves to the next block.
   logical,               intent(in), optional :: keep !< Leave the parent's record as it was.

   self%depth = self%depth - 1_I4P
   if (present(keep)) then
      if (keep) return
   endif
   self%frames(self%depth)%last = last
   self%frames(self%depth)%prev_list = ' '
   endsubroutine pop

   subroutine leaf_done(self, last)
   !< Record a leaf block written in the container open last.
   type(markdown_writer), intent(inout) :: self !< Writer.
   integer(I4P),          intent(in)    :: last !< What it leaves to the next block.

   self%frames(self%depth)%last = last
   self%frames(self%depth)%prev_list = ' '
   endsubroutine leaf_done

   function prefixes(self, upto) result(p)
   !< Return the other-line prefixes of the frames 1 to `upto`.
   type(markdown_writer), intent(in) :: self !< Writer.
   integer(I4P),          intent(in) :: upto !< Last frame.
   character(:), allocatable         :: p    !< Prefixes.
   integer(I4P)                      :: k    !< Counter.

   p = ''
   do k=1, upto
      p = p//self%frames(k)%rest
   enddo
   endfunction prefixes

   subroutine emit(self, content)
   !< Write a line of the current block behind the containers' prefixes: the first-line prefixes of the containers
   !< whose first line it is (after the blank line the outermost of them owes, if any), the other-line prefixes of the
   !< others. A line with no content loses its trailing white space.
   type(markdown_writer), intent(inout) :: self    !< Writer.
   character(*),          intent(in)    :: content !< The line's content.
   character(:), allocatable            :: line    !< The line.
   integer(I4P)                         :: p       !< The outermost frame whose first line it is, 0 if none.
   integer(I4P)                         :: k       !< Counter.
   integer(I4P)                         :: sep     !< Separation owed.

   p = 0_I4P
   do k=1, self%depth
      if (self%frames(k)%pending) then
         p = k
         exit
      endif
   enddo
   if (p > 0_I4P) then
      sep = self%frames(p)%sep
      if (sep == SEP_GLUED .and. len(content) == 0) sep = SEP_BLANK ! a marker alone cannot interrupt a paragraph
      if (sep == SEP_BLANK) call put(self, rstrip(prefixes(self, p - 1_I4P))//self%eol)
      line = prefixes(self, p - 1_I4P)
      do k=p, self%depth
         line = line//self%frames(k)%first
         self%frames(k)%pending = .false.
      enddo
   else
      line = prefixes(self, self%depth)
   endif
   if (len(content) == 0) then
      line = rstrip(line)
   else
      line = line//content
   endif
   call put(self, line//self%eol)
   endsubroutine emit

   subroutine emit_lines(self, text)
   !< Write the lines of a text (ended by line feeds, the last one optional) with `emit`.
   type(markdown_writer), intent(inout) :: self !< Writer.
   character(*),          intent(in)    :: text !< Text.
   integer(I4P)                         :: i, j !< Bounds of a line.

   i = 1_I4P
   do while (i <= len(text, kind=I4P))
      j = index(text(i:), LF) + i - 1_I4P
      if (j < i) j = len(text, kind=I4P) + 1_I4P
      call emit(self, text(i:j-1))
      i = j + 1_I4P
   enddo
   endsubroutine emit_lines

   subroutine put(self, bytes)
   !< Append bytes to the current block's buffer, grown by doubling.
   type(markdown_writer), intent(inout) :: self  !< Writer.
   character(*),          intent(in)    :: bytes !< Bytes.
   character(:), allocatable            :: grown !< Grown buffer.
   integer(I4P)                         :: n     !< Bytes.

   n = len(bytes, kind=I4P)
   if (self%used + n > len(self%buf, kind=I4P)) then
      allocate(character(max(2_I4P * len(self%buf, kind=I4P), self%used + n)) :: grown)
      grown(1:self%used) = self%buf(1:self%used)
      deallocate(self%buf)
      allocate(character(len(grown)) :: self%buf)
      self%buf(1:self%used) = grown(1:self%used)
   endif
   self%buf(self%used+1:self%used+n) = bytes
   self%used = self%used + n
   endsubroutine put

   subroutine output(self, proc, ierr, msg)
   !< Write the current block's bytes to the unit and flush it: one record per line to a formatted unit (the line
   !< feeds end the records), the bytes to an unformatted stream.
   type(markdown_writer),     intent(inout) :: self  !< Writer.
   character(*),              intent(in)    :: proc  !< The calling procedure.
   integer(I4P),              intent(out)   :: ierr  !< Status.
   character(:), allocatable, intent(out)   :: msg   !< Message.
   character(512)                           :: iomsg !< I/O message.
   integer                                  :: ios   !< I/O status.
   integer(I4P)                             :: i, j  !< Bounds of a line.

   ierr = BARUCH_OK
   msg = ''
   if (self%used == 0_I4P) return
   ios = 0
   iomsg = ''
   if (self%binary) then
      write(self%unit, iostat=ios, iomsg=iomsg) self%buf(1:self%used)
   else
      i = 1_I4P
      do while (i <= self%used .and. ios == 0)
         j = index(self%buf(i:self%used), LF) + i - 1_I4P
         if (j < i) j = self%used + 1_I4P
         write(self%unit, '(A)', iostat=ios, iomsg=iomsg) self%buf(i:j-1)
         i = j + 1_I4P
      enddo
   endif
   if (ios == 0) flush(self%unit, iostat=ios, iomsg=iomsg)
   self%used = 0_I4P
   if (ios /= 0) then
      ierr = BARUCH_ERR_IO
      msg = 'markdown_writer%'//proc//': cannot write to '//self%name//': '//trim(iomsg)
   endif
   endsubroutine output

   subroutine set_status(ierr, msg, stat, errmsg)
   !< Set the caller's status from a status and a message.
   integer(I4P),              intent(in)            :: ierr   !< Status.
   character(:), allocatable, intent(in)            :: msg    !< Message.
   integer(I4P),              intent(out), optional :: stat   !< Status.
   character(:), allocatable, intent(out), optional :: errmsg !< Message.

   if (ierr == BARUCH_OK) then
      call status_ok(stat, errmsg)
   else
      call status_error(ierr, msg, stat, errmsg)
   endif
   endsubroutine set_status

   function row_line(self, cells, raw) result(line)
   !< Return a table row: each cell trimmed, escaped (unless raw), its `|` escaped, padded to its column's width on the
   !< side its alignment asks (right aligned: on the left; centred: both sides, the odd space on the right).
   type(markdown_writer), intent(in) :: self     !< Writer.
   character(*),          intent(in) :: cells(:) !< Cells.
   logical,               intent(in) :: raw      !< The cells are Markdown.
   character(:), allocatable         :: line     !< The row.
   character(:), allocatable         :: cell     !< A cell.
   integer(I4P)                      :: k, i     !< Counters.
   integer(I4P)                      :: pad      !< Spaces to pad a cell with.

   line = '|'
   do k=1, size(cells, kind=I4P)
      if (raw) then
         cell = ends_protected(one_line(trim(adjustl(cells(k)))))
      else
         cell = text_escaped(trim(adjustl(cells(k))), .true.)
      endif
      i = 1_I4P
      do while (i <= len(cell, kind=I4P))
         if (cell(i:i) == '|') then
            if (mod(backslashes(cell, i), 2_I4P) == 0_I4P) then
               cell = cell(1:i-1)//BS//cell(i:)
               i = i + 1_I4P
            endif
         endif
         i = i + 1_I4P
      enddo
      if (len(cell, kind=I4P) < self%widths(k)) then
         pad = self%widths(k) - len(cell, kind=I4P)
         select case(self%aligns(k))
         case(GFM_ALIGN_RIGHT)
            cell = repeat(' ', pad)//cell
         case(GFM_ALIGN_CENTER)
            cell = repeat(' ', pad / 2_I4P)//cell//repeat(' ', pad - pad / 2_I4P)
         case default
            cell = cell//repeat(' ', pad)
         endselect
      endif
      line = line//' '//cell//' |'
   enddo
   endfunction row_line

   function text_escaped(text, first) result(md)
   !< Return a text escaped as a line of a paragraph (the first with `first`): `escape_markdown` at a line's start and
   !< end, then every bracket it left alone (a definition written elsewhere could make a pair a link; a lone `]` would
   !< end a link's text).
   character(*), intent(in)  :: text  !< Text.
   logical,      intent(in)  :: first !< The paragraph's first line.
   character(:), allocatable :: md    !< Markdown.
   integer(I4P)              :: i     !< Position.

   md = escape_markdown(text, line_start=.true., first_line=first, line_end=.true.)
   i = 1_I4P
   do while (i <= len(md, kind=I4P))
      if (md(i:i) == '[' .or. md(i:i) == ']') then
         if (mod(backslashes(md, i), 2_I4P) == 0_I4P) then
            md = md(1:i-1)//BS//md(i:)
            i = i + 1_I4P
         endif
      endif
      i = i + 1_I4P
   enddo
   endfunction text_escaped

   pure function backslashes(text, i) result(n)
   !< Return the number of backslashes right before position `i`.
   character(*), intent(in) :: text !< Text.
   integer(I4P), intent(in) :: i    !< Position.
   integer(I4P)             :: n    !< Backslashes.

   n = 0_I4P
   do while (i - n > 1_I4P)
      if (text(i-n-1:i-n-1) /= BS) exit
      n = n + 1_I4P
   enddo
   endfunction backslashes

   function delimited(text, raw, n) result(md)
   !< Return a text between `n` emphasis delimiters, `*` (`_` when the text starts or ends with `*`).
   character(*), intent(in)  :: text !< Text.
   logical,      intent(in)  :: raw  !< The text is Markdown.
   integer(I4P), intent(in)  :: n    !< Delimiters: 1 emphasis, 2 strong.
   character(:), allocatable :: md   !< Markdown.
   character(:), allocatable :: t    !< Text.
   character                 :: c    !< Delimiter.

   md = ''
   if (len(text) == 0) return
   if (raw) then
      t = text
   else
      t = text_escaped(text, .true.)
   endif
   c = '*'
   if (t(1:1) == '*' .or. t(len(t):len(t)) == '*') c = '_'
   md = repeat(c, n)//t//repeat(c, n)
   endfunction delimited

   pure function ends_protected(line) result(md)
   !< Return a raw line with the white space at its ends written as references (the parser would strip it, or read
   !< two trailing spaces as a hard break, four leading ones as a code block).
   character(*), intent(in)  :: line !< Line.
   character(:), allocatable :: md   !< Result.
   integer                   :: i, j !< Bounds of the line within its white space.
   integer                   :: k    !< Position.

   i = verify(line, ' '//achar(9))
   if (i == 0) then
      md = ''
      do k=1, len(line)
         md = md//ref(line(k:k))
      enddo
      return
   endif
   j = verify(line, ' '//achar(9), back=.true.)
   md = ''
   do k=1, i-1
      md = md//ref(line(k:k))
   enddo
   md = md//line(i:j)
   do k=j+1, len(line)
      md = md//ref(line(k:k))
   enddo

   contains
      pure function ref(c) result(r)
      !< Return a space or a tab as a numeric character reference.
      character, intent(in)     :: c !< Character.
      character(:), allocatable :: r !< Reference.

      if (c == ' ') then
         r = '&#32;'
      else
         r = '&#9;'
      endif
      endfunction ref
   endfunction ends_protected

   pure function is_raw(raw) result(r)
   !< Return the value of an optional `raw` (default false).
   logical, intent(in), optional :: raw !< Raw.
   logical                       :: r   !< Result.

   r = .false.
   if (present(raw)) r = raw
   endfunction is_raw

   pure function one_line(text) result(line)
   !< Return a text with its line feeds and carriage returns made spaces.
   character(*), intent(in)  :: text !< Text.
   character(:), allocatable :: line !< Result.
   integer                   :: k    !< Position.

   line = text
   do k=1, len(line)
      if (line(k:k) == LF .or. line(k:k) == CR) line(k:k) = ' '
   enddo
   endfunction one_line

   pure function rstrip(text) result(s)
   !< Return a text without its trailing spaces and tabs.
   character(*), intent(in)  :: text !< Text.
   character(:), allocatable :: s    !< Result.
   integer                   :: k    !< Position.

   k = len(text)
   do while (k > 0)
      if (text(k:k) /= ' ' .and. text(k:k) /= achar(9)) exit
      k = k - 1
   enddo
   s = text(1:k)
   endfunction rstrip

   pure function istr(i) result(s)
   !< Return an integer as text.
   integer(I4P), intent(in)  :: i   !< Integer.
   character(:), allocatable :: s   !< Text.
   character(24)             :: buf !< Buffer.

   write(buf, '(I0)') i
   s = trim(buf)
   endfunction istr
endmodule baruch_stream
