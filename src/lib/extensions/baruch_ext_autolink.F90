!< BARUCH, GFM extended autolinks: an extension written through the public interface only (plan step 5.4).
module baruch_ext_autolink
!< BARUCH, GFM extended autolinks: an extension written through the public interface only (plan step 5.4).
!<
!< The GFM spec 0.29-gfm, section "Autolinks (extension)", as cmark-gfm 0.29.0.gfm.14 reads it (`extensions/
!< autolink.c`, ported): links recognised in text, with no `<` `>` around them:
!<
!< - **www**: `www.` at the start of a text or after white space or one of `*_~(`, a domain (segments of letters,
!<   digits, `-`, `_`, at least one `.`, no `_` in the last two segments), then anything up to white space or `<`;
!<   the destination is `http://` and the text;
!< - **URL**: `http://`, `https://` or `ftp://` (the scheme in any case, after letters only), a domain, then the same;
!< - **email**: letters, digits and `.+-_` before an `@`, a domain of letters, digits, `-`, `_` with a `.` after;
!<   `mailto:` (or `xmpp:`, its resource after a `/`) written before it is kept, else the destination is `mailto:`
!<   and the text.
!<
!< The end of a link is trimmed as cmark-gfm's `autolink_delim` trims it: `?!.,:*_~'"` at the end, a `)` with no `(`
!< to match it in the link, an entity-like `&name;` at the end.
!<
!< The extension's `post_process` reads the text nodes of the parsed document, outside links and images, and splits
!< each where a link stands: a core link node (`NODE_LINK`, its destination, a text child) between the text before it
!< and the text after it, its `SLOT_LINK_FORM` set to `LINK_GFM_AUTOLINK` (a style value: equality ignores it) so that
!< the writer writes it back as the plain text it was. As cmark-gfm, www and URL links are found first, then emails in
!< the texts left. What differs from cmark-gfm, whose www and URL links are read from the raw bytes while the inlines
!< are parsed: a link ends where an emphasis, a code span or raw HTML starts, and is found inside a `[...]` that is no
!< link (see the reference page "GFM").
!<
!< HTML and walk: the core's, a link. The extension declares no character: its links are plain text.
use penf,                only : I4P
use baruch_document,     only : markdown_document
use baruch_extension,    only : markdown_extension
use baruch_kinds_nodes,  only : NODE_TEXT, NODE_LINK, NODE_IMAGE, NODE_EMPH, NODE_STRONG, NODE_SOFTBREAK, &
                                NODE_LINEBREAK, NODE_EXTENSION_FIRST, SLOT_LINK_FORM
use baruch_inlines_scan, only : classify, is_ascii_alnum, is_ascii_space
use baruch_status,       only : BARUCH_OK
implicit none
private
public :: gfm_autolink_extension
public :: LINK_GFM_AUTOLINK

integer(I4P), parameter :: LINK_GFM_AUTOLINK = 101_I4P !< `SLOT_LINK_FORM` (style) of a link the extension found.

type, extends(markdown_extension) :: gfm_autolink_extension
   !< GFM extended autolinks: `name()` is "autolink".
   contains
      procedure, pass(self) :: name           => autolink_name
      procedure, pass(self) :: post_process   => autolink_post_process
      procedure, pass(self) :: write_markdown => autolink_write_markdown
endtype gfm_autolink_extension

