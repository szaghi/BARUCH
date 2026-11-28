# Reference

Every public entity of BARUCH, one page per part of the library, plus the [API](/api/) generated from the sources.

::: info Planned
The pages are written phase by phase, as the plan ([szaghi/BARUCH#1](https://github.com/szaghi/BARUCH/issues/1)) adds
the code; each public entity gets its row in the step that adds it. The rules every page assumes are in
[Conventions](/guide/conventions).
:::

## What `use baruch` exports

| Name | Kind | | Page |
|---|---|---|---|
| `markdown_document` | type | the document: the flat node arrays, the string pool, the typed accessors | [The document](/reference/document) |
| | | its source: loading from text, a `string` or a file, sanitised UTF-8, the lines | [Input](/reference/input) |
| | | `equal`: two documents compared by meaning, the first difference by its path | [Equality](/reference/equality) |
| `markdown_options` | type | what a parse does: the extensions registered and enabled by name; `parse` | [Extensions](/reference/extensions#the-options), [Blocks](/reference/blocks#parsing), [Inlines](/reference/inlines) |
| | | `render_html`, `render_html_file`: the tree as HTML, a fragment or a standalone page | [HTML](/reference/html) |
| | | `walk`: the tree as events, one per call | [Walk](/reference/walk) |
| | | `write_markdown`, `write_markdown_file`: the tree as Markdown, recorded or canonical style, LF or CRLF | [Writer](/reference/writer) |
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
| `NODE_GFM_*`, `SLOT_GFM_*`, `GFM_ALIGN_*` | constants | the GFM extensions' kinds, slots and values | [GFM](/reference/gfm) |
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

## Pages, phase by phase

| Phase | Page | Contents | Plan step |
|---|---|---|---|
| 1. The document and the blocks | [The document](/reference/document) | nodes, kinds, accessors, editing, compaction | 1.1 |
| | [Input](/reference/input) | loading from text, a `string` or a file; sanitising, encodings, line endings | 1.2 |
| | [Extensions](/reference/extensions) | the hooks, their contract, registered kinds, the options | 1.3 |
| | [Conformance](/reference/conformance) | how to run the spec suite, what is normalised, the pinned version and counts | 1.4 |
| | [Blocks](/reference/blocks) | the block kinds, their fields and style slots, what `parse` builds | 1.5 |
| | [HTML](/reference/html) | the renderer: fragment and standalone output, sinks, extension hooks | 1.6 |
| | [Walk](/reference/walk) | the events and their offsets | 1.6 |
| 2. Inlines | [Conformance](/reference/conformance#the-html5-entity-table) | the pinned HTML5 entity table; the [pathological inputs](/reference/conformance#pathological-inputs) | 2.2, 2.6 |
| | [Inlines](/reference/inlines) | the inline kinds and their fields, spans, the emphasis algorithm | 2.3, 2.4 |
| | [Links and references](/reference/links) | links, images, reference definitions, label matching, the forms recorded | 2.4 |
| | [Extensions](/reference/extensions#inline-triggers) | the inline hooks: triggers, delimiter participation, inline blocks, post-processing | 2.5 |
| 3. The tree writer | [Equality](/reference/equality) | what tree equality compares and ignores, the semantic fields per kind, the path | 3.1 |
| | [Writer](/reference/writer) | recorded style, canonical mode, escaping, extensions' hooks; [round trip](/reference/conformance#round-trip) counts | 3.2 |
| | [Conformance](/reference/conformance#fuzzing) | fuzzing: mutations of the reader, random trees of the writer, seeds, the bugs found | 3.3 |
| 4. The streaming writer | [Streaming writer](/reference/stream) | containers, leaf blocks, tables, helpers, flushing | 4.1 |
| 5. GFM extensions | [GFM](/reference/gfm) | tables (5.1), strikethrough (5.2), task lists (5.3), extended autolinks (5.4), alerts (5.5), footnotes (5.6) | 5.1-5.6 |
| | [Extensions](/reference/extensions#opening-a-block) | the two amendments for the tables: `block_start_after_core`, `interrupts_paragraph` | 5.1 |
| 6. VitePress syntax | [VitePress](/reference/vitepress) | containers (6.1), math (6.2), front matter (6.3), anchors (6.4), attributes (6.5), imports (6.6), `[[toc]]` (6.7), fence titles (6.8) | 6.1-6.8 |
| | [Extensions](/reference/extensions#the-md4c-underline) | underline (md4c dialect, not CommonMark) | 6.9 |
| 7. Measure and close | Performance | throughput against cmark, and how it was measured | 7.1 |

## Elsewhere

- [Conformance](/reference/conformance): the CommonMark 0.31.2 suite, the GFM, VitePress and md4c suites, how to run
  them, the current counts, and the round trip of the owner's documentation (the docs corpus).
- [API](/api/): every module, type and procedure, generated from the sources by formal.
- [Conventions](/guide/conventions): errors, input, the MPI/OpenMP-agnostic contract.
