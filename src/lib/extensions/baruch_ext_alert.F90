!< BARUCH, GitHub alerts: an extension written through the public interface only (plan step 5.5).
module baruch_ext_alert
!< BARUCH, GitHub alerts: an extension written through the public interface only (plan step 5.5).
!<
!< GitHub's documented syntax ("Basic writing and formatting syntax", Alerts; no formal spec exists): a block quote
!< whose first line is `[!NOTE]`, `[!TIP]`, `[!IMPORTANT]`, `[!WARNING]` or `[!CAUTION]` alone, followed by the alert's
!< content in the same block quote. "Alerts cannot be nested within other elements": only a block quote of the
!< document's own (not in a list, a quote or another container) is one. The kind is read in any case (`[!note]`); a
!< marker with text after it on its line, a marker not on the first line, an escaped one, an unknown kind or a marker
!< with no content after it leave a block quote.
!<
!< Found by the post-process hook, once the document is parsed: the block quote's first paragraph starts with the
!< marker's text (written so in the source, through the spans) and a line break; the marker and the line break leave
!< the paragraph (a paragraph left empty goes), and an `alert` block (`NODE_GFM_ALERT`, `SLOT_GFM_ALERT_TYPE` one of
!< `GFM_ALERT_*`) takes the block quote's place and its children.
!<
!< HTML: GitHub's, without its icon: `<div class="markdown-alert markdown-alert-note">`, then
!< `<p class="markdown-alert-title">Note</p>`, then the content. The walk reports a block. Written back as a block
!< quote: `> [!NOTE]` (the kind as the source wrote it, read through the span), then the content behind `> `, after
!< an empty `>` line when the content does not start with a paragraph (a block that could not follow the marker's
!< line directly). A block quote's first text that would read as a marker (its source escaped it) is written escaped.
use penf,               only : I4P
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension, CONTENT_BLOCKS
use baruch_kinds_nodes, only : NODE_DOCUMENT, NODE_BLOCK_QUOTE, NODE_PARAGRAPH, NODE_TEXT, NODE_SOFTBREAK, &
                               NODE_LINEBREAK
use baruch_writer,      only : escape_markdown
use baruch_status,      only : BARUCH_OK
implicit none
private
public :: gfm_alert_extension
public :: NODE_GFM_ALERT, SLOT_GFM_ALERT_TYPE
public :: GFM_ALERT_NOTE, GFM_ALERT_TIP, GFM_ALERT_IMPORTANT, GFM_ALERT_WARNING, GFM_ALERT_CAUTION

integer(I4P), parameter :: NODE_GFM_ALERT      = 1130_I4P !< An alert (block, a container).
integer(I4P), parameter :: SLOT_GFM_ALERT_TYPE = 1_I4P    !< Its integer slot: `GFM_ALERT_*`.
integer(I4P), parameter :: GFM_ALERT_NOTE      = 1_I4P    !< `[!NOTE]`.
integer(I4P), parameter :: GFM_ALERT_TIP       = 2_I4P    !< `[!TIP]`.
integer(I4P), parameter :: GFM_ALERT_IMPORTANT = 3_I4P    !< `[!IMPORTANT]`.
integer(I4P), parameter :: GFM_ALERT_WARNING   = 4_I4P    !< `[!WARNING]`.
integer(I4P), parameter :: GFM_ALERT_CAUTION   = 5_I4P    !< `[!CAUTION]`.
character(*), parameter :: KINDS(5) = ['NOTE     ', 'TIP      ', 'IMPORTANT', 'WARNING  ', 'CAUTION  '] !< Markers.
character(*), parameter :: TITLES(5) = ['Note     ', 'Tip      ', 'Important', 'Warning  ', 'Caution  '] !< Titles.
character,    parameter :: LF = achar(10) !< Line feed.
character,    parameter :: BSLASH = achar(92) !< Backslash.

