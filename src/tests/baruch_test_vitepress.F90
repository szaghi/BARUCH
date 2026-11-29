!< BARUCH test: the VitePress extensions and the md4c underline, beyond the suites' fixtures (plan phase 6).
program baruch_test_vitepress
!< BARUCH test: the VitePress extensions and the md4c underline, beyond the suites' fixtures (plan phase 6).
!<
!< Each extension is registered alone (a parse with it disabled reads CommonMark) and checked where the fixtures say
!< little: the tree it builds (kinds, slots, attributes, structure), the walk events, the Markdown written for trees
!< built by hand, and round trips in both styles of inputs that test the writer.
!<
!< Containers (step 6.1): the container and its type, a box's title as a block of inline content, the literal of a
!< `v-pre` container; walk events; a container nested in one with as many colons written with more outside; the tab ids
!< of two code groups numbered in document order; round trips of nesting, lists, quotes, code groups. The code groups'
!< cost is linear (szaghi/BARUCH#7): a document of 400 groups (each with 100 paragraphs after it) loaded, parsed and
!< rendered, best of 5 (`system_clock`, the measurements in turn), grows from the document of 200 at most 1.1 times
!< as much as the same documents read as CommonMark (2.2 for a growth of 2: 3.5 at the most when each group numbered
!< its tabs by a walk from the root); a ratio above it is measured again, up to 3 attempts, as the pathological
!< inputs are (a load from another process stretches one measurement, a quadratic cost fails them all).
!<
!< Math (step 6.2): the inline and display nodes and their literals, an empty `$$` left as text, a `$` of text escaped
!< when written, a display block built by hand written on lines of its own; round trips with the containers, and in a
!< table cell (its pipes escaped).
!<
!< Front matter (step 6.3): the block, its literal and the text around its delimiters; no HTML; written byte for byte;
!< only on the first line; a first thematic break and a first text starting with `---` written so that they do not
!< read back as front matter.
!<
!< Heading anchors (step 6.4): the anchor node and the heading's `id` attribute, the text before it trimmed; the HTML;
!< braces with more than an id left as text; an escaped brace written escaped; round trips.
!<
!< Attributes (step 6.5): the attributes node and the attributes of the element, block or item (classes joined); the
!< HTML of an image with its alt text plain; with the anchors (the anchor first); escaped braces; round trips.
!<
!< Imports (step 6.6): a snippet's and an include's attributes, never resolved; a snippet after a paragraph line is
!< its text, an include interrupts it; written back byte for byte, a snippet after a paragraph after a blank line.
!<
!< Table of contents (step 6.7): the toc node; its HTML from the headings (levels 2 and 3, nesting, explicit ids,
!< slugs of accented titles and of titles with punctuation and digits); an escaped marker written escaped.
!<
!< Fence titles (step 6.8): the title and language attributes of a fenced code block, none for an indented one; the
!< HTML without the title; the code group's tab from the same title; round trips.
!<
!< Underline (step 6.9, md4c's dialect): `_` emphasis an underline, `_` strong two, `*` unchanged; the HTML; CommonMark
!< without it; round trips.
use baruch
use penf, only : I4P, I8P, R8P
implicit none
character, parameter :: LF = achar(10) !< Line feed.
character, parameter :: BS = achar(92) !< Backslash (not a literal: nvfortran reads it as an escape).
integer              :: failures       !< Failed checks.
type :: text
   character(:), allocatable :: s !< A string (an array of strings of their own lengths).
endtype text

failures = 0
call test_container
call test_container_linear
call test_math
call test_frontmatter
call test_anchor
call test_attrs
call test_import
call test_toc
call test_fence_title
call test_underline
if (failures > 0) then
   print '(A,I0,A)', 'baruch_test_vitepress: ', failures, ' failure(s)'
   error stop 1
endif
print '(A)', 'baruch_test_vitepress: ok'

contains
   subroutine test_container()
   !< Containers: the tree, the walk, nesting written, code group ids, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: containers.
   type(markdown_options)    :: plain    !< Options: CommonMark.
   integer(I4P)              :: box      !< A container.
   integer(I4P)              :: title    !< Its title.
   integer(I4P)              :: inner    !< A container inside.
   integer(I4P)              :: para     !< A paragraph.
   integer(I4P)              :: node     !< Walk position.
   integer(I4P)              :: event    !< Walk event.
   integer(I4P)              :: blocks   !< Block events of containers and titles.
   character(:), allocatable :: markdown !< Written.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_container_extension())
   call check(options%is_enabled('container'), 'container: registered as "container"')
   call doc%load('::: warning Mind *this*'//LF//'Body.'//LF//':::'//LF//LF//'::: v-pre ignored'//LF//':::'//LF)
   call options%parse(doc)
   box = doc%first_child(doc%root())
   call check(doc%node_kind(box) == NODE_VP_CONTAINER .and. doc%kind_name(NODE_VP_CONTAINER) == 'container', &
              'container: kind')
   call check(doc%int_slot(box, SLOT_VP_CONTAINER_TYPE) == VP_CONTAINER_WARNING, 'container: warning')
   title = doc%first_child(box)
   call check(doc%node_kind(title) == NODE_VP_CONTAINER_TITLE, 'container: the title first')
   call check(doc%node_kind(doc%last_child(title)) == NODE_EMPH, 'container: the title is inline Markdown')
   call check(doc%node_kind(doc%next_sibling(title)) == NODE_PARAGRAPH, 'container: then the content')
   box = doc%next_sibling(box)
   call check(doc%int_slot(box, SLOT_VP_CONTAINER_TYPE) == VP_CONTAINER_V_PRE .and. doc%literal(box) == 'ignored' &
              .and. doc%first_child(box) == 0, 'container: v-pre keeps its literal, no title')
   node = 0
   event = EVENT_NONE
   blocks = 0
   do
      call options%walk(doc, node, event)
      if (node == 0) exit
      if (doc%node_kind(node) == NODE_VP_CONTAINER .or. doc%node_kind(node) == NODE_VP_CONTAINER_TITLE) then
         if (event == EVENT_ENTER_BLOCK .or. event == EVENT_LEAVE_BLOCK) blocks = blocks + 1
      endif
   enddo
   call check(blocks == 2 * 3, 'container: walked as blocks')
   call plain%parse(doc)
   call check(doc%node_kind(doc%first_child(doc%root())) == NODE_PARAGRAPH, 'container: CommonMark reads a paragraph')
   ! a container inside one, both built by hand (no source): written with more colons outside
   call doc%initialize()
   call options%register_kinds(doc)
   box = doc%new_node(NODE_VP_CONTAINER)
   call doc%set_int_slot(box, SLOT_VP_CONTAINER_TYPE, VP_CONTAINER_TIP)
   inner = doc%new_node(NODE_VP_CONTAINER)
   call doc%set_int_slot(inner, SLOT_VP_CONTAINER_TYPE, VP_CONTAINER_INFO)
   para = doc%new_node(NODE_PARAGRAPH)
   node = doc%new_node(NODE_TEXT)
   call doc%set_literal(node, 'x')
   call doc%append_child(para, node)
   call doc%append_child(inner, para)
   call doc%append_child(box, inner)
   call doc%append_child(doc%root(), box)
   call options%write_markdown(doc, markdown)
   call check(markdown == ':::: tip'//LF//'::: info'//LF//'x'//LF//':::'//LF//'::::'//LF, &
              'container: nested, written "'//markdown//'"')
   ! two code groups: the tab ids go on from the first
   call doc%load('::: code-group'//LF//'```js [a.js]'//LF//'a'//LF//'```'//LF//':::'//LF//LF//'::: code-group'//LF// &
                 '```sh'//LF//'b'//LF//'```'//LF//':::'//LF)
   call options%parse(doc)
   call options%render_html(doc, html)
   call check(index(html, 'name="group-2" id="tab-2" checked><label data-title="sh" for="tab-2">sh</label>') > 0, &
              'container: the second group, tab 2: "'//html//'"')
   call check_roundtrip('::: tip'//LF//'::: warning'//LF//'x'//LF//':::'//LF//'after'//LF//':::'//LF, &
                        'container: a closing line closes both')
   call check_roundtrip(':::: details *Open* me'//LF//'::: info'//LF//'- a'//LF//'- b'//LF//':::'//LF//'::::'//LF// &
                        'x'//LF, 'container: nested, a list')
   call check_roundtrip('- item'//LF//LF//'  ::: danger'//LF//'  > quote'//LF//'  lazy'//LF//'  :::'//LF// &
                        '- next'//LF, 'container: in a list item, a lazy line')
   call check_roundtrip('text'//LF//'::: code-group'//LF//'```js [a.js]'//LF//':::'//LF//'```'//LF//':::'//LF, &
                        'container: interrupts a paragraph, closed in a fence')
   endsubroutine test_container

   subroutine test_container_linear()
   !< Code groups: twice the groups, at most 1.1 times the growth of the CommonMark-only parse and render of the same
   !< documents, 2.2 for a CommonMark growth of 2 (szaghi/BARUCH#7).
   integer, parameter        :: ATTEMPTS = 3 !< Measurements before a ratio is a failure.
   real(R8P), parameter      :: MAX_RATIO = 1.1_R8P !< Largest growth allowed, relative to CommonMark's.
   character(:), allocatable :: piece    !< A group and the 100 paragraphs after it.
   character(:), allocatable :: html     !< Rendered.
   type(text)                :: markdown(2) !< The documents of 200 and 400 groups.
   real(R8P)                 :: t(2,2)   !< Best times (s): 200 and 400 groups, CommonMark only and containers.
   real(R8P)                 :: ratio    !< Growth with the containers over growth without.
   integer                   :: a        !< Attempt.
   integer                   :: s        !< Size.
   integer                   :: e        !< 1: CommonMark only, 2: containers.
   integer                   :: r        !< Repetition.
   integer(I8P)              :: t0, t1, rate !< Clock.
   character(16)             :: buf(3)   !< The ratios as text.

   piece = '::: code-group'//LF//LF//'```sh [a]'//LF//'echo a'//LF//'```'//LF//LF//'```sh [b]'//LF//'echo b'//LF// &
           '```'//LF//LF//':::'//LF//LF//repeat('Paragraph with some words in it.'//LF//LF, 100)
   markdown(1)%s = repeat(piece, 200)
   markdown(2)%s = repeat(piece, 400)
   do a=1, ATTEMPTS
      t = huge(1._R8P)
      do r=1, 5 ! the four measurements in turn: a load from another process stretches them all
         do e=1, 2
            do s=1, 2
               call system_clock(t0, rate)
               call load_parse_render(markdown(s)%s, e == 2, html)
               call system_clock(t1)
               t(s, e) = min(t(s, e), real(t1 - t0, R8P) / real(rate, R8P))
            enddo
         enddo
      enddo
      ratio = (t(2, 2) / max(t(1, 2), 1.e-9_R8P)) / (t(2, 1) / max(t(1, 1), 1.e-9_R8P))
      if (ratio <= MAX_RATIO) exit
   enddo
   call check(index(html, '<input type="radio" name="group-400" id="tab-799" checked><label data-title="a" '// &
                          'for="tab-799">a</label><input type="radio" name="group-400" id="tab-800" ><label '// &
                          'data-title="b" for="tab-800">b</label>') > 0,                                      &
              'container: the last of 400 groups, tabs 799-800')
   write(buf(1), '(F16.2)') t(2, 2) / max(t(1, 2), 1.e-9_R8P)
   write(buf(2), '(F16.2)') t(2, 1) / max(t(1, 1), 1.e-9_R8P)
   write(buf(3), '(F16.2)') ratio
   call check(ratio <= MAX_RATIO, 'container: 400 code groups take '//trim(adjustl(buf(1)))//' times 200, '// &
              'CommonMark '//trim(adjustl(buf(2)))//' times: '//trim(adjustl(buf(3)))//' (at most 1.1)')
   endsubroutine test_container_linear

   subroutine load_parse_render(markdown, containers, html)
   !< Load, parse and render a source, with the containers or CommonMark only (the timed work).
   character(*),              intent(in)  :: markdown   !< Markdown.
   logical,                   intent(in)  :: containers !< Register the containers.
   character(:), allocatable, intent(out) :: html       !< HTML.
   type(markdown_document)                :: doc        !< Document.
   type(markdown_options)                 :: options    !< Options.

   if (containers) call options%register(vp_container_extension())
   call doc%load(markdown)
   call options%parse(doc)
   call options%render_html(doc, html)
   endsubroutine load_parse_render

   subroutine test_math()
   !< Math: the tree, text dollars, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: math.
   integer(I4P)              :: para     !< A paragraph.
   integer(I4P)              :: node     !< A node.
   character(:), allocatable :: markdown !< Written.

   call options%register(vp_math_extension())
   call check(options%is_enabled('math'), 'math: registered as "math"')
   call doc%load('a $x^2$ b $$ c'//LF//LF//'$$'//LF//'y'//LF//'$$'//LF)
   call options%parse(doc)
   para = doc%first_child(doc%root())
   node = doc%next_sibling(doc%first_child(para))
   call check(doc%node_kind(node) == NODE_VP_MATH_INLINE .and. doc%literal(node) == 'x^2', 'math: inline')
   call check(doc%node_kind(doc%next_sibling(node)) == NODE_TEXT, 'math: then text')
   node = doc%next_sibling(para)
   call check(doc%node_kind(node) == NODE_VP_MATH_DISPLAY .and. doc%literal(node) == 'y'//LF, 'math: display')
   node = doc%last_child(para)
   do while (node /= 0)
      call check(doc%node_kind(node) == NODE_TEXT .or. doc%node_kind(node) == NODE_VP_MATH_INLINE, &
                 'math: the empty $$ is text')
      node = doc%prev_sibling(node)
   enddo
   call doc%load(BS//'$a$ costs'//LF)
   call options%parse(doc)
   call check(doc%node_kind(doc%first_child(doc%first_child(doc%root()))) == NODE_TEXT, 'math: escaped, text')
   call options%write_markdown(doc, markdown)
   call check(markdown == BS//'$a'//BS//'$ costs'//LF, 'math: dollars of text escaped "'//markdown//'"')
   call doc%initialize()
   call options%register_kinds(doc)
   node = doc%new_node(NODE_VP_MATH_DISPLAY)
   call doc%set_literal(node, 'a'//LF//'b')
   call doc%append_child(doc%root(), node)
   call options%write_markdown(doc, markdown)
   call check(markdown == '$$'//LF//'a'//LF//'b$$'//LF, 'math: built, written "'//markdown//'"')
   call check_roundtrip('::: tip $x$ in a title'//LF//'$$ a'//LF//'b $$'//LF//':::'//LF//'Text $a'//BS// &
                        '$b$ and $c$5.'//LF, 'math: with containers', 'container,math')
   call check_roundtrip('- $$'//LF//'  x'//LF//LF//'> $$z$$'//LF//'para'//LF//'$$'//LF//'q'//LF, &
                        'math: in containers, unclosed', 'math')
   call check_roundtrip('| a | b |'//LF//'| - | - |'//LF//'| x | $'//BS//'|y'//BS//'|$ z |'//LF, &
                        'math: pipes in a table cell', 'table,math')
   endsubroutine test_math

   subroutine test_frontmatter()
   !< Front matter: the tree, the HTML, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: front matter.
   integer(I4P)              :: fm       !< The front matter.
   character(:), allocatable :: markdown !< Written.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_frontmatter_extension())
   call check(options%is_enabled('frontmatter'), 'frontmatter: registered as "frontmatter"')
   call doc%load('---yaml'//LF//'title: A'//LF//LF//'b: 1'//LF//'--- '//LF//'# A'//LF)
   call options%parse(doc)
   fm = doc%first_child(doc%root())
   call check(doc%node_kind(fm) == NODE_VP_FRONTMATTER .and. doc%literal(fm) == 'title: A'//LF//LF//'b: 1'//LF, &
              'frontmatter: the block and its lines')
   call check(doc%string_slot(fm, STRING_VP_FRONTMATTER_LANGUAGE) == 'yaml' .and. &
              doc%string_slot(fm, STRING_VP_FRONTMATTER_CLOSING) == ' ', 'frontmatter: around the delimiters')
   call check(doc%node_kind(doc%next_sibling(fm)) == NODE_HEADING, 'frontmatter: then the page')
   call options%render_html(doc, html)
   call check(html == '<h1>A</h1>'//LF, 'frontmatter: no HTML "'//html//'"')
   call options%write_markdown(doc, markdown, canonical=.true.)
   call check(markdown(1:28) == '---yaml'//LF//'title: A'//LF//LF//'b: 1'//LF//'--- '//LF, &
              'frontmatter: written byte for byte "'//markdown//'"')
   call doc%load('# A'//LF//LF//'---'//LF//'a: b'//LF//'---'//LF)
   call options%parse(doc)
   call check(doc%node_kind(doc%last_child(doc%root())) == NODE_HEADING, 'frontmatter: not past the first line')
   call check_roundtrip(LF//'---'//LF//'a: b'//LF//'---'//LF, 'frontmatter: a first thematic break', 'frontmatter')
   call check_roundtrip(BS//'---a'//LF//'b'//LF, 'frontmatter: a first text with ---', 'frontmatter')
   call check_roundtrip('---'//LF//'x: 1'//LF, 'frontmatter: never closed', 'frontmatter')
   endsubroutine test_frontmatter

   subroutine test_anchor()
   !< Heading anchors: the tree, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: anchors.
   integer(I4P)              :: h        !< A heading.
   integer(I4P)              :: anchor   !< Its anchor.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_anchor_extension())
   call check(options%is_enabled('anchor'), 'anchor: registered as "anchor"')
   call doc%load('## Custom *anchors*  {#my-anchor}'//LF//LF//'# Not {.c}'//LF)
   call options%parse(doc)
   h = doc%first_child(doc%root())
   anchor = doc%last_child(h)
   call check(doc%node_kind(anchor) == NODE_VP_ANCHOR .and. doc%literal(anchor) == 'my-anchor', 'anchor: the node')
   call check(doc%attribute(h, 'id') == 'my-anchor', 'anchor: the heading''s id')
   call check(doc%literal(doc%first_child(h)) == 'Custom ' .and. doc%node_kind(doc%prev_sibling(anchor)) == NODE_EMPH, &
              'anchor: the text before it')
   call check(doc%node_kind(doc%last_child(doc%next_sibling(h))) == NODE_TEXT, 'anchor: a class is not an anchor')
   call options%render_html(doc, html)
   call check(html == '<h2 id="my-anchor">Custom <em>anchors</em></h2>'//LF//'<h1>Not {.c}</h1>'//LF, &
              'anchor: HTML "'//html//'"')
   call check_roundtrip('# A {#a}'//LF//'B{#b}'//LF//'---'//LF//'# C '//BS//'{#c}'//LF//'# {#d}'//LF, &
                        'anchor: forms', 'anchor')
   call check_roundtrip('::: tip'//LF//'## In a box { #box }'//LF//':::'//LF, 'anchor: in a container', &
                        'container,anchor')
   endsubroutine test_anchor

   subroutine test_attrs()
   !< Attributes: the tree, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: attributes.
   type(markdown_options)    :: both     !< Options: anchors, then attributes.
   integer(I4P)              :: para     !< A paragraph.
   integer(I4P)              :: img      !< An image.
   integer(I4P)              :: item     !< A list item.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_attrs_extension())
   call check(options%is_enabled('attrs'), 'attrs: registered as "attrs"')
   call doc%load('![A *b*](/f.svg "t"){.figure .wide width=300} after {#p}'//LF//LF//'- item {.li}'//LF)
   call options%parse(doc)
   para = doc%first_child(doc%root())
   img = doc%first_child(para)
   call check(doc%node_kind(img) == NODE_IMAGE .and. doc%attribute(img, 'class') == 'figure wide' .and. &
              doc%attribute(img, 'width') == '300', 'attrs: the image''s attributes')
   call check(doc%node_kind(doc%next_sibling(img)) == NODE_VP_ATTRS, 'attrs: the node after the image')
   call check(doc%attribute(para, 'id') == 'p' .and. doc%node_kind(doc%last_child(para)) == NODE_VP_ATTRS, &
              'attrs: the paragraph''s')
   item = doc%first_child(doc%next_sibling(para))
   call check(doc%attribute(item, 'class') == 'li' .and. doc%attributes_number(doc%first_child(item)) == 0, &
              'attrs: the item''s, not its paragraph''s')
   call options%render_html(doc, html)
   call check(index(html, '<p id="p"><img src="/f.svg" alt="A b" title="t" class="figure wide" width="300" />'// &
                    ' after</p>') == 1 .and. index(html, '<li class="li">item</li>') > 0, 'attrs: HTML "'//html//'"')
   call both%register(vp_anchor_extension())
   call both%register(vp_attrs_extension())
   call doc%load('# A {#a}'//LF//'# B {#b .c}'//LF)
   call both%parse(doc)
   call check(doc%node_kind(doc%last_child(doc%first_child(doc%root()))) == NODE_VP_ANCHOR .and. &
              doc%node_kind(doc%last_child(doc%last_child(doc%root()))) == NODE_VP_ATTRS, 'attrs: after the anchors')
   call both%render_html(doc, html)
   call check(html == '<h1 id="a">A</h1>'//LF//'<h1 id="b" class="c">B</h1>'//LF, 'attrs: with anchors "'//html//'"')
   call check_roundtrip('*a*{.x}{#y} b'//BS//'{.c} `c` {.d}'//LF//LF//'x '//BS//'{.e}'//LF//LF//'- one {.o}'//LF// &
                        '- two'//LF, 'attrs: forms', 'attrs')
   call check_roundtrip('::: tip Box {.t}'//LF//'# H {#h .k}'//LF//'$m${.z}'//LF//':::'//LF, &
                        'attrs: with the other extensions', 'container,math,anchor,attrs')
   endsubroutine test_attrs

   subroutine test_import()
   !< Imports: the tree, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: imports.
   integer(I4P)              :: node     !< A node.
   integer(I4P)              :: para     !< A paragraph.
   character(:), allocatable :: markdown !< Written.

   call options%register(vp_import_extension())
   call check(options%is_enabled('import'), 'import: registered as "import"')
   call doc%load('<<< @/src/a.f90#init{2,4-5 fortran} [The init]'//LF//'<!-- @include: ./part.md#usage{3,} -->'//LF// &
                 'Text'//LF//'<<< @/b.f90'//LF//'<!--@include: ./c.md-->'//LF)
   call options%parse(doc)
   node = doc%first_child(doc%root())
   call check(doc%node_kind(node) == NODE_VP_SNIPPET .and. doc%attribute(node, 'path') == '@/src/a.f90' .and. &
              doc%attribute(node, 'region') == 'init' .and. doc%attribute(node, 'lines') == '2,4-5' .and. &
              doc%attribute(node, 'lang') == 'fortran' .and. doc%attribute(node, 'title') == 'The init', &
              'import: the snippet''s options')
   node = doc%next_sibling(node)
   call check(doc%node_kind(node) == NODE_VP_INCLUDE .and. doc%attribute(node, 'path') == './part.md' .and. &
              doc%attribute(node, 'region') == 'usage' .and. doc%attribute(node, 'lines') == '3,', &
              'import: the include''s path, region, range')
   para = doc%next_sibling(node)
   call check(doc%node_kind(para) == NODE_PARAGRAPH .and. doc%children_number(para) == 3, &
              'import: a snippet line after a paragraph line is its text')
   call check(doc%node_kind(doc%next_sibling(para)) == NODE_VP_INCLUDE, 'import: an include interrupts a paragraph')
   call doc%initialize()
   call options%register_kinds(doc)
   para = doc%new_node(NODE_PARAGRAPH)
   node = doc%new_node(NODE_TEXT)
   call doc%set_literal(node, 'p')
   call doc%append_child(para, node)
   call doc%append_child(doc%root(), para)
   node = doc%new_node(NODE_VP_SNIPPET)
   call doc%set_literal(node, '<<< @/x.f90')
   call doc%append_child(doc%root(), node)
   call options%write_markdown(doc, markdown)
   call check(markdown == 'p'//LF//LF//'<<< @/x.f90'//LF, 'import: a blank line before a snippet "'//markdown//'"')
   call check_roundtrip('- a'//LF//LF//'  <<< @/x.f90{2}'//LF//'> <!--@include: ./q.md-->'//LF//'::: tip'//LF// &
                        '<<< @/y.ts'//LF//':::'//LF, 'import: in containers', 'container,import')
   endsubroutine test_import

   subroutine test_toc()
   !< Table of contents: the tree, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: toc, anchors.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_toc_extension())
   call options%register(vp_anchor_extension())
   call check(options%is_enabled('toc'), 'toc: registered as "toc"')
   call doc%load('[[TOC]]'//LF//LF//'## Façade -- élan {#f}'//LF//'### 2nd: a/b'//LF//'#### deep'//LF// &
                 '## Ø & “q”'//LF)
   call options%parse(doc)
   call check(doc%node_kind(doc%first_child(doc%root())) == NODE_VP_TOC, 'toc: the node')
   call options%render_html(doc, html)
   call check(index(html, '<nav class="table-of-contents"><ul><li><a href="#f">Façade -- élan</a><ul><li>'// &
                    '<a href="#_2nd-a-b">2nd: a/b</a></li></ul></li><li><a href="#ø-amp-q">Ø &amp; “q”</a>'// &
                    '</li></ul></nav>') == 1, 'toc: HTML "'//html//'"')
   call check_roundtrip('a'//LF//BS//'[[toc]] b'//LF//LF//'[[toc]] x'//LF//LF//'## h'//LF, 'toc: escaped and not', 'toc')
   endsubroutine test_toc

   subroutine test_fence_title()
   !< Fence titles: the attributes, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: fence titles, containers.
   integer(I4P)              :: code     !< A code block.
   character(:), allocatable :: html     !< Rendered.

   call options%register(vp_fence_title_extension())
   call options%register(vp_container_extension())
   call check(options%is_enabled('fence_title'), 'fence_title: registered as "fence_title"')
   call doc%load('::: code-group'//LF//'```ts[config.ts] x'//LF//'a < b'//LF//'```'//LF//':::'//LF//LF// &
                 '    ```js [no]'//LF)
   call options%parse(doc)
   code = doc%next_sibling(doc%first_child(doc%root()))
   call check(doc%node_kind(code) == NODE_CODE_BLOCK .and. doc%attributes_number(code) == 0, &
              'fence_title: not an indented block''s')
   code = doc%first_child(doc%first_child(doc%root()))
   call check(doc%attribute(code, 'title') == 'config.ts' .and. doc%attribute(code, 'language') == 'ts' .and. &
              doc%info(code) == 'ts[config.ts] x', 'fence_title: title, language, info string unchanged')
   call options%render_html(doc, html)
   call check(index(html, 'for="tab-1">config.ts</label></div><div class="blocks">'//LF// &
                    '<pre><code class="language-ts">a &lt; b'//LF//'</code></pre>') > 0, 'fence_title: HTML "'//html//'"')
   call check_roundtrip('```js [a.js]'//LF//'x'//LF//'```'//LF//'~~~ [t]'//LF//'y'//LF//'~~~'//LF, &
                        'fence_title: forms', 'fence_title')
   endsubroutine test_fence_title

   subroutine test_underline()
   !< Underline: the tree, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: underline.
   type(markdown_options)    :: plain    !< Options: CommonMark.
   integer(I4P)              :: para     !< A paragraph.
   integer(I4P)              :: u        !< An underline.
   character(:), allocatable :: html     !< Rendered.

   call options%register(md4c_underline_extension())
   call check(options%is_enabled('underline'), 'underline: registered as "underline"')
   call doc%load('_a_ __b__ *c* x_y_z'//LF)
   call options%parse(doc)
   para = doc%first_child(doc%root())
   u = doc%first_child(para)
   call check(doc%node_kind(u) == NODE_MD4C_UNDERLINE .and. doc%node_kind(doc%first_child(u)) == NODE_TEXT, &
              'underline: _a_ one underline')
   u = doc%next_sibling(doc%next_sibling(u))
   call check(doc%node_kind(u) == NODE_MD4C_UNDERLINE .and. doc%node_kind(doc%first_child(u)) == NODE_MD4C_UNDERLINE, &
              'underline: __b__ two')
   call options%render_html(doc, html)
   call check(html == '<p><u>a</u> <u><u>b</u></u> <em>c</em> x_y_z</p>'//LF, 'underline: HTML "'//html//'"')
   call plain%parse(doc)
   call plain%render_html(doc, html)
   call check(html == '<p><em>a</em> <strong>b</strong> <em>c</em> x_y_z</p>'//LF, 'underline: CommonMark without it')
   call check_roundtrip('_a *b* c_ ___d___ e__f__g'//LF//'- _item_'//LF, 'underline: forms', 'underline')
   endsubroutine test_underline

   subroutine register(options, names)
   !< Register the extensions named in a comma-separated list.
   type(markdown_options), intent(inout) :: options !< Options.
   character(*),           intent(in)    :: names   !< Names.

   if (index(','//names//',', ',table,') > 0) call options%register(gfm_table_extension())
   if (index(','//names//',', ',container,') > 0) call options%register(vp_container_extension())
   if (index(','//names//',', ',math,') > 0) call options%register(vp_math_extension())
   if (index(','//names//',', ',frontmatter,') > 0) call options%register(vp_frontmatter_extension())
   if (index(','//names//',', ',anchor,') > 0) call options%register(vp_anchor_extension())
   if (index(','//names//',', ',attrs,') > 0) call options%register(vp_attrs_extension())
   if (index(','//names//',', ',import,') > 0) call options%register(vp_import_extension())
   if (index(','//names//',', ',toc,') > 0) call options%register(vp_toc_extension())
   if (index(','//names//',', ',fence_title,') > 0) call options%register(vp_fence_title_extension())
   if (index(','//names//',', ',underline,') > 0) call options%register(md4c_underline_extension())
   endsubroutine register

   subroutine check_roundtrip(markdown, what, names)
   !< Parse with the extensions named (default: containers), write back in both styles, read back: equal trees.
   character(*), intent(in)           :: markdown !< Input.
   character(*), intent(in)           :: what     !< What is checked.
   character(*), intent(in), optional :: names    !< Extensions, comma-separated.
   type(markdown_document)            :: doc      !< Document.
   type(markdown_document)            :: again    !< Read back.
   type(markdown_options)             :: options  !< Options.
   character(:), allocatable          :: out      !< Markdown.
   character(:), allocatable          :: diff     !< Difference.
   integer                            :: style    !< Recorded, canonical.

   if (present(names)) then
      call register(options, names)
   else
      call register(options, 'container')
   endif
   call doc%load(markdown)
   call options%parse(doc)
   do style=1, 2
      call options%write_markdown(doc, out, canonical=style == 2)
      call again%load(out)
      call options%parse(again)
      call check(doc%equal(again, difference=diff), what//merge(' (recorded) ', ' (canonical)', style == 1)// &
                 ': '//diff//' in "'//out//'"')
   enddo
   endsubroutine check_roundtrip

   subroutine check(condition, what)
   !< Count a failed check and say which.
   logical,      intent(in) :: condition !< Condition.
   character(*), intent(in) :: what      !< What is checked.

   if (.not. condition) then
      failures = failures + 1
      print '(A)', 'FAIL: '//what
   endif
   endsubroutine check
endprogram baruch_test_vitepress
