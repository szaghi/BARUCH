# Reference

Every public entity of BARUCH, one page per part of the library, plus the [API](/api/) generated from the sources.

The rules every page assumes are in [Conventions](/guide/conventions); the [Tutorial](/manual/tutorial/) shows the
same entities at work.

## What `use baruch` exports

| Name | Kind | | Page |
|---|---|---|---|
| `markdown_document` | type | the document: the flat node arrays, the string pool, the typed accessors | [The document](/reference/document) |
| | | its source: loading from text, a `string` or a file, sanitised UTF-8, the lines | [Input](/reference/input) |
| | | `equal`: two documents compared by meaning, the first difference by its path | [Equality](/reference/equality) |
| `markdown_options` | type | what a parse does: the extensions registered and enabled by name; `parse` | [Extensions](/reference/extensions#the-options), [Blocks](/reference/blocks#parsing), [Inlines](/reference/inlines) |
| | | `render_html`, `render_html_file`: the tree as HTML, a fragment or a standalone page | [HTML](/reference/html) |
| | | `walk`: the tree as events, one per call | [Walk](/reference/walk) |
| | | `write_markdown`, `write_markdown_file`: the tree as Markdown, recorded or canonical style, LF or CRLF | [Tree writer](/reference/writer) |
| `markdown_writer` | type | the streaming writer: Markdown written block by block while a program runs, flushed after each block; containers, leaf blocks, tables row by row, helpers composing inline Markdown | [Streaming writer](/reference/stream) |
| `EVENT_*` | constants | the walk's events: enter and leave a block or a span, text | [Walk](/reference/walk#events) |
| `markdown_extension` | abstract type | the extension interface: the hooks and their defaults | [Extensions](/reference/extensions#the-hooks) |
| `BLOCK_*`, `CONTENT_*` | constants | what the block hooks answer | [Extensions](/reference/extensions#constants) |
| `NODE_*` | constants | the node kinds, one per CommonMark node type, and the ranges | [Kinds](/reference/document#kinds) |
| `NODE_INT_SLOTS`, `NODE_STRING_SLOTS`, `SLOT_*`, `STRING_*` | constants | the slot layout per kind | [The slot table](/reference/document#the-slot-table) |
| `HEADING_*`, `LIST_*`, `CODE_*`, `LINK_*`, `LINEBREAK_*` | constants | the values of the style and type slots | [The slot table](/reference/document#the-slot-table) |
| `BARUCH_OK`, `BARUCH_ERR_*` | constants | the status codes | [Errors](/reference/document#errors) |
| `gfm_table_extension` | type | GFM tables, registered by a client in its options | [GFM](/reference/gfm#tables) |
| `gfm_strikethrough_extension` | type | GFM strikethrough | [GFM](/reference/gfm#strikethrough) |
| `gfm_tasklist_extension` | type | GFM task lists | [GFM](/reference/gfm#task-lists) |
| `gfm_autolink_extension` | type | GFM extended autolinks | [GFM](/reference/gfm#extended-autolinks) |
| `gfm_alert_extension` | type | GitHub alerts | [GFM](/reference/gfm#alerts) |
| `gfm_footnote_extension` | type | GFM footnotes | [GFM](/reference/gfm#footnotes) |
| `NODE_GFM_*`, `SLOT_GFM_*`, `GFM_ALIGN_*`, `GFM_ALERT_*` | constants | the GFM extensions' kinds, slots and values | [GFM](/reference/gfm) |
| `vp_container_extension` | type | VitePress custom containers | [VitePress](/reference/vitepress#containers) |
| `vp_math_extension` | type | math, markdown-it-mathjax3 syntax | [VitePress](/reference/vitepress#math) |
| `vp_frontmatter_extension` | type | front matter, kept raw | [VitePress](/reference/vitepress#front-matter) |
| `vp_anchor_extension` | type | heading anchors `{#id}` | [VitePress](/reference/vitepress#heading-anchors) |
| `vp_attrs_extension` | type | `{.class}` attributes | [VitePress](/reference/vitepress#attributes) |
| `vp_import_extension` | type | `<<<` snippet imports and `<!--@include:-->` as nodes | [VitePress](/reference/vitepress#snippet-imports-and-includes) |
| `vp_toc_extension` | type | the `[[toc]]` marker | [VitePress](/reference/vitepress#table-of-contents) |
| `vp_fence_title_extension` | type | fence titles `[title]` | [VitePress](/reference/vitepress#fence-titles) |
| `md4c_underline_extension`, `NODE_MD4C_UNDERLINE` | type, constant | md4c's underline dialect (not CommonMark) | [Extensions](/reference/extensions#the-md4c-underline) |
| `NODE_VP_*`, `SLOT_VP_*`, `STRING_VP_*`, `VP_*` | constants | the VitePress extensions' kinds, slots and values | [VitePress](/reference/vitepress) |

The procedures are type-bound methods of these types.

## The pages

In the order of the sidebar: the document first, then what reads it, what writes it, the extensions and the measures.

| Page | Contents |
|---|---|
| [The document](/reference/document) | nodes, kinds, the slot table, accessors, editing, compaction, errors |
| [Input](/reference/input) | loading from text, a `string` or a file; sanitising, encodings, line endings |
| [Extensions](/reference/extensions) | the options, the hooks and their contract, registered kinds, the md4c underline |
| [Blocks](/reference/blocks) | the block kinds, their fields and style slots, what `parse` builds |
| [Inlines](/reference/inlines) | the inline kinds and their fields, spans, the emphasis algorithm |
| [Links and references](/reference/links) | links, images, reference definitions, label matching, the forms recorded |
| [HTML](/reference/html) | the renderer: fragment and standalone output, sinks, extension hooks |
| [Walk](/reference/walk) | the events and their offsets |
| [Equality](/reference/equality) | what tree equality compares and ignores, the semantic fields per kind, the path |
| [Tree writer](/reference/writer) | the tree writer: recorded style, canonical style, escaping, extensions' hooks |
| [Streaming writer](/reference/stream) | containers, leaf blocks, tables, helpers, flushing |
| [GFM](/reference/gfm) | tables, strikethrough, task lists, extended autolinks, alerts, footnotes |
| [VitePress](/reference/vitepress) | containers, math, front matter, anchors, attributes, imports, `[[toc]]`, fence titles |
| [Conformance](/reference/conformance) | the CommonMark, GFM, VitePress and md4c suites, the round trip, the docs corpus, pathological inputs, fuzzing |
| [Performance](/reference/performance) | parse, render and write throughput against cmark, how it is measured, the baselines |
| [Performance analysis](/reference/performance-analysis) | where the time and the memory go, stage by stage and function by function, on three compilers; how it is measured |
| [API](/api/) | every module, type and procedure, generated from the sources by formal |