contains
   function autolink_name(self) result(name)
   !< Return "autolink".
   class(gfm_autolink_extension), intent(in) :: self !< Extension.
   character(:), allocatable                 :: name !< Name.

   name = 'autolink'
   endfunction autolink_name

   subroutine autolink_post_process(self, doc, stat, errmsg)
   !< Split the texts outside links and images where www and URL links stand, then where emails stand.
   class(gfm_autolink_extension), intent(in)    :: self   !< Extension.
   type(markdown_document),       intent(inout) :: doc    !< Document.
   integer(I4P),                  intent(inout) :: stat   !< Status.
   character(:), allocatable,     intent(inout) :: errmsg !< Message.
   integer(I4P)                                 :: pass   !< 1 www and URL, 2 emails.
   integer(I4P)                                 :: last   !< Last node before the pass.
   integer(I4P)                                 :: n      !< Node.

   do pass=1_I4P, 2_I4P
      last = doc%last_node()
      do n=1_I4P, last
         if (.not. doc%is_node(n)) cycle
         if (doc%node_kind(n) /= NODE_TEXT) cycle
         if (in_link(doc, n)) cycle
         call split_text(doc, n, pass, stat, errmsg)
         if (stat /= BARUCH_OK) return
      enddo
   enddo
   endsubroutine autolink_post_process

   subroutine autolink_write_markdown(self, doc, node, entering, markdown, handled, stat, errmsg)
   !< A link the extension found: nothing around its text (it is read back from the text).
   class(gfm_autolink_extension), intent(in)    :: self     !< Extension.
   type(markdown_document),       intent(in)    :: doc      !< Document.
   integer(I4P),                  intent(in)    :: node     !< Node.
   logical,                       intent(in)    :: entering !< Entering.
   character(:), allocatable,     intent(out)   :: markdown !< Markdown.
   logical,                       intent(out)   :: handled  !< Mine.
   integer(I4P),                  intent(inout) :: stat     !< Status.
   character(:), allocatable,     intent(inout) :: errmsg   !< Message.

   markdown = ''
   handled = .false.
   if (doc%node_kind(node) /= NODE_LINK) return
   handled = doc%int_slot(node, SLOT_LINK_FORM) == LINK_GFM_AUTOLINK
   associate(unused => [merge(1_I4P, 0_I4P, entering), stat, merge(1_I4P, 0_I4P, allocated(errmsg))])
   endassociate
   endsubroutine autolink_write_markdown

   ! private
   function in_link(doc, node) result(is)
   !< True if a node is inside a link or an image.
   type(markdown_document), intent(in) :: doc  !< Document.
   integer(I4P),            intent(in) :: node !< Node.
   logical                             :: is   !< Result.
   integer(I4P)                        :: up   !< Ancestor.

   is = .false.
   up = doc%parent(node)
   do while (up /= 0_I4P)
      if (doc%node_kind(up) == NODE_LINK .or. doc%node_kind(up) == NODE_IMAGE) then
         is = .true.
         return
      endif
      if (.not. doc%kind_is_inline(doc%node_kind(up))) return
      up = doc%parent(up)
   enddo
   endfunction in_link

   subroutine split_text(doc, text, pass, stat, errmsg)
   !< Find the links of one kind in a text node and split it: text, link, text, link... (a text left empty dropped).
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: text   !< Text node.
   integer(I4P),              intent(in)    :: pass   !< 1 www and URL, 2 emails.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   character(:), allocatable                :: s      !< Its literal.
   character(:), allocatable                :: dest   !< A link's destination.
   integer(I4P)                             :: i      !< Position.
   integer(I4P)                             :: start  !< Where the text not yet linked starts.
   integer(I4P)                             :: first  !< A link's first byte.
   integer(I4P)                             :: last   !< Its last byte.
   integer(I4P)                             :: tail   !< The text node after the links made so far.
   logical                                  :: found  !< A link at `i`.

   s = doc%literal(text)
   if (len(s) == 0) return
   if (pass == 1_I4P) then
      if (index(s, 'www.') == 0 .and. index(s, '://') == 0) return
   else
      if (index(s, '@') == 0) return
   endif
   tail = text
   start = 1_I4P
   i = 1_I4P
   do while (i <= len(s, kind=I4P))
      found = .false.
      if (pass == 1_I4P) then
         if (s(i:i) == 'w') call www_match(doc, text, s, i, first, last, dest, found)
         if (.not. found .and. s(i:i) == ':') call url_match(s, i, start, first, last, dest, found)
      else
         if (s(i:i) == '@') call email_match(s, i, start, first, last, dest, found)
      endif
      if (.not. found) then
         i = i + 1_I4P
         cycle
      endif
      call cut(doc, text, tail, s, start, first, last, dest, stat, errmsg)
      if (stat /= BARUCH_OK) return
      start = last + 1_I4P
      i = start
   enddo
   if (tail /= text .and. doc%node_kind(tail) == NODE_TEXT) then ! the text after the last link, stored once
      call doc%set_literal(tail, s(start:), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK .and. doc%span_first(text) > 0_I4P .and. &
          doc%span_last(text) - doc%span_first(text) + 1_I4P == len(s, kind=I4P)) &
         call doc%set_span(tail, doc%span_first(text) + start - 1_I4P, doc%span_last(text))
   endif
   endsubroutine split_text

   subroutine cut(doc, text, tail, s, start, first, last, dest, stat, errmsg)
   !< Make the link `s(first:last)`: the current tail keeps `s(start:first-1)` (dropped if empty), the link follows it
   !< with its text child, and a new tail after it will take the text up to the next link, or the rest of `s` (set by
   !< the next cut or by `split_text`: every byte is stored once, the splitting stays linear).
   type(markdown_document),   intent(inout) :: doc    !< Document.
   integer(I4P),              intent(in)    :: text   !< The original text node (its span).
   integer(I4P),              intent(inout) :: tail   !< The text node holding `s(start:)`, then the one after the link.
   character(*),              intent(in)    :: s      !< The original literal.
   integer(I4P),              intent(in)    :: start  !< First byte of `s` the tail holds.
   integer(I4P),              intent(in)    :: first  !< The link's first byte.
   integer(I4P),              intent(in)    :: last   !< Its last byte.
   character(*),              intent(in)    :: dest   !< Its destination.
   integer(I4P),              intent(inout) :: stat   !< Status.
   character(:), allocatable, intent(inout) :: errmsg !< Message.
   integer(I4P)                             :: link   !< The link.
   integer(I4P)                             :: child  !< Its text.
   integer(I4P)                             :: after  !< The new tail.
   integer(I4P)                             :: base   !< Source byte of `s(1:1)`, 0 if unknown.

   base = 0_I4P ! the spans follow the source where the text is the source's bytes
   if (doc%span_first(text) > 0_I4P .and. doc%span_last(text) - doc%span_first(text) + 1_I4P == len(s, kind=I4P)) &
      base = doc%span_first(text)
   link = doc%new_node(NODE_LINK, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_destination(link, dest, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_int_slot(link, SLOT_LINK_FORM, LINK_GFM_AUTOLINK, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) child = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%set_literal(child, s(first:last), stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%append_child(link, child, stat=stat, errmsg=errmsg)
   if (stat == BARUCH_OK) call doc%insert_after(tail, link, stat=stat, errmsg=errmsg)
   if (stat /= BARUCH_OK) return
   if (base > 0_I4P) then
      call doc%set_span(link, base + first - 1_I4P, base + last - 1_I4P)
      call doc%set_span(child, base + first - 1_I4P, base + last - 1_I4P)
   endif
   if (last < len(s, kind=I4P)) then
      after = doc%new_node(NODE_TEXT, stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK) call doc%insert_after(link, after, stat=stat, errmsg=errmsg)
      if (stat /= BARUCH_OK) return
   else
      after = 0_I4P
   endif
   if (first > start) then
      call doc%set_literal(tail, s(start:first-1), stat=stat, errmsg=errmsg)
      if (stat == BARUCH_OK .and. base > 0_I4P) call doc%set_span(tail, base + start - 1_I4P, base + first - 2_I4P)
   else
      call doc%unlink(tail, stat=stat, errmsg=errmsg)
   endif
   if (stat /= BARUCH_OK) return
   tail = after
   if (tail == 0_I4P) tail = link
   endsubroutine cut

   subroutine www_match(doc, text, s, i, first, last, dest, found)
   !< cmark-gfm's `www_match` at `s(i:)`: `www.` after white space, `*_~(` or the start of the text (where the node
   !< before it allows: see `start_allowed`), a domain, the rest up to white space or `<`, trimmed.
   type(markdown_document),   intent(in)  :: doc   !< Document.
   integer(I4P),              intent(in)  :: text  !< The text node.
   character(*),              intent(in)  :: s     !< Its literal.
   integer(I4P),              intent(in)  :: i     !< Position of the `w`.
   integer(I4P),              intent(out) :: first !< First byte of the link.
   integer(I4P),              intent(out) :: last  !< Last byte.
   character(:), allocatable, intent(out) :: dest  !< Destination.
   logical,                   intent(out) :: found !< A link.
   integer(I4P)                           :: e     !< Bytes of the link.

   found = .false.
   first = i
   last = i - 1_I4P
   dest = ''
   if (len(s, kind=I4P) - i + 1_I4P < 4_I4P) return
   if (s(i:i+3) /= 'www.') return
   if (i > 1_I4P) then
      if (index('*_~(', s(i-1:i-1)) == 0 .and. .not. is_ascii_space(s(i-1:i-1))) return
   elseif (.not. start_allowed(doc, text)) then
      return
   endif
   e = check_domain(s(i:), .false.)
   if (e == 0_I4P) return
   do while (i + e <= len(s, kind=I4P))
      if (is_ascii_space(s(i+e:i+e)) .or. s(i+e:i+e) == '<') exit
      e = e + 1_I4P
   enddo
   e = autolink_delim(s(i:i+e-1))
   if (e == 0_I4P) return
   last = i + e - 1_I4P
   dest = 'http://'//s(i:last)
   found = .true.
   endsubroutine www_match

   subroutine url_match(s, i, start, first, last, dest, found)
   !< cmark-gfm's `url_match` at the `:` of `s(i:)`: `://` after a scheme of letters (`http`, `https`, `ftp`, any case),
   !< not before `start` (the text not yet linked), a host character after it, a domain, the rest, trimmed.
   character(*),              intent(in)  :: s     !< Text.
   integer(I4P),              intent(in)  :: i     !< Position of the `:`.
   integer(I4P),              intent(in)  :: start !< First byte not linked yet.
   integer(I4P),              intent(out) :: first !< First byte of the link.
   integer(I4P),              intent(out) :: last  !< Last byte.
   character(:), allocatable, intent(out) :: dest  !< Destination.
   logical,                   intent(out) :: found !< A link.
   character(:), allocatable              :: scheme !< The scheme, in lower case.
   integer(I4P)                           :: e     !< Bytes from the `:`.
   integer(I4P)                           :: d     !< Bytes of the domain.

   found = .false.
   first = i
   last = i - 1_I4P
   dest = ''
   if (len(s, kind=I4P) - i + 1_I4P < 4_I4P) return
   if (s(i+1:i+2) /= '//') return
   first = i
   do while (first > start)
      if (.not. is_letter(s(first-1:first-1))) exit
      first = first - 1_I4P
   enddo
   scheme = lower(s(first:i-1))
   if (scheme /= 'http' .and. scheme /= 'https' .and. scheme /= 'ftp') return
   if (i + 3_I4P > len(s, kind=I4P)) return
   if (.not. host_char(s, i + 3_I4P)) return
   d = check_domain(s(i+3:), .true.)
   if (d == 0_I4P) return
   e = 3_I4P + d
   do while (i + e <= len(s, kind=I4P))
      if (is_ascii_space(s(i+e:i+e)) .or. s(i+e:i+e) == '<') exit
      e = e + 1_I4P
   enddo
   e = autolink_delim(s(i:i+e-1))
   if (e == 0_I4P) return
   last = i + e - 1_I4P
   dest = s(first:last)
   found = .true.
   endsubroutine url_match

   subroutine email_match(s, at, start, first, last, dest, found)
   !< cmark-gfm's `postprocess_text` at the `@` of `s(at:)`: the local part before it (letters, digits, `.+-_`, after
   !< `mailto:` or `xmpp:`), the domain after it (letters, digits, `-`, `_`, a `.` before a letter or digit at least
   !< once, ending with a letter or a `.`; `/` too for xmpp), trimmed.
   character(*),              intent(in)  :: s     !< Text.
   integer(I4P),              intent(in)  :: at    !< Position of the `@`.
   integer(I4P),              intent(in)  :: start !< First byte not linked yet.
   integer(I4P),              intent(out) :: first !< First byte of the link.
   integer(I4P),              intent(out) :: last  !< Last byte.
   character(:), allocatable, intent(out) :: dest  !< Destination.
   logical,                   intent(out) :: found !< A link.
   integer(I4P)                           :: rewind !< Bytes before the `@`.
   integer(I4P)                           :: e      !< Bytes from the `@`.
   integer(I4P)                           :: np     !< Dots in the domain.
   character                              :: c      !< A byte.
   logical                                :: mailto !< `mailto:` added.
   logical                                :: xmpp   !< An xmpp link.

   found = .false.
   first = at
   last = at - 1_I4P
   dest = ''
   mailto = .true.
   xmpp = .false.
   rewind = 0_I4P
   do while (at - rewind - 1_I4P >= start)
      c = s(at-rewind-1:at-rewind-1)
      if (is_ascii_alnum(c) .or. index('.+-_', c) > 0) then
         rewind = rewind + 1_I4P
         cycle
      endif
      if (c == ':') then
         if (protocol('mailto:')) then
            mailto = .false.
            rewind = rewind + 1_I4P
            cycle
         endif
         if (protocol('xmpp:')) then
            mailto = .false.
            xmpp = .true.
            rewind = rewind + 1_I4P
            cycle
         endif
      endif
      exit
   enddo
   if (rewind == 0_I4P) return
   np = 0_I4P
   e = 1_I4P
   do while (at + e <= len(s, kind=I4P))
      c = s(at+e:at+e)
      if (is_ascii_alnum(c)) then
         e = e + 1_I4P
         cycle
      endif
      if (c == '@') return ! another `@`: the caller goes on from the next byte
      if (c == '.' .and. at + e + 1_I4P <= len(s, kind=I4P)) then
         if (is_ascii_alnum(s(at+e+1:at+e+1))) then
            np = np + 1_I4P
            e = e + 1_I4P
            cycle
         endif
      endif
      if (c == '/' .and. xmpp) then
         e = e + 1_I4P
         cycle
      endif
      if (c /= '-' .and. c /= '_') exit
      e = e + 1_I4P
   enddo
   if (e < 2_I4P .or. np == 0_I4P) return
   c = s(at+e-1:at+e-1)
   if (.not. is_letter(c) .and. c /= '.') return
   e = autolink_delim(s(at:at+e-1))
   if (e == 0_I4P) return
   first = at - rewind
   last = at + e - 1_I4P
   dest = s(first:last)
   if (mailto) dest = 'mailto:'//dest
   found = .true.

   contains
      function protocol(name) result(is)
      !< True if `name` ends at the `:` met while rewinding, at the start of the text or after a byte that is no letter
      !< or digit (cmark-gfm's `validate_protocol`).
      character(*), intent(in) :: name !< `mailto:`, `xmpp:`.
      logical                  :: is   !< Result.
      integer(I4P)             :: colon !< Position of the `:`.
      integer(I4P)             :: p     !< Where the protocol would start.

      is = .false.
      colon = at - rewind - 1_I4P
      p = colon - len(name, kind=I4P) + 1_I4P
      if (p < start) return
      if (s(p:colon) /= name) return
      if (p > start) then
         if (is_ascii_alnum(s(p-1:p-1))) return
      endif
      is = .true.
      endfunction protocol
   endsubroutine email_match

   function check_domain(d, allow_short) result(n)
   !< cmark-gfm's `check_domain`: the bytes of `d` that make a domain (host characters, `-`, `_`; `.` between
   !< segments; the first byte taken as it is), 0 when it has no `.` (unless `allow_short`) or an `_` in one of its last
   !< two segments (unless more than 10 segments: the scanner stays linear).
   character(*), intent(in) :: d           !< Text from the domain.
   logical,      intent(in) :: allow_short !< A domain with no `.` is one.
   integer(I4P)             :: n           !< Bytes.
   integer(I4P)             :: k           !< Position.
   integer(I4P)             :: np          !< Dots.
   integer(I4P)             :: u1, u2      !< Underscores in the last two segments.

   np = 0_I4P
   u1 = 0_I4P
   u2 = 0_I4P
   k = 2_I4P
   do while (k <= len(d, kind=I4P) - 1_I4P)
      if (d(k:k) == achar(92) .and. k < len(d, kind=I4P) - 1_I4P) k = k + 1_I4P
      if (d(k:k) == '_') then
         u2 = u2 + 1_I4P
      elseif (d(k:k) == '.') then
         u1 = u2
         u2 = 0_I4P
         np = np + 1_I4P
      elseif (.not. host_char(d, k) .and. d(k:k) /= '-') then
         exit
      endif
      k = k + 1_I4P
   enddo
   n = 0_I4P
   if ((u1 > 0_I4P .or. u2 > 0_I4P) .and. np <= 10_I4P) return
   if (allow_short .or. np > 0_I4P) n = k - 1_I4P
   endfunction check_domain

   function autolink_delim(link) result(n)
   !< cmark-gfm's `autolink_delim`: the bytes of a link left once its end is trimmed (cut at a `<`; `?!.,:*_~'"` at the
   !< end; a `)` more than the `(` before it; an `&name;` at the end).
   character(*), intent(in) :: link    !< The link as scanned.
   integer(I4P)             :: n       !< Bytes kept.
   integer(I4P)             :: k       !< Position.
   integer(I4P)             :: opening !< `(` in the link.
   integer(I4P)             :: closing !< `)` in the link.
   integer(I4P)             :: e       !< Start of an entity-like end.

   n = len(link, kind=I4P)
   opening = 0_I4P
   closing = 0_I4P
   do k=1_I4P, n
      if (link(k:k) == '<') then
         n = k - 1_I4P
         exit
      elseif (link(k:k) == '(') then
         opening = opening + 1_I4P
      elseif (link(k:k) == ')') then
         closing = closing + 1_I4P
      endif
   enddo
   do while (n > 0_I4P)
      select case(link(n:n))
      case(')')
         if (closing <= opening) return
         closing = closing - 1_I4P
         n = n - 1_I4P
      case('?', '!', '.', ',', ':', '*', '_', '~', "'", '"')
         n = n - 1_I4P
      case(';')
         e = n - 1_I4P
         do while (e > 1_I4P)
            if (.not. is_letter(link(e:e))) exit
            e = e - 1_I4P
         enddo
         if (e < n - 1_I4P .and. e >= 1_I4P) then
            if (link(e:e) == '&') then
               n = e - 1_I4P
               cycle
            endif
         endif
         n = n - 1_I4P
      case default
         return
      endselect
   enddo
   endfunction autolink_delim

   function host_char(s, k) result(is)
   !< True if the UTF-8 character at `s(k:)` is neither white space nor punctuation (cmark-gfm's `is_valid_hostchar`).
   character(*), intent(in) :: s     !< Text.
   integer(I4P), intent(in) :: k     !< First byte of the character.
   logical                  :: is    !< Result.
   logical                  :: space !< White space.
   logical                  :: punct !< Punctuation.

   call classify(s, k, space, punct)
   is = .not. (space .or. punct)
   endfunction host_char

   function start_allowed(doc, text) result(allowed)
   !< True if a `www.` at the start of a text node may open a link: what stands before the text in the subject is
   !< white space, `*_~(` or nothing (cmark-gfm looks at the byte before): the start of its parent's content (a block,
   !< an emphasis, a strikethrough), a line break, an emphasis or a strikethrough just closed, a text ending so.
   type(markdown_document), intent(in) :: doc     !< Document.
   integer(I4P),            intent(in) :: text    !< Text node.
   logical                             :: allowed !< Result.
   integer(I4P)                        :: prev    !< Node before it.
   character(:), allocatable           :: s       !< Its literal.

   prev = doc%prev_sibling(text)
   allowed = .true.
   if (prev == 0_I4P) return
   select case(doc%node_kind(prev))
   case(NODE_SOFTBREAK, NODE_LINEBREAK, NODE_EMPH, NODE_STRONG)
   case(NODE_TEXT)
      s = doc%literal(prev)
      if (len(s) > 0) allowed = index('*_~(', s(len(s):len(s))) > 0 .or. is_ascii_space(s(len(s):len(s)))
   case default
      allowed = doc%node_kind(prev) >= NODE_EXTENSION_FIRST .and. doc%kind_name(doc%node_kind(prev)) == 'strikethrough'
      if (.not. allowed) allowed = doc%kind_name(doc%node_kind(prev)) == 'task_marker'
   endselect
   endfunction start_allowed

   elemental function is_letter(c) result(is)
   !< True for an ASCII letter.
   character, intent(in) :: c  !< Character.
   logical               :: is !< Result.

   is = (c >= 'a' .and. c <= 'z') .or. (c >= 'A' .and. c <= 'Z')
   endfunction is_letter

   pure function lower(s) result(l)
   !< ASCII lower case.
   character(*), intent(in)  :: s !< Text.
   character(len(s))         :: l !< Lower case.
   integer                   :: k !< Position.

   l = s
   do k=1, len(s)
      if (s(k:k) >= 'A' .and. s(k:k) <= 'Z') l(k:k) = achar(iachar(s(k:k)) + 32)
   enddo
   endfunction lower
endmodule baruch_ext_autolink
