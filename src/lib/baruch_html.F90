!< BARUCH, the HTML renderer: a document's tree as HTML, as cmark writes it; an HTML fragment, or a standalone page.
module baruch_html
!< BARUCH, the HTML renderer: a document's tree as HTML, as cmark writes it; an HTML fragment, or a standalone page.
!<
!< The renderer is a loop over the events of the walk (`baruch_walk`): no recursion, so the depth of the tree does not
!< matter. Each event is first offered to the enabled extensions' `write_html` hooks, in registration order, for every
!< node (core kinds too: an extension can change how a heading or a list item is written); the first that handles it
!< writes the HTML of that event. Otherwise the core writes it, byte for byte what cmark 0.31's `html.c` writes (with
!< raw HTML allowed: `--unsafe`):
!<
!< - blocks: `<blockquote>`, `<ul>` and `<ol>` (`start="N"` when N is not 1), `<li>`, `<p>` (not in a tight list),
!<   `<h1>` to `<h6>`, `<pre><code class="language-X">` (X the first word of the info string), `<hr />`, an HTML block
!<   verbatim, nothing for a link reference definition; each block starts on a new line;
!< - inlines: text HTML-escaped, a soft break as LF, a hard break as `<br />`, `<code>`, raw inline HTML verbatim,
!<   `<em>`, `<strong>`, `<a href="..." title="...">`, `<img src="..." alt="..." title="..." />` (the alt text is the
!<   image's content as plain text). Destinations are written as cmark does (`escape_href`): the URL-safe characters
!<   kept, `&` and `'` as character references, every other byte percent-encoded.
!<
!< A parsed paragraph or heading holds the inline nodes of `baruch_inlines`: text, code spans, raw HTML, line breaks,
!< emphasis, links and images; a tree built by hand with them is written the same way.
!<
!< An extension node no enabled extension writes is rendered **transparently**: its children are rendered as if it were
!< not there; one with no children writes its literal, HTML-escaped (a block one on its own line). Nothing is dropped
!< silently and no markup is invented.
!<
!< The output is an HTML **fragment** (what goes inside `<body>`: no wrapper, no style sheet, no script, so that a page
!< can embed it) or, with `standalone`, a whole HTML5 document: doctype, `<meta charset="utf-8">`, a `<title>` (the
!< `title` given, else the plain text of the first heading, else empty), the fragment as the body. Line endings are LF.
use penf,               only : I4P
use baruch_document,    only : markdown_document, node_kind_trusted, parent_trusted, first_child_trusted, &
                               heading_level_trusted, list_type_trusted, list_start_trusted, list_tight_trusted, &
                               literal_trusted, info_trusted, byte_escapes, put_string_trusted, string_length_trusted
use baruch_extension,   only : extension_slot
use baruch_kinds_nodes, only : NODE_DOCUMENT, NODE_BLOCK_QUOTE, NODE_LIST, NODE_ITEM, NODE_CODE_BLOCK, NODE_HTML_BLOCK, &
                               NODE_PARAGRAPH, NODE_HEADING, NODE_THEMATIC_BREAK, NODE_LINK_REFERENCE_DEFINITION,      &
                               NODE_TEXT, NODE_SOFTBREAK, NODE_LINEBREAK, NODE_CODE, NODE_HTML_INLINE, NODE_EMPH,      &
                               NODE_STRONG, NODE_LINK, NODE_IMAGE, LIST_BULLET, STRING_LITERAL, STRING_DESTINATION, &
                               STRING_TITLE
use baruch_walk,        only : walk_step, EVENT_NONE, EVENT_ENTER_BLOCK, EVENT_LEAVE_BLOCK, EVENT_ENTER_SPAN, &
                               EVENT_LEAVE_SPAN, EVENT_TEXT
use baruch_status
implicit none
private
public :: render_html_document
public :: escape_html, escape_href

character, parameter :: LF = achar(10) !< Line feed.

type :: html_buffer
   !< Output buffer, grown by doubling, and the escapes of the strings the document writes into it in place.
   character(:), allocatable :: chars        !< Bytes, `chars(1:used)` written.
   integer(I4P)              :: used = 0_I4P !< Bytes written.
   type(byte_escapes)        :: text         !< HTML text: `&<>"` as character references.
   type(byte_escapes)        :: href         !< A destination, as `escape_href`.
   contains
      procedure, pass(self) :: put         !< Append bytes.
      procedure, pass(self) :: put_escaped !< Append a text HTML-escaped.
      procedure, pass(self) :: cr          !< Append a line feed unless the output is empty or ends with one.
endtype html_buffer

contains
   subroutine render_html_document(doc, slots, html, standalone, title, ierr, msg)
   !< Render a document as HTML with the enabled extensions of `slots`: a fragment, or a standalone page. `ierr` (0 on
   !< success) and `msg` report an extension hook failing or breaking the walk's contract; `html` then holds what was
   !< rendered before it.
   type(markdown_document),   intent(in)    :: doc        !< Document.
   type(extension_slot),      intent(in)    :: slots(:)   !< Extensions of the options.
   character(:), allocatable, intent(out)   :: html       !< HTML.
   logical,                   intent(in)    :: standalone !< A whole HTML document (else a fragment).
   character(*),              intent(in)    :: title      !< Title of a standalone document (empty: the first heading).
   integer(I4P),              intent(out)   :: ierr       !< Status.
   character(:), allocatable, intent(inout) :: msg        !< Message, set with a nonzero `ierr`.
   type(html_buffer)                        :: out        !< Output.

   ierr = BARUCH_OK
   allocate(character(max(1024_I4P, 2_I4P * doc%source_length())) :: out%chars)
   out%text = text_escapes()
   out%href = href_escapes()
   if (standalone) then
      call out%put('<!DOCTYPE html>'//LF//'<html>'//LF//'<head>'//LF//'<meta charset="utf-8">'//LF//'<title>')
      if (len(title) > 0) then
         call out%put(escape_html(title))
      else
         call out%put(escape_html(first_heading_text(doc, slots)))
      endif
      call out%put('</title>'//LF//'</head>'//LF//'<body>'//LF)
   endif
   call render_tree(doc, slots, out, ierr, msg)
   if (standalone) then
      call out%cr()
      call out%put('</body>'//LF//'</html>'//LF)
   endif
   html = out%chars(1:out%used)
   endsubroutine render_html_document

   pure function escape_html(text) result(escaped)
   !< Return a text HTML-escaped as cmark does: `&`, `<`, `>`, `"` as character references, every other byte kept.
   character(*), intent(in)  :: text    !< Text.
   character(:), allocatable :: escaped !< Escaped text.
   integer(I4P)              :: i       !< Position in `text`.
   integer(I4P)              :: n       !< Length of `escaped`.
   integer                   :: pass    !< The pass: 1 measures, 2 writes.

   n = 0_I4P
   do pass=1, 2
      if (pass == 2) then
         allocate(character(n) :: escaped)
         n = 0_I4P
      endif
      do i=1, len(text, kind=I4P)
         select case(text(i:i))
         case('&')
            if (pass == 2) escaped(n+1:n+5) = '&amp;'
            n = n + 5_I4P
         case('<')
            if (pass == 2) escaped(n+1:n+4) = '&lt;'
            n = n + 4_I4P
         case('>')
            if (pass == 2) escaped(n+1:n+4) = '&gt;'
            n = n + 4_I4P
         case('"')
            if (pass == 2) escaped(n+1:n+6) = '&quot;'
            n = n + 6_I4P
         case default
            if (pass == 2) escaped(n+1:n+1) = text(i:i)
            n = n + 1_I4P
         endselect
      enddo
   enddo
   endfunction escape_html

   pure function escape_href(url) result(escaped)
   !< Return a destination escaped for an `href` or `src` attribute as cmark does (houdini's `escape_href`): letters,
   !< digits and `-_.+!*(),%#@?=;:/$~` kept, `&` as `&amp;`, `'` as `&#x27;`, every other byte as `%XX` (upper case).
   character(*), intent(in)  :: url     !< Destination.
   character(:), allocatable :: escaped !< Escaped destination.
   character(*), parameter   :: HEX = '0123456789ABCDEF'     !< Hexadecimal digits.
   integer(I4P)              :: i                            !< Position in `url`.
   integer(I4P)              :: n                            !< Length of `escaped`.
   integer(I4P)              :: c                            !< Byte value.
   integer                   :: pass                         !< The pass: 1 measures, 2 writes.

   ! the bytes are compared as integers: a comparison of characters is a runtime call with some compilers (ifx)
   n = 0_I4P
   do pass=1, 2
      if (pass == 2) then
         allocate(character(n) :: escaped)
         n = 0_I4P
      endif
      do i=1, len(url, kind=I4P)
         c = iachar(url(i:i), kind=I4P)
         select case(c)
         case(33_I4P, 35_I4P:37_I4P, 40_I4P:59_I4P, 61_I4P, 63_I4P:90_I4P, 95_I4P, 97_I4P:122_I4P, 126_I4P)
            ! letters, digits and `-_.+!*(),%#@?=;:/$~`
            if (pass == 2) escaped(n+1:n+1) = url(i:i)
            n = n + 1_I4P
         case(38_I4P) ! `&`
            if (pass == 2) escaped(n+1:n+5) = '&amp;'
            n = n + 5_I4P
         case(39_I4P) ! `'`
            if (pass == 2) escaped(n+1:n+6) = '&#x27;'
            n = n + 6_I4P
         case default
            if (pass == 2) escaped(n+1:n+3) = '%'//HEX(c/16+1:c/16+1)//HEX(mod(c, 16_I4P)+1:mod(c, 16_I4P)+1)
            n = n + 3_I4P
         endselect
      enddo
   enddo
   endfunction escape_href

   ! private
   subroutine render_tree(doc, slots, out, ierr, msg)
   !< Render the whole tree into the buffer, event by event.
   type(markdown_document),   intent(in)    :: doc      !< Document.
   type(extension_slot),      intent(in)    :: slots(:) !< Extensions of the options.
   type(html_buffer),         intent(inout) :: out      !< Output.
   integer(I4P),              intent(out)   :: ierr     !< Status.
   character(:), allocatable, intent(inout) :: msg      !< Message.
   character(:), allocatable                :: piece    !< HTML of an extension's hook.
   integer(I4P)                             :: node     !< Current node.
   integer(I4P)                             :: event    !< Current event.
   integer(I4P)                             :: plain    !< The image whose alt text is being written, 0 if none.
   integer(I4P)                             :: s        !< Counter.
   logical                                  :: entering !< The event enters its node (or is a text).
   logical                                  :: handled  !< An extension wrote the event.

   ierr = BARUCH_OK
   node = 0_I4P
   event = EVENT_NONE
   plain = 0_I4P
   do
      call walk_step(doc, slots, doc%root(), node, event, ierr, msg)
      if (ierr /= BARUCH_OK .or. node == 0_I4P) exit
      if (plain /= 0_I4P) then ! inside an image: its content as plain text, the alt attribute
         if (node /= plain) then
            if (event == EVENT_TEXT) call put_plain_text(doc, node, out)
            cycle
         endif
         plain = 0_I4P
      endif
      entering = event /= EVENT_LEAVE_BLOCK .and. event /= EVENT_LEAVE_SPAN
      handled = .false.
      do s=1, size(slots, kind=I4P)
         if (.not. slots(s)%enabled) cycle
         call slots(s)%ext%write_html(doc, node, entering, piece, handled, ierr, msg)
         if (ierr /= BARUCH_OK) then
            msg = 'markdown_options%render_html: extension "'//slots(s)%ext%name()//'": '//msg
            return
         endif
         if (handled) exit
      enddo
      if (handled) then
         if (allocated(piece)) call out%put(piece)
         cycle
      endif
      call render_core(doc, node, event, out, plain)
   enddo
   endsubroutine render_tree

   subroutine render_core(doc, n, event, out, plain)
   !< Write the HTML of one event of a node, as cmark does.
   type(markdown_document), intent(in)    :: doc   !< Document.
   integer(I4P),            intent(in)    :: n     !< Node.
   integer(I4P),            intent(in)    :: event !< Event.
   type(html_buffer),       intent(inout) :: out   !< Output.
   integer(I4P),            intent(inout) :: plain !< The image whose alt text starts, 0 if none.
   logical                                :: enter !< Entering (or a text).

   enter = event /= EVENT_LEAVE_BLOCK .and. event /= EVENT_LEAVE_SPAN
   select case(node_kind_trusted(doc, n))
   case(NODE_DOCUMENT, NODE_LINK_REFERENCE_DEFINITION)
   case(NODE_BLOCK_QUOTE)
      call out%cr()
      if (enter) then
         call out%put('<blockquote>'//LF)
      else
         call out%put('</blockquote>'//LF)
      endif
   case(NODE_LIST)
      if (enter) then
         call out%cr()
         if (list_type_trusted(doc, n) == LIST_BULLET) then
            call out%put('<ul>'//LF)
         elseif (list_start_trusted(doc, n) == 1_I4P) then
            call out%put('<ol>'//LF)
         else
            call out%put('<ol start="'//istr(list_start_trusted(doc, n))//'">'//LF)
         endif
      elseif (list_type_trusted(doc, n) == LIST_BULLET) then
         call out%put('</ul>'//LF)
      else
         call out%put('</ol>'//LF)
      endif
   case(NODE_ITEM)
      if (enter) then
         call out%cr()
         call out%put('<li>')
      else
         call out%put('</li>'//LF)
      endif
   case(NODE_HEADING)
      if (enter) then
         call out%cr()
         call out%put('<h'//istr(heading_level(doc, n))//'>')
      else
         call out%put('</h'//istr(heading_level(doc, n))//'>'//LF)
      endif
   case(NODE_PARAGRAPH)
      if (.not. in_tight_list(doc, n)) then
         if (enter) then
            call out%cr()
            call out%put('<p>')
         else
            call out%put('</p>'//LF)
         endif
      endif
   case(NODE_CODE_BLOCK)
      if (enter) call code_block(doc, n, out)
   case(NODE_HTML_BLOCK)
      if (enter) then
         call out%cr()
         call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used)
         call out%cr()
      endif
   case(NODE_THEMATIC_BREAK)
      if (enter) then
         call out%cr()
         call out%put('<hr />'//LF)
      endif
   case(NODE_TEXT)
      call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used, out%text)
   case(NODE_SOFTBREAK)
      call out%put(LF)
   case(NODE_LINEBREAK)
      call out%put('<br />'//LF)
   case(NODE_CODE)
      call out%put('<code>')
      call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used, out%text)
      call out%put('</code>')
   case(NODE_HTML_INLINE)
      call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used)
   case(NODE_EMPH)
      if (enter) then
         call out%put('<em>')
      else
         call out%put('</em>')
      endif
   case(NODE_STRONG)
      if (enter) then
         call out%put('<strong>')
      else
         call out%put('</strong>')
      endif
   case(NODE_LINK)
      if (enter) then
         call out%put('<a href="')
         call put_string_trusted(doc, n, STRING_DESTINATION, out%chars, out%used, out%href)
         call out%put('"')
         if (string_length_trusted(doc, n, STRING_TITLE) > 0_I4P) then
            call out%put(' title="')
            call put_string_trusted(doc, n, STRING_TITLE, out%chars, out%used, out%text)
            call out%put('"')
         endif
         call out%put('>')
      else
         call out%put('</a>')
      endif
   case(NODE_IMAGE)
      if (enter) then
         call out%put('<img src="')
         call put_string_trusted(doc, n, STRING_DESTINATION, out%chars, out%used, out%href)
         call out%put('" alt="')
         plain = n
      else
         if (string_length_trusted(doc, n, STRING_TITLE) > 0_I4P) then
            call out%put('" title="')
            call put_string_trusted(doc, n, STRING_TITLE, out%chars, out%used, out%text)
         endif
         call out%put('" />')
      endif
   case default ! an extension kind no extension writes: transparent
      if (first_child_trusted(doc, n) /= 0_I4P) then
         if (event == EVENT_ENTER_BLOCK .or. event == EVENT_LEAVE_BLOCK) call out%cr()
      elseif (enter) then
         if (event == EVENT_ENTER_BLOCK) call out%cr()
         call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used, out%text)
         if (event == EVENT_ENTER_BLOCK) call out%cr()
      endif
   endselect
   endsubroutine render_core

   subroutine code_block(doc, n, out)
   !< Write a code block: `<pre><code>`, with `class="language-X"` when it has an info string (X its first word).
   type(markdown_document), intent(in)    :: doc  !< Document.
   integer(I4P),            intent(in)    :: n    !< Code block.
   type(html_buffer),       intent(inout) :: out  !< Output.
   character(:), allocatable              :: info !< Info string.
   integer                                :: e    !< End of its first word.

   call out%cr()
   info = info_trusted(doc, n)
   if (len(info) == 0) then
      call out%put('<pre><code>')
   else
      e = scan(info, ' '//achar(9)//LF//achar(11)//achar(12)//achar(13))
      if (e == 0) e = len(info) + 1
      call out%put('<pre><code class="language-')
      call out%put_escaped(info(1:e-1))
      call out%put('">')
   endif
   call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used, out%text)
   call out%put('</code></pre>'//LF)
   endsubroutine code_block

   subroutine put_plain_text(doc, n, out)
   !< Write the plain text of an inline leaf, as cmark writes it inside an image's alt attribute: a literal HTML-escaped,
   !< a line break as a space.
   type(markdown_document), intent(in)    :: doc !< Document.
   integer(I4P),            intent(in)    :: n   !< Node.
   type(html_buffer),       intent(inout) :: out !< Output.

   select case(node_kind_trusted(doc, n))
   case(NODE_SOFTBREAK, NODE_LINEBREAK)
      call out%put(' ')
   case default
      call put_string_trusted(doc, n, STRING_LITERAL, out%chars, out%used, out%text)
   endselect
   endsubroutine put_plain_text

   function first_heading_text(doc, slots) result(text)
   !< The plain text of the first heading of a document (empty if none): its texts, code spans and line breaks, in
   !< document order.
   type(markdown_document), intent(in) :: doc      !< Document.
   type(extension_slot),    intent(in) :: slots(:) !< Extensions of the options.
   character(:), allocatable           :: text     !< Text.
   character(:), allocatable           :: msg      !< Message of the walk.
   integer(I4P)                        :: node     !< Current node.
   integer(I4P)                        :: event    !< Current event.
   integer(I4P)                        :: ierr     !< Status of the walk.
   integer(I4P)                        :: heading  !< The heading, once found.

   text = ''
   msg = ''
   node = 0_I4P
   event = EVENT_NONE
   heading = 0_I4P
   do
      call walk_step(doc, slots, doc%root(), node, event, ierr, msg)
      if (ierr /= BARUCH_OK .or. node == 0_I4P) exit
      if (heading == 0_I4P) then
         if (event == EVENT_ENTER_BLOCK .and. node_kind_trusted(doc, node) == NODE_HEADING) heading = node
      elseif (node == heading) then
         exit
      elseif (event == EVENT_TEXT) then
         select case(node_kind_trusted(doc, node))
         case(NODE_SOFTBREAK, NODE_LINEBREAK)
            text = text//' '
         case(NODE_HTML_INLINE)
         case default
            text = text//literal_trusted(doc, node)
         endselect
      endif
   enddo
   endfunction first_heading_text

   pure function text_escapes() result(escapes)
   !< The escapes of HTML text, as `escape_html`: `&`, `<`, `>`, `"` as character references, every other byte kept.
   type(byte_escapes) :: escapes !< Escapes.

   escapes%text = '&amp;&lt;&gt;&quot;'
   escapes%first(iachar('&')) = 1_I4P
   escapes%last(iachar('&')) = 5_I4P
   escapes%first(iachar('<')) = 6_I4P
   escapes%last(iachar('<')) = 9_I4P
   escapes%first(iachar('>')) = 10_I4P
   escapes%last(iachar('>')) = 13_I4P
   escapes%first(iachar('"')) = 14_I4P
   escapes%last(iachar('"')) = 19_I4P
   endfunction text_escapes

   pure function href_escapes() result(escapes)
   !< The escapes of a destination, as `escape_href`: letters, digits and `-_.+!*(),%#@?=;:/$~` kept, `&` as `&amp;`,
   !< `'` as `&#x27;`, every other byte as `%XX` (upper case).
   type(byte_escapes)      :: escapes !< Escapes.
   character(*), parameter :: HEX = '0123456789ABCDEF' !< Hexadecimal digits.
   integer(I4P)            :: c       !< Byte value.

   allocate(character(256 * 3 + 11) :: escapes%text)
   do c=0_I4P, 255_I4P
      escapes%text(3*c+1:3*c+3) = '%'//HEX(c/16+1:c/16+1)//HEX(mod(c, 16_I4P)+1:mod(c, 16_I4P)+1)
      select case(c)
      case(33_I4P, 35_I4P:37_I4P, 40_I4P:59_I4P, 61_I4P, 63_I4P:90_I4P, 95_I4P, 97_I4P:122_I4P, 126_I4P) ! kept
      case default
         escapes%first(c) = 3_I4P * c + 1_I4P
         escapes%last(c) = 3_I4P * c + 3_I4P
      endselect
   enddo
   escapes%text(769:779) = '&amp;&#x27;'
   escapes%first(38) = 769_I4P
   escapes%last(38) = 773_I4P
   escapes%first(39) = 774_I4P
   escapes%last(39) = 779_I4P
   endfunction href_escapes

   function in_tight_list(doc, n) result(tight)
   !< True for a paragraph whose grandparent is a tight list (its `<p>` is not written).
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: n     !< Paragraph.
   logical                             :: tight !< Result.
   integer(I4P)                        :: g     !< Grandparent.

   tight = .false.
   if (parent_trusted(doc, n) == 0_I4P) return
   g = parent_trusted(doc, parent_trusted(doc, n))
   if (g == 0_I4P) return
   if (node_kind_trusted(doc, g) == NODE_LIST) tight = list_tight_trusted(doc, g)
   endfunction in_tight_list

   function heading_level(doc, n) result(level)
   !< The level of a heading, 1 to 6 (a heading built by hand with no level is written as level 1).
   type(markdown_document), intent(in) :: doc   !< Document.
   integer(I4P),            intent(in) :: n     !< Heading.
   integer(I4P)                        :: level !< Level.

   level = max(1_I4P, min(6_I4P, heading_level_trusted(doc, n)))
   endfunction heading_level

   pure function istr(i) result(s)
   !< Return an integer as text, no blanks: the digits written from the last, with no internal `write` (a formatted
   !< write is a runtime call and its unit set up, for a few bytes).
   integer(I4P), intent(in)  :: i      !< Integer.
   character(:), allocatable :: s      !< Text.
   character(*), parameter   :: DIGITS = '0123456789' !< Decimal digits.
   character(11)             :: buf    !< The text, from its end: -2147483648 at most.
   integer(I4P)              :: v      !< The value left, kept <= 0 (-huge - 1 has no positive).
   integer(I4P)              :: d      !< Digit.
   integer                   :: p      !< First byte of the text in `buf`.

   v = i
   if (v > 0_I4P) v = -v
   p = len(buf) + 1
   do
      d = -mod(v, 10_I4P)
      p = p - 1
      buf(p:p) = DIGITS(d+1:d+1)
      v = v / 10_I4P
      if (v == 0_I4P) exit
   enddo
   if (i < 0_I4P) then
      p = p - 1
      buf(p:p) = '-'
   endif
   s = buf(p:)
   endfunction istr

   subroutine put(self, bytes)
   !< Append bytes, the buffer doubled when full.
   class(html_buffer), intent(inout) :: self  !< Buffer.
   character(*),       intent(in)    :: bytes !< Bytes.
   character(:), allocatable         :: grown !< Grown buffer.
   integer(I4P)                      :: need  !< Bytes needed.

   need = self%used + len(bytes, kind=I4P)
   if (need > len(self%chars, kind=I4P)) then
      allocate(character(max(need, 2_I4P * len(self%chars, kind=I4P))) :: grown)
      grown(1:self%used) = self%chars(1:self%used)
      self%chars = grown ! not move_alloc: nvfortran 26.9 loses a deferred length through it (LOG, step 1.1)
   endif
   self%chars(self%used+1:need) = bytes
   self%used = need
   endsubroutine put

   subroutine put_escaped(self, text)
   !< Append a text HTML-escaped as `escape_html` returns it, with no intermediate string: each run of bytes the escaping
   !< keeps is appended at once, each of `&<>"` as its character reference.
   class(html_buffer), intent(inout) :: self !< Buffer.
   character(*),       intent(in)    :: text !< Text.
   integer(I4P)                      :: i    !< Position in `text`.
   integer(I4P)                      :: a    !< First byte of the run kept.
   integer(I4P)                      :: c    !< Byte value.

   ! the bytes are compared as integers (a comparison of characters is a runtime call with some compilers, ifx); the
   ! four escaped bytes are below 63, so letters and most punctuation take one comparison
   a = 1_I4P
   do i=1, len(text, kind=I4P)
      c = iachar(text(i:i), kind=I4P)
      if (c > 62_I4P) cycle
      select case(c)
      case(34_I4P) ! `"`
         if (i > a) call self%put(text(a:i-1_I4P))
         call self%put('&quot;')
      case(38_I4P) ! `&`
         if (i > a) call self%put(text(a:i-1_I4P))
         call self%put('&amp;')
      case(60_I4P) ! `<`
         if (i > a) call self%put(text(a:i-1_I4P))
         call self%put('&lt;')
      case(62_I4P) ! `>`
         if (i > a) call self%put(text(a:i-1_I4P))
         call self%put('&gt;')
      case default
         cycle
      endselect
      a = i + 1_I4P
   enddo
   if (a <= len(text, kind=I4P)) call self%put(text(a:))
   endsubroutine put_escaped

   subroutine cr(self)
   !< Append a line feed unless the output is empty or already ends with one.
   class(html_buffer), intent(inout) :: self !< Buffer.

   if (self%used == 0_I4P) return
   if (self%chars(self%used:self%used) /= LF) call self%put(LF)
   endsubroutine cr
endmodule baruch_html
