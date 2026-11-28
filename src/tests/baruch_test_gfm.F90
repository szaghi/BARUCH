!< BARUCH test: the GFM extensions, beyond the pinned spec examples (plan phase 5).
program baruch_test_gfm
!< BARUCH test: the GFM extensions, beyond the pinned spec examples (plan phase 5).
!<
!< Each extension is registered alone (a parse with it disabled reads CommonMark), and checked where the GFM spec's
!< examples say little: the tree it builds (kinds, slots, structure), the walk events, the HTML of inputs whose
!< cmark-gfm 0.29.0.gfm.14 output is copied here byte for byte, and the round trip in both styles of inputs that
!< test the writer (escapes, containers, the blank lines around the blocks).
!<
!< Tables (step 5.1): the tree (columns, header row, alignments in the cells, text of each cell); walk events (rows and
!< cells as blocks); a delimiter row `---` alone is the core's setext underline, `- | -` its list item; a table ends
!< at a line the core reads as a block; pipes escaped in a code span; a table in a tight list item after its text
!< stays tight; a paragraph after a table (built by hand) is not read back as its row.
!<
!< Strikethrough (step 5.2): cmark-gfm's rule of 3 on `~` runs (`~a~~b~` strikes `a~~b`), runs of three are text,
!< single and double tildes written back as the source wrote them, `~` in text escaped, inside a table; the one known
!< difference from cmark-gfm (an opener of another length is refused, the search goes on: `~a ~~b~`).
!<
!< Task lists (step 5.3): the marker node first in the item's paragraph, checked or not; what is not a marker (no
!< white space after it, escaped, not on the item's first line); a marker read as a defined shortcut link; the HTML
!< of cmark-gfm; written back as the source wrote it, a non-task's text escaped; round trips.
!<
!< Extended autolinks (step 5.4): www, URL and email links in text, the trailing punctuation left out, nothing found
!< in code, links or after a letter; core link nodes with `LINK_GFM_AUTOLINK` written back as their text; the HTML of
!< cmark-gfm; round trips with every GFM extension enabled.
!<
!< Alerts (step 5.5): the alert block and its type in place of the block quote, its content moved; the walk; the
!< Markdown written (the type as the source wrote it; a built alert starting with a list gets an empty `>` line);
!< round trips with every GFM extension enabled.
!<
!< Footnotes (step 5.6): the definitions numbered by first reference, moved to the end, the unreferenced one dropped;
!< reference ranks; the Markdown written (one-line and multi-line definitions, an escaped reference kept as text); the
!< HTML's back references; round trips with every GFM extension enabled.
use baruch
use penf, only : I4P
implicit none
character, parameter :: LF = achar(10) !< Line feed.
character, parameter :: BS = achar(92) !< Backslash (not a literal: nvfortran reads it as an escape).
integer              :: failures       !< Failed checks.

failures = 0
call test_table_tree
call test_table_html
call test_table_core_wins
call test_table_roundtrip
call test_table_built
call test_strikethrough
call test_tasklist
call test_autolink
call test_alert
call test_footnote
if (failures > 0) then
   print '(A,I0,A)', 'baruch_test_gfm: ', failures, ' failure(s)'
   error stop 1
endif
print '(A)', 'baruch_test_gfm: ok'

