call options%register(gfm_table_extension())
call options%register(gfm_tasklist_extension())
call doc%load(source)
call options%parse(doc)                                  ! Markdown -> tree
call options%render_html(doc, html)                      ! tree -> HTML
call options%write_markdown(doc, markdown, canonical=.true.) ! tree -> Markdown
