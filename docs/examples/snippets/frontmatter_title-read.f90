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
