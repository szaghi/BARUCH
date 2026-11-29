!< BARUCH benchmark: an extension that claims nothing, to measure the cost of the hook dispatch alone (plan #5 step 2.4).
module baruch_bench_noop
!< BARUCH benchmark: an extension that claims nothing, to measure the cost of the hook dispatch alone (plan #5 step 2.4).
!<
!< A test-only extension of the benchmark driver (`baruch_bench --extension noop`), never part of the library: every
!< hook of `markdown_extension` is overridden and answers "not mine" (no block opened, continued or closed, no inline
!< parsed, no delimiter matched, no node edited or written), so that a parse or a rendering with it registered produces
!< the same tree and the same HTML as with no extension, and the difference of their instructions is what the
!< interface costs: the parser offering every line to `block_start`, every trigger byte to `inline_start`, the
!< renderer every event to `write_html`, the writer every node to `write_markdown`. It declares the trigger bytes `|`,
!< `$` and `~` (those of the GFM table, the VitePress math and the strikethrough), so that `inline_start` is called
!< where a real extension's would be; no delimiter character and no kind.
use penf,            only : I4P
use baruch,          only : markdown_document, markdown_extension, BLOCK_UNMATCHED, CONTENT_NONE
implicit none
private
public :: noop_extension

character(*), parameter :: NOOP_TRIGGERS = '|$~' !< Trigger bytes declared.

type, extends(markdown_extension) :: noop_extension
   !< An extension whose every hook answers "not mine": `name()` is "noop".
   contains
      procedure, pass(self) :: name                   => noop_name
      procedure, pass(self) :: register_kinds         => noop_register_kinds
      procedure, pass(self) :: block_start            => noop_block_start
      procedure, pass(self) :: block_start_after_core => noop_block_start_after_core
      procedure, pass(self) :: block_continue         => noop_block_continue
      procedure, pass(self) :: block_close            => noop_block_close
      procedure, pass(self) :: block_content          => noop_block_content
      procedure, pass(self) :: can_contain            => noop_can_contain
      procedure, pass(self) :: contains_inlines       => noop_contains_inlines
      procedure, pass(self) :: inline_triggers        => noop_inline_triggers
      procedure, pass(self) :: inline_start           => noop_inline_start
      procedure, pass(self) :: delimiter_chars        => noop_delimiter_chars
      procedure, pass(self) :: delimiter_run          => noop_delimiter_run
      procedure, pass(self) :: delimiter_match        => noop_delimiter_match
      procedure, pass(self) :: post_process           => noop_post_process
      procedure, pass(self) :: write_html             => noop_write_html
      procedure, pass(self) :: write_markdown         => noop_write_markdown
      procedure, pass(self) :: interrupts_paragraph   => noop_interrupts_paragraph
      procedure, pass(self) :: walk_event             => noop_walk_event
endtype noop_extension

contains
   function noop_name(self) result(name)
   !< Return "noop".
   class(noop_extension), intent(in) :: self !< Extension.
   character(:), allocatable         :: name !< Name.

   name = 'noop'
   endfunction noop_name

   subroutine noop_register_kinds(self, doc, stat, errmsg)
   !< Register no kind.
   class(noop_extension),     intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.

   associate(unused => [doc%root(), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_register_kinds

   subroutine noop_block_start(self, doc, line, line_number, offset, column, indent, container, paragraph, &
                               paragraph_first, paragraph_last, node, consumed, paragraph_taken, stat, errmsg)
   !< Open no block: not mine.
   class(noop_extension),     intent(in)    :: self               !< Extension.
   type(markdown_document),   intent(inout) :: doc                !< Document.
   character(*),              intent(in)    :: line               !< The line, its ending excluded.
   integer(I4P),              intent(in)    :: line_number        !< Its number in the source.
   integer(I4P),              intent(in)    :: offset             !< First byte of `line` not consumed.
   integer(I4P),              intent(in)    :: column             !< Column of `line(offset:)`.
   integer(I4P),              intent(in)    :: indent             !< Columns of white space from `offset`.
   integer(I4P),              intent(in)    :: container          !< Block the new block opens in.
   integer(I4P),              intent(in)    :: paragraph          !< Open paragraph in it, 0 if none.
   integer(I4P),              intent(in)    :: paragraph_first(:) !< First byte of each paragraph line's content.
   integer(I4P),              intent(in)    :: paragraph_last(:)  !< Last byte of each.
   integer(I4P),              intent(out)   :: node               !< New block, 0: not mine.
   integer(I4P),              intent(out)   :: consumed           !< Bytes of `line(offset:)` its marker takes.
   integer(I4P),              intent(out)   :: paragraph_taken    !< Last lines of the paragraph it takes.
   integer(I4P),              intent(inout) :: stat               !< Status.
   character(:), allocatable, intent(inout) :: errmsg             !< Message.

   node = 0_I4P
   consumed = 0_I4P
   paragraph_taken = 0_I4P
   associate(unused => [doc%root(), len(line, kind=I4P), line_number, offset, column, indent, container, paragraph, &
                        size(paragraph_first, kind=I4P), size(paragraph_last, kind=I4P), stat,                      &
                        merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_block_start

   function noop_block_start_after_core(self) result(after)
   !< Tried before the core's block starts, as the default.
   class(noop_extension), intent(in) :: self  !< Extension.
   logical                           :: after !< Tried after the core's.

   after = .false.
   endfunction noop_block_start_after_core

   subroutine noop_block_continue(self, doc, node, line, line_number, offset, column, indent, match, consumed, stat, &
                                  errmsg)
   !< Continue no block (it never opens one).
   class(noop_extension),     intent(in)    :: self        !< Extension.
   type(markdown_document),   intent(inout) :: doc         !< Document.
   integer(I4P),              intent(in)    :: node        !< The open block.
   character(*),              intent(in)    :: line        !< The line, its ending excluded.
   integer(I4P),              intent(in)    :: line_number !< Its number in the source.
   integer(I4P),              intent(in)    :: offset      !< First byte of `line` not consumed.
   integer(I4P),              intent(in)    :: column      !< Column of `line(offset:)`.
   integer(I4P),              intent(in)    :: indent      !< Columns of white space from `offset`.
   integer(I4P),              intent(out)   :: match       !< `BLOCK_UNMATCHED`.
   integer(I4P),              intent(out)   :: consumed    !< Bytes of `line(offset:)` its marker takes.
   integer(I4P),              intent(inout) :: stat        !< Status.
   character(:), allocatable, intent(inout) :: errmsg      !< Message.

   match = BLOCK_UNMATCHED
   consumed = 0_I4P
   associate(unused => [doc%root(), node, len(line, kind=I4P), line_number, offset, column, indent, stat, &
                        merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_block_continue

   subroutine noop_block_close(self, doc, node, lines_first, lines_last, stat, errmsg)
   !< Close no block.
   class(noop_extension),     intent(in)    :: self           !< Extension.
   type(markdown_document),   intent(inout) :: doc            !< Document.
   integer(I4P),              intent(in)    :: node           !< The block.
   integer(I4P),              intent(in)    :: lines_first(:) !< First byte of each content line.
   integer(I4P),              intent(in)    :: lines_last(:)  !< Last byte of each.
   integer(I4P),              intent(inout) :: stat           !< Status.
   character(:), allocatable, intent(inout) :: errmsg         !< Message.

   associate(unused => [doc%root(), node, size(lines_first, kind=I4P), size(lines_last, kind=I4P), stat, &
                        merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_block_close

   function noop_block_content(self, kind) result(content)
   !< No content (it has no kind).
   class(noop_extension), intent(in) :: self    !< Extension.
   integer(I4P),          intent(in) :: kind    !< A kind.
   integer(I4P)                      :: content !< `CONTENT_NONE`.

   content = CONTENT_NONE
   associate(unused => kind)
   endassociate
   endfunction noop_block_content

   function noop_can_contain(self, kind, child_kind) result(can)
   !< Anything, as the default.
   class(noop_extension), intent(in) :: self       !< Extension.
   integer(I4P),          intent(in) :: kind       !< A kind.
   integer(I4P),          intent(in) :: child_kind !< Kind of the block to open in it.
   logical                           :: can        !< Result.

   can = .true.
   associate(unused => [kind, child_kind])
   endassociate
   endfunction noop_can_contain

   function noop_contains_inlines(self, kind) result(inlines)
   !< No inline content.
   class(noop_extension), intent(in) :: self    !< Extension.
   integer(I4P),          intent(in) :: kind    !< A kind.
   logical                           :: inlines !< Result.

   inlines = .false.
   associate(unused => kind)
   endassociate
   endfunction noop_contains_inlines

   function noop_inline_triggers(self) result(chars)
   !< `|`, `$` and `~`.
   class(noop_extension), intent(in) :: self  !< Extension.
   character(:), allocatable         :: chars !< Trigger bytes.

   chars = NOOP_TRIGGERS
   endfunction noop_inline_triggers

   subroutine noop_inline_start(self, doc, text, offset, node, consumed, stat, errmsg)
   !< Parse no inline: not mine.
   class(noop_extension),     intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(inout) :: doc      !< Document.
   character(*),              intent(in)    :: text     !< The subject.
   integer(I4P),              intent(in)    :: offset   !< Position of the trigger byte.
   integer(I4P),              intent(out)   :: node     !< New inline node, 0: not mine.
   integer(I4P),              intent(out)   :: consumed !< Bytes of `text(offset:)` it takes.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.

   node = 0_I4P
   consumed = 0_I4P
   associate(unused => [doc%root(), len(text, kind=I4P), offset, stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_inline_start

   function noop_delimiter_chars(self) result(chars)
   !< No delimiter character.
   class(noop_extension), intent(in) :: self  !< Extension.
   character(:), allocatable         :: chars !< Delimiter characters.

   chars = ''
   endfunction noop_delimiter_chars

   subroutine noop_delimiter_run(self, doc, text, first, length, left_flanking, right_flanking, before_punct, &
                                 after_punct, can_open, can_close)
   !< CommonMark's rule, as the default (never called: no delimiter character).
   class(noop_extension),   intent(in)  :: self           !< Extension.
   type(markdown_document), intent(in)  :: doc            !< Document.
   character(*),            intent(in)  :: text           !< The subject.
   integer(I4P),            intent(in)  :: first          !< First byte of the run.
   integer(I4P),            intent(in)  :: length         !< Its characters.
   logical,                 intent(in)  :: left_flanking  !< The run is left-flanking.
   logical,                 intent(in)  :: right_flanking !< The run is right-flanking.
   logical,                 intent(in)  :: before_punct   !< Punctuation before it.
   logical,                 intent(in)  :: after_punct    !< Punctuation after it.
   logical,                 intent(out) :: can_open       !< It can open.
   logical,                 intent(out) :: can_close      !< It can close.

   can_open = left_flanking
   can_close = right_flanking
   associate(unused => [doc%root(), len(text, kind=I4P), first, length, merge(1_I4P, 0_I4P, before_punct), &
                        merge(1_I4P, 0_I4P, after_punct)])
   endassociate
   endsubroutine noop_delimiter_run

   subroutine noop_delimiter_match(self, doc, delimiter, opener_length, closer_length, opener_original, &
                                   closer_original, opener_can_close, closer_can_open, used, node, stat, errmsg)
   !< Match nothing.
   class(noop_extension),     intent(in)    :: self             !< Extension.
   type(markdown_document),   intent(inout) :: doc              !< Document.
   character,                 intent(in)    :: delimiter        !< Delimiter character.
   integer(I4P),              intent(in)    :: opener_length    !< Characters left in the opener run.
   integer(I4P),              intent(in)    :: closer_length    !< Characters left in the closer run.
   integer(I4P),              intent(in)    :: opener_original  !< Characters of the opener run as read.
   integer(I4P),              intent(in)    :: closer_original  !< Characters of the closer run as read.
   logical,                   intent(in)    :: opener_can_close !< The opener run can also close.
   logical,                   intent(in)    :: closer_can_open  !< The closer run can also open.
   integer(I4P),              intent(out)   :: used             !< Characters taken from each run, 0: no match.
   integer(I4P),              intent(out)   :: node             !< New inline node, 0 if none.
   integer(I4P),              intent(inout) :: stat             !< Status.
   character(:), allocatable, intent(inout) :: errmsg           !< Message.

   used = 0_I4P
   node = 0_I4P
   associate(unused => [doc%root(), iachar(delimiter, kind=I4P), opener_length, closer_length, opener_original, &
                        closer_original, merge(1_I4P, 0_I4P, opener_can_close), merge(1_I4P, 0_I4P, closer_can_open), &
                        stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_delimiter_match

   subroutine noop_post_process(self, doc, stat, errmsg)
   !< Edit nothing.
   class(noop_extension),     intent(in)    :: self   !< Extension.
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.

   associate(unused => [doc%root(), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_post_process

   subroutine noop_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< Write no node: not mine.
   class(noop_extension),     intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering the node (else leaving it).
   character(:), allocatable, intent(out)   :: html     !< HTML written for this event.
   logical,                   intent(out)   :: handled  !< False: not mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.

   html = ''
   handled = .false.
   associate(unused => [doc%root(), node, merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_write_html

   subroutine noop_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< Write no node: not mine.
   class(noop_extension),     intent(in)    :: self     !< Extension.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   integer(I4P),              intent(in)    :: node     !< Node.
   logical,                   intent(in)    :: entering !< Entering the node (else leaving it).
   character(:), allocatable, intent(out)   :: markdown !< Markdown written for this event.
   logical,                   intent(out)   :: handled  !< False: not mine.
   integer(I4P),              intent(inout) :: stat     !< Status.
   character(:), allocatable, intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = .false.
   associate(unused => [doc%root(), node, merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine noop_write_markdown

   function noop_interrupts_paragraph(self, kind) result(interrupts)
   !< Interrupts nothing.
   class(noop_extension), intent(in) :: self       !< Extension.
   integer(I4P),          intent(in) :: kind       !< A kind.
   logical                           :: interrupts !< Result.

   interrupts = .false.
   associate(unused => kind)
   endassociate
   endfunction noop_interrupts_paragraph

   subroutine noop_walk_event(self, doc, node, entering, event, handled)
   !< Report no event: not mine.
   class(noop_extension),   intent(in)  :: self     !< Extension.
   type(markdown_document), intent(in)  :: doc      !< Document.
   integer(I4P),            intent(in)  :: node     !< Node.
   logical,                 intent(in)  :: entering !< Entering the node (else leaving it).
   integer(I4P),            intent(out) :: event    !< Event reported.
   logical,                 intent(out) :: handled  !< False: not mine.

   event = 0_I4P
   handled = .false.
   associate(unused => [doc%root(), node, merge(1_I4P, 0_I4P, entering)])
   endassociate
   endsubroutine noop_walk_event
endmodule baruch_bench_noop
