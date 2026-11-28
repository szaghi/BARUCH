!< BARUCH, GFM strikethrough: an extension written through the public interface only (plan step 5.2).
module baruch_ext_strikethrough
!< BARUCH, GFM strikethrough: an extension written through the public interface only (plan step 5.2).
!<
!< The GFM spec 0.29-gfm, section "Strikethrough (extension)", as cmark-gfm 0.29.0.gfm.14 reads it
!< (`extensions/strikethrough.c` and its `process_emphasis`): `~` is a delimiter character (`delimiter_chars`), its runs
!< read by the core's delimiter algorithm on the extension's behalf.
!<
!< - a run of one or two `~` can open when it is left-flanking and close when it is right-flanking (the flanking of
!<   `*`); a run of three or more is text;
!< - a closer pairs with the nearest opener below it that cmark-gfm's rule of 3 allows (when either run can both open
!<   and close, the sum of their lengths must not be a multiple of 3 unless both are), and only with an opener of its
!<   own length: the content between them goes into a `strikethrough` node (`NODE_GFM_STRIKETHROUGH`, inline).
!<
!< cmark-gfm differs on an opener of another length that the rule of 3 allows: it drops both runs as text and stops,
!< where the extension interface goes on to the openers below (`~a ~~b~`: cmark-gfm leaves it text, BARUCH strikes
!< `a ~~b`); see the reference page "GFM".
!<
!< HTML: `<del>`; walk: a span. Written back between `~~`, or between `~` when the source wrote the node so (its span),
!< `~` in text escaped (`\~`: a delimiter character of an enabled extension).
use penf,             only : I4P
use baruch_document,  only : markdown_document
use baruch_extension, only : markdown_extension
use baruch_status,    only : BARUCH_OK
implicit none
private
public :: gfm_strikethrough_extension
public :: NODE_GFM_STRIKETHROUGH

integer(I4P), parameter :: NODE_GFM_STRIKETHROUGH = 1110_I4P !< A strikethrough (inline), holding its content.

type, extends(markdown_extension) :: gfm_strikethrough_extension
   !< GFM strikethrough: `name()` is "strikethrough".
   contains
      procedure, pass(self) :: name            => strike_name
      procedure, pass(self) :: register_kinds  => strike_register_kinds
      procedure, pass(self) :: delimiter_chars => strike_delimiter_chars
      procedure, pass(self) :: delimiter_run   => strike_delimiter_run
      procedure, pass(self) :: delimiter_match => strike_delimiter_match
      procedure, pass(self) :: write_html      => strike_write_html
      procedure, pass(self) :: write_markdown  => strike_write_markdown
endtype gfm_strikethrough_extension

