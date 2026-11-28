!run taste taste
program taste
!< A taste of BARUCH (the landing pages' figure): a Markdown text with a GFM table and a task list read into a tree,
!< the tree printed with its handles, then written as HTML and back as canonical Markdown.
use baruch
implicit none
type(markdown_document)   :: doc      !< The document: its source and its tree.
type(markdown_options)    :: options  !< What a parse does: CommonMark, plus a GFM table and task list.
character(:), allocatable :: source   !< The Markdown read.
character(:), allocatable :: html     !< The HTML written.
character(:), allocatable :: markdown !< The Markdown written back.
character(1), parameter   :: nl = new_line('a') !< Line feed.

source = '# Run 42'//nl//nl//                     &
         'The solver _converged_ in **61** steps.'//nl//nl// &
         '| Solver | Steps |'//nl//                &
         '| :----- | ----: |'//nl//                &
         '| SOR    |    61 |'//nl//nl//            &
         '* [x] mesh'//nl//                        &
         '* [ ] report'//nl
!region taste
call options%register(gfm_table_extension())
call options%register(gfm_tasklist_extension())
call doc%load(source)
call options%parse(doc)                                  ! Markdown -> tree
call options%render_html(doc, html)                      ! tree -> HTML
call options%write_markdown(doc, markdown, canonical=.true.) ! tree -> Markdown
!endregion taste

print '(A)', '--- markdown'
write(*, '(A)', advance='no') source
print '(A)', '--- tree'
call print_tree
print '(A)', '--- html'
write(*, '(A)', advance='no') html
print '(A)', '--- canonical'
write(*, '(A)', advance='no') markdown

contains
   subroutine print_tree()
   !< Print the tree in document order, one node a line: handle, depth, kind and, for a text, its content.
   integer                   :: n     !< Node.
   integer                   :: depth !< Its depth.
   character(:), allocatable :: line  !< Its line.
   character(11)             :: buf   !< Handle as text.

   n = doc%root()
   depth = 0
   do while (n /= 0)
      write(buf, '(I0)') n
      line = trim(buf)//' '//repeat('  ', depth)//doc%kind_name(doc%node_kind(n))
      if (doc%node_kind(n) == NODE_TEXT) line = line//' "'//doc%literal(n)//'"'
      print '(A)', line
      if (doc%first_child(n) /= 0) then
         n = doc%first_child(n)
         depth = depth + 1
      else
         do while (n /= 0)
            if (doc%next_sibling(n) /= 0) then
               n = doc%next_sibling(n)
               exit
            endif
            n = doc%parent(n)
            depth = depth - 1
         enddo
      endif
   enddo
   endsubroutine print_tree
endprogram taste