type, extends(markdown_extension) :: gfm_alert_extension
   !< GitHub alerts: `name()` is "alert".
   contains
      procedure, pass(self) :: name           => alert_name
      procedure, pass(self) :: register_kinds => alert_register_kinds
      procedure, pass(self) :: block_content  => alert_block_content
      procedure, pass(self) :: post_process   => alert_post_process
      procedure, pass(self) :: write_html     => alert_write_html
      procedure, pass(self) :: write_markdown => alert_write_markdown
endtype gfm_alert_extension

contains
   function alert_name(self) result(name)
   !< Return "alert".
   class(gfm_alert_extension), intent(in) :: self !< Extension.
   character(:), allocatable              :: name !< Name.

   name = 'alert'
   endfunction alert_name

   subroutine alert_register_kinds(self, doc, stat, errmsg)
   !< Register `alert`, a block kind.
   class(gfm_alert_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.

   call doc%register_kind(NODE_GFM_ALERT, 'alert', inline=.false., stat=stat, errmsg=errmsg)
   endsubroutine alert_register_kinds

   function alert_block_content(self, kind) result(content)
   !< An alert holds blocks (it is never opened by the block parser: `post_process` makes it).
   class(gfm_alert_extension), intent(in) :: self    !< Extension.
   integer(I4P),               intent(in) :: kind    !< Kind.
   integer(I4P)                           :: content !< Content.

   content = CONTENT_BLOCKS
   associate(unused => kind)
   endassociate
   endfunction alert_block_content

   subroutine alert_post_process(self, doc, stat, errmsg)
   !< Turn the document's own block quotes that start with an alert marker into alerts.
   class(gfm_alert_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),    intent(inout) :: doc    !< Document.
   integer(I4P),               intent(inout) :: stat   !< Status.
   character(:), allocatable,  intent(inout) :: errmsg !< Message.
   integer(I4P)                              :: quote  !< A block quote.
   integer(I4P)                              :: next   !< The block after it.
   integer(I4P)                              :: para   !< Its first paragraph.
   integer(I4P)                              :: text   !< The marker's text.
   integer(I4P)                              :: brk    !< The line break after it.
   integer(I4P)                              :: kind   !< Alert type.
   integer(I4P)                              :: alert  !< New alert.
   integer(I4P)                              :: c, nc  !< A child and the next.

   quote = doc%first_child(doc%root())
   do while (quote /= 0_I4P)
      next = doc%next_sibling(quote)
      kind = alert_kind(doc, quote, para, text, brk)
      if (kind > 0_I4P) then
         alert = doc%new_node(NODE_GFM_ALERT, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         call doc%set_int_slot(alert, SLOT_GFM_ALERT_TYPE, kind)
         call doc%set_span(alert, doc%span_first(quote), doc%span_last(quote))
         call doc%insert_before(quote, alert, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         call doc%unlink(text, stat=stat, errmsg=errmsg) ! the marker's line leaves the paragraph
         if (stat == BARUCH_OK .and. brk /= 0_I4P) call doc%unlink(brk, stat=stat, errmsg=errmsg)
         if (stat == BARUCH_OK .and. doc%first_child(para) == 0_I4P) call doc%unlink(para, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
         c = doc%first_child(quote)
         do while (c /= 0_I4P)
            nc = doc%next_sibling(c)
            call doc%append_child(alert, c, stat=stat, errmsg=errmsg)
            if (stat /= BARUCH_OK) return
            c = nc
         enddo
         call doc%unlink(quote, stat=stat, errmsg=errmsg)
         if (stat /= BARUCH_OK) return
      endif
      quote = next
   enddo
   endsubroutine alert_post_process

   subroutine alert_write_html(self, doc, node, entering, html, handled, stat, errmsg)
   !< An alert as GitHub writes it, without the icon.
   class(gfm_alert_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: html     !< HTML.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.
   integer(I4P)                              :: kind     !< Alert type.

   html = ''
   handled = doc%node_kind(node) == NODE_GFM_ALERT
   if (.not. handled) return
   if (entering) then
      kind = max(1_I4P, min(5_I4P, doc%int_slot(node, SLOT_GFM_ALERT_TYPE)))
      html = '<div class="markdown-alert markdown-alert-'//lower(trim(KINDS(kind)))//'">'//LF// &
             '<p class="markdown-alert-title">'//trim(TITLES(kind))//'</p>'//LF
   else
      html = '</div>'//LF
   endif
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine alert_write_html

   subroutine alert_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< An alert as a block quote: its marker line, then its content behind `> ` (after an empty `>` line when the content
   !< does not start with a paragraph).
   class(gfm_alert_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),    intent(in)    :: doc      !< Document.
   integer(I4P),               intent(in)    :: node     !< Node.
   logical,                    intent(in)    :: entering !< Entering.
   character(:), allocatable,  intent(out)   :: markdown !< Markdown.
   logical,                    intent(out)   :: handled  !< Mine.
   integer(I4P),               intent(inout) :: stat     !< Status.
   character(:), allocatable,  intent(inout) :: errmsg   !< Message.
   character(:), allocatable                 :: literal  !< A text's literal.

   markdown = ''
   if (doc%node_kind(node) == NODE_TEXT) then ! a quote's text that would read as a marker: escaped
      handled = is_marker_text(doc, node)
      if (handled .and. entering) then
         literal = doc%literal(node)
         markdown = BSLASH//'['//escape_markdown(literal(2:))
      endif
      return
   endif
   handled = doc%node_kind(node) == NODE_GFM_ALERT
   if (.not. (handled .and. entering)) return
   markdown = '> [!'//marker_as_written(doc, node)//']'//LF
   if (doc%first_child(node) /= 0_I4P) then
      if (doc%node_kind(doc%first_child(node)) /= NODE_PARAGRAPH) markdown = markdown//'>'//LF
   endif
   markdown = markdown//'> '
   associate(unused => [stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine alert_write_markdown

   ! private
   function is_marker_text(doc, text) result(is)
   !< True if a text is the first inline of the first paragraph of a block quote of the document's own and its literal
   !< is an alert's marker (`[!` a type `]`): written so, it would read back as an alert's marker.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: text !< Text node.
   logical                             :: is   !< Result.
   integer(I4P)                        :: para !< Its paragraph.
   character(:), allocatable           :: s    !< Its literal.
   integer                             :: k    !< Type.
   integer                             :: b    !< Its `]`.

   is = .false.
   para = doc%parent(text)
   if (para == 0_I4P .or. doc%prev_sibling(text) /= 0_I4P) return
   if (doc%node_kind(para) /= NODE_PARAGRAPH .or. doc%prev_sibling(para) /= 0_I4P) return
   if (doc%node_kind(doc%parent(para)) /= NODE_BLOCK_QUOTE) return
   if (doc%node_kind(doc%parent(doc%parent(para))) /= NODE_DOCUMENT) return
   s = doc%literal(text)
   if (len(s) < 5) return
   if (s(1:2) /= '[!') return
   b = index(s, ']')
   if (b < 4 .or. b /= len(s)) return ! the marker alone in its text, as an alert's
   do k=1, 5
      if (upper(s(3:b-1)) == trim(KINDS(k))) is = .true.
   enddo
   endfunction is_marker_text

   function alert_kind(doc, quote, para, text, brk) result(kind)
   !< The type of alert a block quote of the document starts with (0: none), its first paragraph, the marker's text and
   !< the line break after it (0 when the marker is the paragraph's whole content).
   type(markdown_document), intent(in)  :: doc   !< Document.
   integer(I4P),            intent(in)  :: quote !< A block of the document.
   integer(I4P),            intent(out) :: para  !< Its first paragraph.
   integer(I4P),            intent(out) :: text  !< The marker's text.
   integer(I4P),            intent(out) :: brk   !< The line break after the marker, 0 if none.
   integer(I4P)                         :: kind  !< `GFM_ALERT_*`, 0 if none.
   character(:), allocatable            :: s     !< The marker's literal.
   integer(I4P)                         :: k     !< Type.

   kind = 0_I4P
   para = 0_I4P
   text = 0_I4P
   brk = 0_I4P
   if (doc%node_kind(quote) /= NODE_BLOCK_QUOTE) return
   if (doc%node_kind(doc%parent(quote)) /= NODE_DOCUMENT) return
   para = doc%first_child(quote)
   if (para == 0_I4P) return
   if (doc%node_kind(para) /= NODE_PARAGRAPH) return
   text = doc%first_child(para)
   if (text == 0_I4P) return
   if (doc%node_kind(text) /= NODE_TEXT) return
   s = doc%literal(text)
   if (len(s) < 5) return
   if (s(1:2) /= '[!' .or. s(len(s):len(s)) /= ']') return
   do k=1_I4P, 5_I4P
      if (upper(s(3:len(s)-1)) == trim(KINDS(k))) exit
   enddo
   if (k > 5_I4P) return
   if (doc%span_first(text) > 0_I4P) then ! written so in the source (not `\[!NOTE]`, not a reference)
      if (doc%span_last(text) - doc%span_first(text) + 1_I4P /= len(s, kind=I4P)) return
      if (doc%source_slice(doc%span_first(text), doc%span_last(text)) /= s) return
   endif
   brk = doc%next_sibling(text)
   if (brk /= 0_I4P) then
      if (doc%node_kind(brk) /= NODE_SOFTBREAK .and. doc%node_kind(brk) /= NODE_LINEBREAK) return
      if (doc%next_sibling(brk) == 0_I4P) return ! a break ending the paragraph: none is
   elseif (doc%next_sibling(para) == 0_I4P) then
      return ! the marker alone, no content
   endif
   kind = k
   endfunction alert_kind

   function marker_as_written(doc, alert) result(marker)
   !< The alert's kind as the source wrote it (its first line, through the span), else in upper case.
   type(markdown_document), intent(in) :: doc    !< Document.
   integer(I4P),            intent(in) :: alert  !< Alert.
   character(:), allocatable           :: marker !< Kind.
   character(:), allocatable           :: line   !< The source's first line.
   integer(I4P)                        :: kind   !< Type.
   integer                             :: a, b   !< Bounds of the kind.

   kind = max(1_I4P, min(5_I4P, doc%int_slot(alert, SLOT_GFM_ALERT_TYPE)))
   marker = trim(KINDS(kind))
   if (doc%span_first(alert) < 1_I4P .or. doc%span_last(alert) > doc%source_length()) return
   line = doc%source_slice(doc%span_first(alert), doc%span_last(alert))
   if (index(line, LF) > 0) line = line(1:index(line, LF)-1)
   a = index(line, '[!')
   if (a == 0) return
   b = index(line(a:), ']') + a - 1
   if (b < a + 2) return
   if (upper(line(a+2:b-1)) /= marker) return
   marker = line(a+2:b-1)
   endfunction marker_as_written

   pure function upper(s) result(u)
   !< ASCII upper case.
   character(*), intent(in) :: s !< Text.
   character(len(s))        :: u !< Upper case.
   integer                  :: k !< Position.

   u = s
   do k=1, len(s)
      if (s(k:k) >= 'a' .and. s(k:k) <= 'z') u(k:k) = achar(iachar(s(k:k)) - 32)
   enddo
   endfunction upper

   pure function lower(s) result(l)
   !< ASCII lower case.
   character(*), intent(in) :: s !< Text.
   character(len(s))        :: l !< Lower case.
   integer                  :: k !< Position.

   l = s
   do k=1, len(s)
      if (s(k:k) >= 'A' .and. s(k:k) <= 'Z') l(k:k) = achar(iachar(s(k:k)) + 32)
   enddo
   endfunction lower
endmodule baruch_ext_alert
