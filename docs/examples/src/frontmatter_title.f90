!run frontmatter_title frontmatter_title
program frontmatter_title
!< Cookbook: read the title of a VitePress page from its front matter (BARUCH keeps it raw, parses no YAML).
use baruch
implicit none
type(markdown_document)   :: doc         !< The page.
type(markdown_options)    :: options     !< CommonMark and front matter.
character(:), allocatable :: yaml        !< The front matter, raw.
character(:), allocatable :: line        !< One of its lines.
character(:), allocatable :: title       !< The title.
integer                   :: first       !< The page's first block.
integer                   :: a, b        !< Bounds of a line.

!region read
call options%register(vp_frontmatter_extension())
call doc%load_file('guide-page.md')
call options%parse(doc)
title = ''
first = doc%first_child(doc%root())
if (doc%node_kind(first) == NODE_VP_FRONTMATTER) then ! the front matter, if any, is the first block
   yaml = doc%literal(first)                          ! its lines, each ended by a line feed
   a = 1
   do while (a <= len(yaml))
      b = a + index(yaml(a:), achar(10)) - 1
      line = yaml(a:b-1)
      if (index(line, 'title:') == 1) title = trim(adjustl(line(7:)))
      a = b + 1
   enddo
endif
!endregion read
print '(A)', 'title:   '//title
print '(A)', 'heading: '//doc%literal(doc%first_child(doc%next_sibling(first)))
endprogram frontmatter_title