contains
   subroutine test_table_tree()
   !< A table's tree: kinds, columns, header flag, alignments, cell texts; the walk reports rows and cells as blocks.
   type(markdown_document)   :: doc     !< Document.
   type(markdown_options)    :: options !< Options: tables.
   type(markdown_options)    :: plain   !< Options: CommonMark.
   integer(I4P)              :: table   !< The table.
   integer(I4P)              :: row     !< A row.
   integer(I4P)              :: cell    !< A cell.
   integer(I4P)              :: node    !< Walk position.
   integer(I4P)              :: event   !< Walk event.
   integer(I4P)              :: blocks  !< Block events of rows and cells.
   integer(I4P)              :: stat    !< Status.
   character(:), allocatable :: errmsg  !< Message.

   call options%register(gfm_table_extension())
   call check(options%is_enabled('table'), 'table: registered as "table"')
   call doc%load('| a | b | c |'//LF//'|:--|:-:|--:|'//LF//'| 1 | 2 |'//LF)
   call options%parse(doc, stat=stat, errmsg=errmsg)
   call check(stat == BARUCH_OK, 'table: parse '//errmsg)
   table = doc%first_child(doc%root())
   call check(doc%node_kind(table) == NODE_GFM_TABLE .and. doc%kind_name(NODE_GFM_TABLE) == 'table', 'table: kind')
   call check(doc%int_slot(table, SLOT_GFM_TABLE_COLUMNS) == 3, 'table: 3 columns')
   call check(doc%children_number(table) == 2, 'table: 2 rows')
   row = doc%first_child(table)
   call check(doc%node_kind(row) == NODE_GFM_TABLE_ROW .and. doc%int_slot(row, SLOT_GFM_ROW_HEADER) == 1, &
              'table: the header row first')
   cell = doc%first_child(row)
   call check(doc%int_slot(cell, SLOT_GFM_CELL_ALIGN) == GFM_ALIGN_LEFT, 'table: left')
   call check(doc%literal(doc%first_child(cell)) == 'a', 'table: cell "a"')
   call check(doc%int_slot(doc%next_sibling(cell), SLOT_GFM_CELL_ALIGN) == GFM_ALIGN_CENTER, 'table: center')
   call check(doc%int_slot(doc%last_child(row), SLOT_GFM_CELL_ALIGN) == GFM_ALIGN_RIGHT, 'table: right')
   row = doc%last_child(table)
   call check(doc%int_slot(row, SLOT_GFM_ROW_HEADER) == 0 .and. doc%children_number(row) == 3, &
              'table: a body row of 3 cells')
   call check(doc%first_child(doc%last_child(row)) == 0, 'table: the missing cell is empty')
   call check(doc%source_slice(doc%span_first(table), doc%span_last(table)) == &
              '| a | b | c |'//LF//'|:--|:-:|--:|'//LF//'| 1 | 2 |', 'table: span from the header row')
   blocks = 0
   node = 0
   do
      call options%walk(doc, node, event)
      if (node == 0) exit
      if (doc%node_kind(node) == NODE_GFM_TABLE_ROW .or. doc%node_kind(node) == NODE_GFM_TABLE_CELL) then
         if (event == EVENT_ENTER_BLOCK .or. event == EVENT_LEAVE_BLOCK) blocks = blocks + 1
      endif
   enddo
   call check(blocks == 2 * (2 + 6), 'table: rows and cells walked as blocks')
   call plain%parse(doc)
   call check(doc%node_kind(doc%first_child(doc%root())) == NODE_PARAGRAPH, 'table: CommonMark reads a paragraph')
   endsubroutine test_table_tree

   subroutine test_table_html()
   !< The HTML of cmark-gfm 0.29.0.gfm.14, byte for byte.
   call check_html('| a | b |'//LF//'|:-|-:|'//LF//'| `x'//BS//'|y` | *z* '//BS//'| w |'//LF,      &
                   '<table>'//LF//'<thead>'//LF//'<tr>'//LF//'<th align="left">a</th>'//LF//              &
                   '<th align="right">b</th>'//LF//'</tr>'//LF//'</thead>'//LF//'<tbody>'//LF//'<tr>'//LF// &
                   '<td align="left"><code>x|y</code></td>'//LF//'<td align="right"><em>z</em> | w</td>'//LF// &
                   '</tr>'//LF//'</tbody>'//LF//'</table>'//LF, 'table: alignments, escaped pipes')
   call check_html('para'//LF//'| a |'//LF//'| :-: |'//LF//'| b |'//LF,                                    &
                   '<p>para</p>'//LF//'<table>'//LF//'<thead>'//LF//'<tr>'//LF//'<th align="center">a</th>'//LF// &
                   '</tr>'//LF//'</thead>'//LF//'<tbody>'//LF//'<tr>'//LF//'<td align="center">b</td>'//LF//     &
                   '</tr>'//LF//'</tbody>'//LF//'</table>'//LF, 'table: the paragraph keeps its first lines')
   call check_html('| a |'//LF//'| - |'//LF//'| x '//BS//BS//'| y |'//LF,                                   &
                   '<table>'//LF//'<thead>'//LF//'<tr>'//LF//'<th>a</th>'//LF//'</tr>'//LF//'</thead>'//LF// &
                   '<tbody>'//LF//'<tr>'//LF//'<td>x | y</td>'//LF//'</tr>'//LF//'</tbody>'//LF//      &
                   '</table>'//LF, 'table: a pipe after any backslash is in the cell')
   endsubroutine test_table_html

   subroutine test_table_core_wins()
   !< The core's block starts come first: setext underline, list item, a block ending the table.
   call check_html('a'//LF//'---'//LF, '<h2>a</h2>'//LF, 'table: --- is a setext underline')
   call check_html('a | b'//LF//'- | -'//LF, '<p>a | b</p>'//LF//'<ul>'//LF//'<li>| -</li>'//LF//'</ul>'//LF, &
                   'table: - | - is a list item')
   call check_html('| a |'//LF//'| - |'//LF//'> b'//LF,                                                     &
                   '<table>'//LF//'<thead>'//LF//'<tr>'//LF//'<th>a</th>'//LF//'</tr>'//LF//'</thead>'//LF// &
                   '</table>'//LF//'<blockquote>'//LF//'<p>b</p>'//LF//'</blockquote>'//LF, 'table: a quote ends it')
   call check_html('| a | b |'//LF//'| --- |'//LF//'| --- | --- |'//LF,                                &
                   '<p>| a | b |'//LF//'| --- |'//LF//'| --- | --- |</p>'//LF, 'table: a failed paragraph is visited')
   endsubroutine test_table_core_wins

   subroutine test_table_roundtrip()
   !< Inputs that test the writer, round-tripped in both styles.
   call check_roundtrip('| `a'//BS//'|b` | <span title="x'//BS//'|y">z</span> |'//LF//'| - | - |'//LF, &
                        'table: pipes in a code span and raw HTML')
   call check_roundtrip('- text'//LF//'  | a |'//LF//'  | - |'//LF//'  | b |'//LF//'- c'//LF, &
                        'table: in a tight item, after its text')
   call check_roundtrip('> | a |'//LF//'> | - |'//LF//'> | b |'//LF//LF//'para | with | pipes'//LF, &
                        'table: in a quote, then a paragraph with pipes')
   call check_roundtrip('| a |'//LF//'| - |'//LF//'|'//LF, 'table: a lone pipe after it is a paragraph')
   call check_roundtrip('| a '//BS//BS//'| b |'//LF//'| - |'//LF//'| '//BS//BS//BS//'| |'//LF, &
                        'table: backslashes before pipes')
   endsubroutine test_table_roundtrip

   subroutine test_table_built()
   !< A table built by hand, a paragraph right after it: written with a blank line between, read back equal.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_document)   :: again    !< Read back.
   type(markdown_options)    :: options  !< Options: tables.
   integer(I4P)              :: table    !< Table.
   integer(I4P)              :: row      !< Row.
   integer(I4P)              :: cell     !< Cell.
   integer(I4P)              :: node     !< A node.
   integer(I4P)              :: r, c     !< Counters.
   character(:), allocatable :: markdown !< Written.
   character(:), allocatable :: diff     !< Difference.

   call options%register(gfm_table_extension())
   call options%register_kinds(doc)
   table = doc%new_node(NODE_GFM_TABLE)
   call doc%set_int_slot(table, SLOT_GFM_TABLE_COLUMNS, 2)
   call doc%append_child(doc%root(), table)
   do r=1, 2
      row = doc%new_node(NODE_GFM_TABLE_ROW)
      call doc%set_int_slot(row, SLOT_GFM_ROW_HEADER, merge(1, 0, r == 1))
      call doc%append_child(table, row)
      do c=1, 2
         cell = doc%new_node(NODE_GFM_TABLE_CELL)
         call doc%set_int_slot(cell, SLOT_GFM_CELL_ALIGN, merge(GFM_ALIGN_RIGHT, GFM_ALIGN_NONE, c == 2))
         call doc%append_child(row, cell)
         node = doc%new_node(NODE_TEXT)
         call doc%set_literal(node, achar(96 + 2 * r + c)//'|')
         call doc%append_child(cell, node)
      enddo
   enddo
   node = doc%new_node(NODE_PARAGRAPH)
   call doc%append_child(doc%root(), node)
   c = doc%new_node(NODE_TEXT)
   call doc%append_child(node, c)
   call doc%set_literal(c, 'after')
   call options%write_markdown(doc, markdown)
   call check(markdown == '| c'//BS//'| | d'//BS//'| |'//LF//'| --- | --: |'//LF//'| e'//BS//'| | f'//BS//'| |'// &
              LF//LF//'after'//LF, 'built: written "'//markdown//'"')
   call again%load(markdown)
   call options%parse(again)
   call check(doc%equal(again, difference=diff), 'built: read back equal '//diff)
   endsubroutine test_table_built

   subroutine register(options, names)
   !< Register the GFM extensions named in a comma-separated list.
   type(markdown_options), intent(inout) :: options !< Options.
   character(*),           intent(in)    :: names   !< Names.

   if (index(','//names//',', ',table,') > 0) call options%register(gfm_table_extension())
   if (index(','//names//',', ',strikethrough,') > 0) call options%register(gfm_strikethrough_extension())
   if (index(','//names//',', ',tasklist,') > 0) call options%register(gfm_tasklist_extension())
   if (index(','//names//',', ',autolink,') > 0) call options%register(gfm_autolink_extension())
   if (index(','//names//',', ',alert,') > 0) call options%register(gfm_alert_extension())
   if (index(','//names//',', ',footnote,') > 0) call options%register(gfm_footnote_extension())
   endsubroutine register

   subroutine test_strikethrough()
   !< Strikethrough: the HTML of cmark-gfm, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: strikethrough.
   character(:), allocatable :: markdown !< Written.

   call check_html('~a~~b~'//LF, '<p><del>a~~b</del></p>'//LF, 'strike: the rule of 3', 'strikethrough')
   call check_html('~~a~b~'//LF, '<p>~~a<del>b</del></p>'//LF, 'strike: one length', 'strikethrough')
   call check_html('a~~b~~c ~x~ ~~~y~~~'//LF, '<p>a<del>b</del>c <del>x</del> ~~~y~~~</p>'//LF, &
                   'strike: intraword, single, three are text', 'strikethrough')
   call check_html('~a ~~b~'//LF, '<p><del>a ~~b</del></p>'//LF, 'strike: the difference from cmark-gfm', &
                   'strikethrough')
   call check_html('| ~~a~~ |'//LF//'| - |'//LF, '<table>'//LF//'<thead>'//LF//'<tr>'//LF//'<th><del>a</del></th>'// &
                   LF//'</tr>'//LF//'</thead>'//LF//'</table>'//LF, 'strike: in a table', 'table,strikethrough')
   call options%register(gfm_strikethrough_extension())
   call doc%load('~a~ ~~b~~ c'//BS//'~d'//LF)
   call options%parse(doc)
   call options%write_markdown(doc, markdown)
   call check(markdown == '~a~ ~~b~~ c'//BS//'~d'//LF, 'strike: written as the source "'//markdown//'"')
   call options%write_markdown(doc, markdown, canonical=.true.)
   call check(markdown == '~a~ ~~b~~ c'//BS//'~d'//LF, 'strike: canonical "'//markdown//'"')
   call check_roundtrip('~a~~b~ ~~a~b~ x~~*y*~~z ~~[l](u)~~ ~~~ ~'//LF, 'strike: runs', 'strikethrough')
   call check_roundtrip('| ~a~ | b ~~c~~ |'//LF//'| - | - |'//LF, 'strike: in a table', 'table,strikethrough')
   endsubroutine test_strikethrough

   subroutine test_tasklist()
   !< Task lists: the tree, the HTML of cmark-gfm, what is not a task, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: task lists.
   character(:), allocatable :: markdown !< Written.
   integer(I4P)              :: item     !< An item.
   integer(I4P)              :: first    !< Its paragraph's first inline.
   integer                   :: i        !< Counter.

   call options%register(gfm_tasklist_extension())
   call doc%load('- [ ] a'//LF//'- [x] b'//LF//'- [X]  c'//LF//'- [x]d'//LF//'- '//BS//'[ ] e'//LF//'-'//LF// &
                 '  [x] f'//LF)
   call options%parse(doc)
   item = doc%first_child(doc%first_child(doc%root()))
   do i=1, 6
      first = doc%first_child(doc%first_child(item))
      if (i <= 3) then
         call check(doc%node_kind(first) == NODE_GFM_TASK_MARKER, 'task: item '//achar(48 + i)//' is a task')
         call check(doc%int_slot(first, SLOT_GFM_TASK_CHECKED) == merge(0, 1, i == 1), 'task: checked '//achar(48 + i))
         call check(doc%literal(doc%next_sibling(first)) == achar(96 + i), 'task: the text after the marker')
      else
         call check(doc%node_kind(first) == NODE_TEXT, 'task: item '//achar(48 + i)//' is not a task')
      endif
      item = doc%next_sibling(item)
   enddo
   call options%write_markdown(doc, markdown)
   call check(markdown == '- [ ] a'//LF//'- [x] b'//LF//'- [X]  c'//LF//'- [x]d'//LF//'- '//BS//'[ '//BS//'] e'//LF// &
              '- '//BS//'[x'//BS//'] f'//LF, 'task: written "'//markdown//'"')
   call check_html('- [ ] a'//LF//'- [x] b'//LF, '<ul>'//LF//'<li><input type="checkbox" disabled="" /> a</li>'//LF// &
                   '<li><input type="checkbox" checked="" disabled="" /> b</li>'//LF//'</ul>'//LF, 'task: HTML', &
                   'tasklist')
   call check_html('[x]: /u'//LF//LF//'- [x] defined'//LF, '<ul>'//LF//                                      &
                   '<li><input type="checkbox" checked="" disabled="" /> defined</li>'//LF//'</ul>'//LF,      &
                   'task: a marker read as a defined link', 'tasklist')
   call check_roundtrip('1. [x] one'//LF//'2. [ ] *two* `x`'//LF//LF//'   - [ ] nested'//LF//'- [ ]'//LF//        &
                        '- '//BS//'[ ] no'//LF//'- [ ]'//char(9)//'tab'//LF, 'task: lists', 'tasklist')
   call check_roundtrip('[x]: /u'//LF//LF//'- [x] defined'//LF//'- [x](/v) link'//LF, 'task: defined', 'tasklist')
   endsubroutine test_tasklist

   subroutine test_autolink()
   !< Extended autolinks: the tree, the HTML of cmark-gfm, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: autolinks.
   character(:), allocatable :: markdown !< Written.
   integer(I4P)              :: link     !< A link.

   call options%register(gfm_autolink_extension())
   call doc%load('Visit www.a.org/x, and http://b.org/a_(b). foo@bar.baz mailto:me@x.org'//LF)
   call options%parse(doc)
   link = doc%next_sibling(doc%first_child(doc%first_child(doc%root())))
   call check(doc%node_kind(link) == NODE_LINK .and. doc%destination(link) == 'http://www.a.org/x', 'auto: www')
   call check(doc%int_slot(link, SLOT_LINK_FORM) == LINK_GFM_AUTOLINK, 'auto: its form')
   call check(doc%literal(doc%first_child(link)) == 'www.a.org/x', 'auto: its text')
   call check(doc%literal(doc%next_sibling(link)) == ', and ', 'auto: the comma left out')
   call options%write_markdown(doc, markdown)
   call check(markdown == 'Visit www.a.org/x, and http://b.org/a_(b). foo@bar.baz mailto:me@x.org'//LF, &
              'auto: written as text "'//markdown//'"')
   call check_html('Visit www.a.org/x, and http://b.org/a_(b). foo@bar.baz mailto:me@x.org'//LF,                   &
                   '<p>Visit <a href="http://www.a.org/x">www.a.org/x</a>, and <a href="http://b.org/a_(b)">'//      &
                   'http://b.org/a_(b)</a>. <a href="mailto:foo@bar.baz">foo@bar.baz</a> <a href="mailto:me@x.org">'// &
                   'mailto:me@x.org</a></p>'//LF, 'auto: HTML', 'autolink')
   call check_html('*www.e.org* `www.c.org` [www.l.org](/u) awww.no.org'//LF,                                &
                   '<p><em><a href="http://www.e.org">www.e.org</a></em> <code>www.c.org</code> '//         &
                   '<a href="/u">www.l.org</a> awww.no.org</p>'//LF, 'auto: where none is found', 'autolink')
   call check_roundtrip('www.a.org. (www.b.org) <http://c.org> [x](www.d.org) a.b-c_d@a.b. HTTP://E.ORG/x?y=z'//LF, &
                        'auto: links and text', 'autolink')
   call check_roundtrip('- [ ] www.task.org ~~http://s.org~~'//LF//LF//'| a@b.co | www.t.org |'//LF//'| - | - |'//LF, &
                        'auto: with every GFM extension', 'table,strikethrough,tasklist,autolink')
   endsubroutine test_autolink

   subroutine test_alert()
   !< Alerts: the tree, the walk, the Markdown written, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_document)   :: again    !< Read back.
   type(markdown_options)    :: options  !< Options: alerts.
   character(:), allocatable :: markdown !< Written.
   character(:), allocatable :: diff     !< Difference.
   integer(I4P)              :: alert    !< The alert.
   integer(I4P)              :: node     !< A node.
   integer(I4P)              :: event    !< Walk event.
   logical                   :: walked   !< The alert walked as a block.

   call options%register(gfm_alert_extension())
   call doc%load('> [!warning]'//LF//'> Mind the *step*.'//LF//'>'//LF//'> - one'//LF)
   call options%parse(doc)
   alert = doc%first_child(doc%root())
   call check(doc%node_kind(alert) == NODE_GFM_ALERT .and. doc%kind_name(NODE_GFM_ALERT) == 'alert', 'alert: kind')
   call check(doc%int_slot(alert, SLOT_GFM_ALERT_TYPE) == GFM_ALERT_WARNING, 'alert: warning')
   call check(doc%children_number(alert) == 2, 'alert: a paragraph and a list')
   call check(doc%literal(doc%first_child(doc%first_child(alert))) == 'Mind the ', 'alert: the marker left out')
   walked = .false.
   node = 0
   do
      call options%walk(doc, node, event)
      if (node == 0) exit
      if (node == alert .and. event == EVENT_ENTER_BLOCK) walked = .true.
   enddo
   call check(walked, 'alert: walked as a block')
   call options%write_markdown(doc, markdown)
   call check(markdown == '> [!warning]'//LF//'> Mind the *step*.'//LF//'>'//LF//'> - one'//LF, &
              'alert: written "'//markdown//'"')
   ! built by hand: no span, a list first
   call doc%initialize()
   call options%register_kinds(doc)
   alert = doc%new_node(NODE_GFM_ALERT)
   call doc%set_int_slot(alert, SLOT_GFM_ALERT_TYPE, GFM_ALERT_TIP)
   call doc%append_child(doc%root(), alert)
   node = doc%new_node(NODE_LIST)
   call doc%set_list_type(node, LIST_BULLET)
   call doc%set_list_tight(node, .true.)
   call doc%append_child(alert, node)
   event = doc%new_node(NODE_ITEM)
   call doc%append_child(node, event)
   node = doc%new_node(NODE_PARAGRAPH)
   call doc%append_child(event, node)
   event = doc%new_node(NODE_TEXT)
   call doc%set_literal(event, 'listed')
   call doc%append_child(node, event)
   call options%write_markdown(doc, markdown)
   call check(markdown == '> [!TIP]'//LF//'>'//LF//'> - listed'//LF, 'alert: built, written "'//markdown//'"')
   call again%load(markdown)
   call options%parse(again)
   call check(doc%equal(again, difference=diff), 'alert: built, read back equal '//diff)
   call check_roundtrip('> [!NOTE]'//LF//'> - [ ] www.a.org ~~x~~'//LF//'>'//LF//'> | a |'//LF//'> | - |'//LF// &
                        LF//'> '//BS//'[!TIP]'//LF//'> quote'//LF, 'alert: with every GFM extension', &
                        'table,strikethrough,tasklist,autolink,alert')
   endsubroutine test_alert

   subroutine test_footnote()
   !< Footnotes: the tree, the Markdown written, the HTML, round trips.
   type(markdown_document)   :: doc      !< Document.
   type(markdown_options)    :: options  !< Options: footnotes.
   character(:), allocatable :: markdown !< Written.
   character(:), allocatable :: html     !< Rendered.
   integer(I4P)              :: def      !< A definition.
   integer(I4P)              :: para     !< The paragraph.
   integer(I4P)              :: ref      !< A reference.

   call options%register(gfm_footnote_extension())
   call doc%load('A[^b] and[^a][^b].'//LF//LF//'[^a]: Alpha.'//LF//'[^b]: Beta'//LF//'    two lines.'//LF// &
                 '[^unused]: Gone.'//LF)
   call options%parse(doc)
   call check(doc%children_number(doc%root()) == 3, 'footnote: a paragraph and two definitions')
   para = doc%first_child(doc%root())
   def = doc%next_sibling(para)
   call check(doc%node_kind(def) == NODE_GFM_FOOTNOTE_DEFINITION .and. doc%string_slot(def, 1) == 'b' .and. &
              doc%int_slot(def, SLOT_GFM_FOOTNOTE_INDEX) == 1 .and. doc%int_slot(def, SLOT_GFM_FOOTNOTE_RANK) == 2, &
              'footnote: b first, referenced twice')
   def = doc%next_sibling(def)
   call check(doc%string_slot(def, 1) == 'a' .and. doc%int_slot(def, SLOT_GFM_FOOTNOTE_INDEX) == 2, 'footnote: a second')
   ref = doc%last_child(para)
   ref = doc%prev_sibling(ref)
   call check(doc%node_kind(ref) == NODE_GFM_FOOTNOTE_REFERENCE .and. doc%literal(ref) == 'b' .and. &
              doc%int_slot(ref, SLOT_GFM_FOOTNOTE_RANK) == 2, 'footnote: the second reference to b')
   call options%write_markdown(doc, markdown, canonical=.true.)
   call check(markdown == 'A[^b] and[^a][^b].'//LF//LF//'[^b]:'//LF//'    Beta'//LF//'    two lines.'//LF//LF// &
              '[^a]: Alpha.'//LF, 'footnote: written "'//markdown//'"')
   call options%render_html(doc, html)
   call check(index(html, 'id="fnref-b-2"') > 0 .and. index(html, 'data-footnote-backref-idx="1-2"') > 0 .and. &
              index(html, '<li id="fn-a">') > 0, 'footnote: HTML ranks and back references')
   call doc%load('x '//BS//'[^a] [^a]'//LF//LF//'[^a]: def'//LF)
   call options%parse(doc)
   call options%write_markdown(doc, markdown)
   call check(markdown == 'x '//BS//'[^a] [^a]'//LF//LF//'[^a]: def'//LF, 'footnote: escaped kept "'//markdown//'"')
   call doc%load('Long[^Some-Longer-Label] and[^b].'//LF//LF//'[^b]: B.'//LF//'[^some-longer-label]: Long.'//LF)
   call options%parse(doc)
   ref = doc%next_sibling(doc%first_child(doc%first_child(doc%root())))
   call check(doc%node_kind(ref) == NODE_GFM_FOOTNOTE_REFERENCE .and. doc%int_slot(ref, SLOT_GFM_FOOTNOTE_INDEX) == 1 &
              .and. doc%string_slot(ref, 2) == 'some-longer-label', 'footnote: a long label, matched case-folded')
   call check_roundtrip('Text[^1] `[^1]` [x [^2]](/u)'//LF//LF//'[^1]: - a'//LF//'    - b'//LF//LF// &
                        '[^2]:'//LF//'        code'//LF, 'footnote: lists, code, link text', 'footnote')
   call check_roundtrip('> [!NOTE]'//LF//'> www.a.org[^n] ~~s~~'//LF//LF//'| a[^n] |'//LF//'| - |'//LF//LF// &
                        '- [ ] task[^n]'//LF//LF//'[^n]: note'//LF, 'footnote: with every GFM extension', &
                        'table,strikethrough,tasklist,autolink,alert,footnote')
   endsubroutine test_footnote

   subroutine check_html(markdown, html, what, names)
   !< Parse with the extensions named (default: the table) and compare the HTML.
   character(*), intent(in)           :: markdown !< Input.
   character(*), intent(in)           :: html     !< Expected HTML.
   character(*), intent(in)           :: what     !< What is checked.
   character(*), intent(in), optional :: names    !< Extensions, comma-separated.
   type(markdown_document)            :: doc      !< Document.
   type(markdown_options)             :: options  !< Options.
   character(:), allocatable          :: out      !< HTML.

   if (present(names)) then
      call register(options, names)
   else
      call register(options, 'table')
   endif
   call doc%load(markdown)
   call options%parse(doc)
   call options%render_html(doc, out)
   call check(out == html, what//': got "'//out//'"')
   endsubroutine check_html

   subroutine check_roundtrip(markdown, what, names)
   !< Parse with the extensions named (default: the table), write back in both styles, read back: equal trees.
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
      call register(options, 'table')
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
endprogram baruch_test_gfm