contains
   function strike_name(self) result(name)
   !< Return "strikethrough".
   class(gfm_strikethrough_extension), intent(in) :: self !< Extension.
   character(:), allocatable                      :: name !< Name.

   name = 'strikethrough'
   endfunction strike_name

   subroutine strike_register_kinds(self, doc, stat, errmsg)
   !< Register `strikethrough`, an inline kind.
   class(gfm_strikethrough_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),            intent(inout) :: doc    !< Document.
   integer(I4P),                       intent(inout) :: stat   !< Status.
   character(:), allocatable,          intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_GFM_STRIKETHROUGH, 'strikethrough', inline=.true., stat=stat, errmsg=errmsg)
   endsubroutine strike_register_kinds

   function strike_delimiter_chars(self) result(chars)
   !< `~`.
   class(gfm_strikethrough_extension), intent(in) :: self  !< Extension.
   character(:), allocatable                      :: chars !< Delimiter characters.

   chars = '~'
   endfunction strike_delimiter_chars

   subroutine strike_delimiter_run(self, doc, text, first, length, left_flanking, right_flanking, before_punct, &
                                   after_punct, can_open, can_close)
   !< A run of one or two `~` opens and closes as `*` does; three or more are text.
   class(gfm_strikethrough_extension), intent(in)  :: self           !< Extension.
   type(markdown_document),            intent(in)  :: doc            !< Document.
   character(*),                       intent(in)  :: text           !< Subject.
   integer(I4P),                       intent(in)  :: first          !< First byte of the run.
   integer(I4P),                       intent(in)  :: length         !< Its characters.
   logical,                            intent(in)  :: left_flanking  !< Left-flanking.
   logical,                            intent(in)  :: right_flanking !< Right-flanking.
   logical,                            intent(in)  :: before_punct   !< Punctuation before.
   logical,                            intent(in)  :: after_punct    !< Punctuation after.
   logical,                            intent(out) :: can_open       !< It can open.
   logical,                            intent(out) :: can_close      !< It can close.

   can_open = length <= 2_I4P .and. left_flanking
   can_close = length <= 2_I4P .and. right_flanking
   associate(unused => [doc%root(), len(text, kind=I4P), first, merge(1_I4P, 0_I4P, before_punct), &
                        merge(1_I4P, 0_I4P, after_punct)])
   endassociate
   endsubroutine strike_delimiter_run

   subroutine strike_delimiter_match(self, doc, delimiter, opener_length, closer_length, opener_original, &
                                     closer_original, opener_can_close, closer_can_open, used, node, stat, errmsg)
   !< Pair runs of one length, the rule of 3 allowing (cmark-gfm applies it to `~` as to `*`).
   class(gfm_strikethrough_extension), intent(in)    :: self             !< Extension.
   type(markdown_document),            intent(inout) :: doc              !< Document.
   character,                          intent(in)    :: delimiter        !< Delimiter character.
   integer(I4P),                       intent(in)    :: opener_length    !< Characters left in the opener.
   integer(I4P),                       intent(in)    :: closer_length    !< Characters left in the closer.
   integer(I4P),                       intent(in)    :: opener_original  !< The opener's characters as read.
   integer(I4P),                       intent(in)    :: closer_original  !< The closer's characters as read.
   logical,                            intent(in)    :: opener_can_close !< The opener can also close.
   logical,                            intent(in)    :: closer_can_open  !< The closer can also open.
   integer(I4P),                       intent(out)   :: used             !< Characters used, 0: no match.
   integer(I4P),                       intent(out)   :: node             !< New strikethrough.
   integer(I4P),                       intent(inout) :: stat             !< Status.
   character(:), allocatable,          intent(inout) :: errmsg           !< Message.

   used = 0_I4P
   node = 0_I4P
   if (delimiter /= '~') return
   if ((closer_can_open .or. opener_can_close) .and. mod(closer_original, 3_I4P) /= 0_I4P .and. &
       mod(opener_original + closer_original, 3_I4P) == 0_I4P) return ! the rule of 3
   if (opener_length /= closer_length) return
   node = doc%new_node(NODE_GFM_STRIKETHROUGH, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) then
      node = 0_I4P
      return
   endif
   used = closer_length
   endsubroutine strike_delimiter_match

   subroutine strike_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< `<del>` around the content.
   class(gfm_strikethrough_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),            intent(in)    :: doc      !< Document.
   integer(I4P),                       intent(in)    :: node     !< Node.
   logical,                            intent(in)    :: entering !< Entering.
   character(:), allocatable,          intent(out)   :: html     !< HTML.
   logical,                            intent(out)   :: handled  !< Mine.
   integer(I4P),                       intent(inout) :: stat     !< Status.
   character(:), allocatable,          intent(inout) :: errmsg   !< Message.

   html = ''
   handled = doc%node_kind(node) == NODE_GFM_STRIKETHROUGH
   if (handled) then
      if (entering) then
         html = '<del>'
      else
         html = '</del>'
      endif
   endif
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine strike_write_html

   subroutine strike_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< `~~` around the content, or `~` when the source wrote the node with single tildes.
   class(gfm_strikethrough_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),            intent(in)    :: doc      !< Document.
   integer(I4P),                       intent(in)    :: node     !< Node.
   logical,                            intent(in)    :: entering !< Entering.
   character(:), allocatable,          intent(out)   :: markdown !< Markdown.
   logical,                            intent(out)   :: handled  !< Mine.
   integer(I4P),                       intent(inout) :: stat     !< Status.
   character(:), allocatable,          intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = doc%node_kind(node) == NODE_GFM_STRIKETHROUGH
   if (handled) markdown = repeat('~', source_tildes(doc, node))
   associate(unused => [merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine strike_write_markdown

   function source_tildes(doc, node) result(n)
   !< The tildes the source wrote a strikethrough with: 1 when its span starts with exactly one `~` and ends with
   !< exactly one, else 2 (the canonical `~~`, and a node with no span).
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Strikethrough.
   integer(I4P)                        :: n    !< Tildes.
   integer(I4P)                        :: a, b !< Span.

   n = 2_I4P
   a = doc%span_first(node)
   b = doc%span_last(node)
   if (a < 1_I4P .or. b < a + 2_I4P .or. b > doc%source_length()) return
   if (doc%source_slice(a, a) /= '~' .or. doc%source_slice(b, b) /= '~') return
   if (doc%source_slice(a + 1_I4P, a + 1_I4P) == '~' .or. doc%source_slice(b - 1_I4P, b - 1_I4P) == '~') return
   n = 1_I4P
   endfunction source_tildes
endmodule baruch_ext_strikethrough
