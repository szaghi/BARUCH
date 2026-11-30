# Changelog

All notable changes to this project are documented here.
Versions follow [Semantic Versioning](https://semver.org/).
Format follows [Keep a Changelog](https://keepachangelog.com/).

## [0.2.1] — 2026-11-30
### Documentation
- **performance**: The data of v0.2.0


### Fixed
- **profile**: --all compares a new summary with the previous one

- **writer**: A text's run joining an opener's run is not a closer

- **writer**: Choose a text's runs of * and _ one by one


## [0.2.0] — 2026-11-30
### Added
- **stream**: Table columns aligned by begin_table's align=


### Changed
- **parse**: Drop the messages step 2.2 left unused


### Documentation
- **stream**: The report and the residual table right-align their numbers

- **performance**: The analysis after the optimisation

- **performance**: The structural costs, measured again


### Fixed
- **writer**: Every delimiter choice tried for ten emphases or fewer

- **profile**: Unique outputs and summary names that sort by date

- **writer**: A code span right after a definition opens no fence

- **writer**: Ordered markers keep the source's digits

- **writer**: Merge a text's runs into a delimiter's per character


### Performance
- **html**: Escape into the output buffer

- **document**: Reserve the tree from the input size

- Integers written without an internal write

- **html**: Literals written from the pool in one pass

- **inlines**: Fewer nodes created to be unlinked

- **document**: Trusted writes inside the parser


## [0.1.0] — 2026-11-29
### Added
- Scaffold BARUCH, the Markdown parser and emitter in pure Fortran

- **document**: The flat document tree with its string pool

- **input**: The document's text, sanitised UTF-8 from any source

- **extension**: The public extension interface and its block hooks

- **blocks**: The CommonMark block parser

- **html**: The HTML renderer and the event walk

- **entities**: The HTML5 named character references

- **inlines**: Escapes, entities, code spans, autolinks, raw HTML, breaks

- **inlines**: Emphasis, links, images and reference resolution

- **extension**: Inline triggers, delimiters and post-processing

- **equal**: Semantic equality of documents

- **writer**: The tree writer with recorded or canonical style

- **stream**: The streaming writer for reports

- **extension**: Block starts tried after the core's

- **extension**: The writer asks whether an extension block follows a paragraph

- **gfm**: Tables

- **gfm**: Strikethrough

- **gfm**: Task lists

- **gfm**: Extended autolinks

- **gfm**: Alerts

- **gfm**: Footnotes

- **vitepress**: Custom containers

- **vitepress**: Math

- **vitepress**: Front matter

- **vitepress**: Heading anchors

- **vitepress**: Attributes

- **vitepress**: Snippet imports and includes

- **vitepress**: Table of contents marker

- **vitepress**: Fence titles

- **ext**: The underline dialect for FIGURE


### Documentation
- The documentation skeleton, the design as planned, generated examples

- **style**: Rinko identity assets in docs/public

- **style**: Rinko theme, favicons, nav logo and home-page mark

- **readme**: The Rinko mark at the head of the README

- **brand**: Record of the Rinko identity in docs/brand

- **api**: The `!<` doc comments in the generated API pages

- **examples**: Regenerate the table snippets

- **landing**: README and home rebuilt in the style of SETH and foresight

- **guide**: About as a plain narrative, with generated infographics

- **guide**: Installation refactored: requirements, installer, FoBiS, fpm, check

- **manual**: Figures and animations for every tutorial chapter and recipe

- One reading path, the tutorial in order, no plan wording

- The documentation matches the library

- **performance**: The parse, phase by phase

- **performance**: Rendering

- **performance**: The writers

- **performance**: Memory

- **performance**: Scaling and the cache

- **performance**: The three compilers

- **performance**: Against cmark, stage by stage

- **performance**: What each bottleneck is worth

- **performance**: The analysis

- **performance**: The optimisation backlog


### Fixed
- **tests**: No argument set by a function read in the same statement

- **writer**: A text's run joining a closer's run is not escaped as an opener

- **writer**: The emphasis search explores around every base choice

- **gfm**: Footnotes and autolinks under nvfortran and ifx, linear

- **omp**: Work around the nvfortran -mp and ifx -qopenmp defects

- **vitepress**: Inline math in a table cell written with its pipes escaped

- **container**: Number the code-group tabs in one pass


### Performance
- **toc**: Build the table of contents in a doubling buffer

- **bench**: Parse, render and write throughput against cmark

- **profile**: Profile modes and a per-stage callgrind summary

- **bench**: One stage at a time, and the streaming writer

- **profile**: Allocation, heap, cache and sampling collectors

- **bench**: The cost of each extension and of the hook dispatch

- **document**: One allocation per string accessor

- **input**: Byte loops for the line and text scans

- **writer**: Plain runs written in one call

- **html**: Escape_href compares bytes as integers

- **blocks**: One compaction per parse

- **document**: Trusted reads inside the library

- **status**: No allocation for a status that succeeded



