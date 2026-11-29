# The document

Module `baruch_document`, type `markdown_document`; the kinds and the slot layout in `baruch_kinds_nodes`, the status
codes in `baruch_status`. A client reaches all of them through `use baruch`.

A document is a set of flat arrays: a node is an integer index into them. No node is an object, nothing is a pointer,
nothing recurses. Each node has

- a **kind** (`NODE_*`);
- five **links**: parent, first child, last child, previous sibling, next sibling (0 is "none");
- a **span**: its first and last byte in the document's [source](/reference/input), the sanitised buffer it keeps;
- `NODE_INT_SLOTS` (6) **integer slots** and `NODE_STRING_SLOTS` (3) **string slots**, whose meaning depends on the
  kind ([the slot table](#the-slot-table));
- a list of **named attributes**, name and value strings, for what the slots do not hold (extensions: a heading's
  `{#id}`, a `{.class}`).

The strings live in one pool owned by the document. Node 1 is the root, of kind `NODE_DOCUMENT`.

Handles, slot values and spans are `integer(I4P)`, PENF's 32-bit integer: the default `integer` of gfortran,
nvfortran and ifx. A document holds at most 2<sup>31</sup>-1 nodes and as many bytes of strings.

## Life cycle

| Method | |
|---|---|
| `initialize(capacity, stat, errmsg)` | reset to a document holding only its root; `capacity` nodes allocated up front (default 64); the [source](/reference/input) is kept |
| `destroy()` | free everything, the source too: an empty document, with no root |
| `root()` | the root, 1; 0 for an empty document |
| `nodes_number()` | live nodes, the root included |
| `last_node()` | the highest handle in use, live or [tombstone](#editing): handles run from 1 to it |
| `is_node(n)` | true if `n` is a live node |
| `pool_bytes()` | bytes the string pool holds, dead strings included until `compact` |

An empty document needs no `initialize`: the first `new_node` or `register_kind` creates the root. Arrays grow by
doubling, so `n` nodes cost amortised O(1) each. Assignment is a deep copy (every component is allocatable): `copy =
doc` gives an independent document whose handles are the same numbers.

## Kinds

One constant per CommonMark node type, below `NODE_EXTENSION_FIRST` (1000):

| Blocks | | Inlines | |
|---|---|---|---|
| `NODE_DOCUMENT` | 1, the root | `NODE_TEXT` | 11 |
| `NODE_BLOCK_QUOTE` | 2 | `NODE_SOFTBREAK` | 12 |
| `NODE_LIST` | 3 | `NODE_LINEBREAK` | 13 |
| `NODE_ITEM` | 4 | `NODE_CODE` | 14, code span |
| `NODE_CODE_BLOCK` | 5 | `NODE_HTML_INLINE` | 15 |
| `NODE_HTML_BLOCK` | 6 | `NODE_EMPH` | 16 |
| `NODE_PARAGRAPH` | 7 | `NODE_STRONG` | 17 |
| `NODE_HEADING` | 8 | `NODE_LINK` | 18, autolinks too |
| `NODE_THEMATIC_BREAK` | 9 | `NODE_IMAGE` | 19 |
| `NODE_LINK_REFERENCE_DEFINITION` | 10, kept in place | | |

`NODE_BLOCK_FIRST`, `NODE_BLOCK_LAST`, `NODE_INLINE_FIRST`, `NODE_INLINE_LAST` bound the two ranges. `NODE_NONE` (0)
is the kind of a tombstone.

An extension's kinds are numbers from `NODE_EXTENSION_FIRST` up, registered in the document with a name and a role
(block or inline), so that a document describes itself to whatever walks, renders or compares it:

| Method | |
|---|---|
| `register_kind(kind, name, inline, stat, errmsg)` | register an extension kind; the number and the name are unique |
| `is_known_kind(kind)` | true for a core kind or a registered one |
| `kind_is_inline(kind)` | true for an inline kind, core or registered |
| `kind_name(kind)` | `document`, `block_quote`, `code_block`... (cmark's names) or the registered name; empty if unknown |

## Nodes and links

| Method | |
|---|---|
| `new_node(kind, stat, errmsg)` | a new detached node of a core kind (not `NODE_DOCUMENT`) or a registered one; 0 on error |
| `node_kind(n)` | its kind |
| `parent(n)`, `first_child(n)`, `last_child(n)` | the links, 0 for none |
| `next_sibling(n)`, `prev_sibling(n)` | |
| `children_number(n)` | counted along the sibling links |

The document's order is the depth-first order of the links: a node, then its children from the first to the last.
Walking it needs no stack: from a node, go to its first child; with none, to its next sibling; with none, up to the
nearest ancestor that has a next sibling ([the tutorial](/manual/tutorial/01-document) prints a tree this way).

The nodes live in arrays that grow by doubling, their strings in one pool. A node takes 72 bytes in the arrays
(eighteen 4-byte integers: kind, the five links, the span, six integer and three string slots, the attributes) and
its strings their bytes in the pool plus 8. Before a parse, `markdown_options%parse` reserves them from the size of
the source: one node per 10 bytes and 2 pool bytes per byte (a parse of the benchmark's corpora creates up to 0.087
nodes and 1.9 pool bytes per byte, the nodes it unlinks included), so that a parse seldom grows them; the doubling
stays for the documents that need more. Measured at the peak of a parse
([Memory](/reference/performance-analysis#memory)), the whole parse of the 10 MB generated document peaks at 14.8
bytes of heap per byte of Markdown, three copies of the input among them (18.3 when the arrays grew by doubling
from 64 nodes), the docs corpus at 14.6 (13.9: its text makes fewer nodes per byte than the reservation assumes).

## Editing

| Method | |
|---|---|
| `append_child(parent, child, stat, errmsg)` | `child` becomes the last child of `parent` |
| `prepend_child(parent, child, stat, errmsg)` | `child` becomes the first child |
| `insert_before(sibling, node, stat, errmsg)` | `node` becomes the previous sibling of `sibling` (which must have a parent) |
| `insert_after(sibling, node, stat, errmsg)` | `node` becomes the next sibling |
| `unlink(n, stat, errmsg)` | `n` and its whole subtree become tombstones |
| `compact(map, stat, errmsg)` | drop the tombstones and the dead strings; `map(old)` is the new handle, 0 for a tombstone |

- A node already linked elsewhere is **moved** by the four linking methods, with its subtree: no copy, no tombstone.
- The links stay a tree: linking the root, a node under itself or under one of its descendants is refused
  (`BARUCH_ERR_LINK`). The ancestors are walked only when the node being linked has children: building a document
  top-down, leaf by leaf, costs O(1) per link at any depth. The library's own inline parser links its new emphasis
  and link nodes (which have children) through internal unchecked twins of `insert_before` and `insert_after`, not
  exported by `use baruch`, so a paragraph 10^5 block quotes deep is not walked once per node.
- **Editing never renumbers.** An unlinked node keeps its number as a tombstone: `is_node` is false, every accessor
  refuses it, its strings stay in the pool. Its subtree is visited by following the links, deepest first, with no
  recursion and no stack.
- **`compact` is the one operation that renumbers.** The live nodes keep their order: a node's new handle is the
  number of live nodes up to it, so the root stays 1. Detached live nodes (created and never linked) are kept.
  Every handle the caller holds must go through `map`.
- **A parse compacts once.** The block phase leaves its tombstones (a paragraph turned into a setext heading, a
  paragraph of link reference definitions only) to the inline phase, which compacts the tree at its end, those with its
  own; the extensions' `post_process` hooks compact again only if they unlinked nodes. A parsed tree has no tombstone.
  The inline phase makes few: the nodes it is done with (each block's text node, a delimiter run all used by
  emphasis, the `[` of a link, the texts merged into the one before) are detached and become its next nodes, through
  internal procedures not exported by `use baruch`; only those left at the end are unlinked. `compact` moves each
  array of the nodes down in one pass and copies the live strings into a new pool in their order.

## Spans

| Method | |
|---|---|
| `set_span(n, first, last, stat, errmsg)` | bytes `first` to `last` of the source; `last = first - 1` is an empty span |
| `span_first(n)`, `span_last(n)` | 0 and -1 for a node with no span (created by hand) |

A span is the slice `source_slice(first, last)` of the document's sanitised buffer ([Input](/reference/input)); a
node with no span gives an empty slice.

## Slots

| Method | |
|---|---|
| `int_slot(n, slot)`, `set_int_slot(n, slot, value)` | integer slot 1 to `NODE_INT_SLOTS`, any kind |
| `string_slot(n, slot)`, `set_string_slot(n, slot, value)` | string slot 1 to `NODE_STRING_SLOTS`, any kind |

Slots are zero (or empty) until set. A new string goes into the pool; the value it replaces stays there, dead, until
`compact`. The generic slots check only the slot number: they are how a parser records style and how an extension
kind stores its own integers.

### The slot table

The integer slots hold the meaning first and the source style after: [equality](/reference/equality) compares the
semantic ones, the [writer](/reference/writer) reuses the style ones. A style slot left at 0 is "not recorded": the
writer is canonical there. Characters are stored as their ASCII code, `iachar`.

| Kind | Integer slots | String slots |
|---|---|---|
| heading | 1 `SLOT_HEADING_LEVEL`: 1 to 6<br>2 `SLOT_HEADING_FORM` (style): `HEADING_ATX`, `HEADING_SETEXT`<br>3 `SLOT_HEADING_CLOSING` (style): closing `#`s of an ATX heading | |
| list | 1 `SLOT_LIST_TYPE`: `LIST_BULLET`, `LIST_ORDERED`<br>2 `SLOT_LIST_START`: start number<br>3 `SLOT_LIST_TIGHT`: 1 tight, 0 loose<br>4 `SLOT_LIST_MARKER` (style): bullet `-` `+` `*`, or delimiter `.` `)` | |
| code_block | 1 `SLOT_CODE_FORM` (style): `CODE_INDENTED`, `CODE_FENCED`<br>2 `SLOT_CODE_FENCE_CHAR` (style): `` ` `` or `~`<br>3 `SLOT_CODE_FENCE_LENGTH` (style): 3 or more | 1 `STRING_LITERAL`: the content<br>2 `STRING_INFO`: the info string |
| thematic_break | 1 `SLOT_BREAK_CHAR` (style): `-`, `*` or `_` | |
| emph, strong | 1 `SLOT_EMPHASIS_CHAR` (style): `*` or `_` | |
| link, image | 1 `SLOT_LINK_FORM` (style): `LINK_INLINE`, `LINK_FULL`, `LINK_COLLAPSED`, `LINK_SHORTCUT`, `LINK_AUTOLINK` | 1 `STRING_DESTINATION`<br>2 `STRING_TITLE`<br>3 `STRING_LABEL` |
| link_reference_definition | | 1 `STRING_DESTINATION`<br>2 `STRING_TITLE`<br>3 `STRING_LABEL` |
| linebreak | 1 `SLOT_LINEBREAK_FORM` (style): `LINEBREAK_BACKSLASH`, `LINEBREAK_SPACES`<br>2 `SLOT_LINEBREAK_SPACES` (style): the spaces before the line ending | |
| code | 1 `SLOT_CODE_TICKS` (style): backticks of the delimiters | 1 `STRING_LITERAL`<br>2 `STRING_RAW` (style): the content as written (line endings, padding spaces), when it is not the literal |
| text, html_inline, html_block | | 1 `STRING_LITERAL` |
| extension kinds | the extension's own | 1 `STRING_LITERAL` by convention, the rest the extension's own |
| document, block_quote, item, paragraph, softbreak | | |

Slots no constant names are free. The block parser records the style slots above and no other
([Blocks](/reference/blocks#style-slots)); the inline parser records `SLOT_EMPHASIS_CHAR` of emphasis and strong
emphasis ([Inlines](/reference/inlines#emphasis)), `SLOT_LINK_FORM` of every link and image and, for the three
reference forms, the label as written in `STRING_LABEL` ([Links and references](/reference/links#the-form-and-the-label)),
the form of a hard line break (`SLOT_LINEBREAK_FORM`, `SLOT_LINEBREAK_SPACES`) and a code span's delimiters and content
as written (`SLOT_CODE_TICKS`, `STRING_RAW`) ([Inlines](/reference/inlines)).

## Typed accessors

They check the kind: on a node of another kind they return the default (0, false, empty) with `BARUCH_ERR_KIND`.
A string accessor (`literal`, `info`, `destination`, `title`, `label`, and `line`, `source_slice` and the attributes'
ones) allocates its result once: the value is assigned on the branch that finds it, never after an empty string.

| Method | Kinds | |
|---|---|---|
| `heading_level(n)`, `set_heading_level(n, level)` | heading | 1 to 6 |
| `list_type(n)`, `set_list_type(n, ltype)` | list | `LIST_BULLET` or `LIST_ORDERED` |
| `list_start(n)`, `set_list_start(n, start)` | list | 0 or more |
| `list_tight(n)`, `set_list_tight(n, tight)` | list | logical |
| `literal(n)`, `set_literal(n, value)` | text, code, html_inline, html_block, code_block, extension kinds | the content |
| `info(n)`, `set_info(n, value)` | code_block | the info string |
| `destination(n)`, `set_destination(n, value)` | link, image, link_reference_definition | |
| `title(n)`, `set_title(n, value)` | link, image, link_reference_definition | |
| `label(n)`, `set_label(n, value)` | link, image, link_reference_definition | the reference label as written |

## Attributes

| Method | |
|---|---|
| `set_attribute(n, name, value, stat, errmsg)` | set (or replace) an attribute; the name is not empty, the value may be |
| `attribute(n, name, found, stat, errmsg)` | its value, empty if absent (`found` tells) |
| `has_attribute(n, name)` | |
| `attributes_number(n)` | |
| `attribute_name(n, i)`, `attribute_value(n, i)` | the i-th, in the order they were first set |
| `remove_attribute(n, name)` | nothing happens if absent |

Names are compared byte by byte (`"id"` is not `"id "`). Any kind can carry attributes.

## Equality

| Method | |
|---|---|
| `equal(other, path, difference)` | true if two documents mean the same: kinds, structure, processed text, semantic slots, attributes; spans and style ignored |

What it compares per kind, and the path of the first difference: [Equality](/reference/equality).

## Errors

Every method that can fail has optional `stat` and `errmsg` ([Conventions](/guide/conventions)): `BARUCH_OK` (0) and an
empty message on success; otherwise a code and a sentence naming the method and the values, for example
`markdown_document%heading_level: node 2 is a paragraph, not a heading`. Without `stat` the method returns its
default result and nothing stops.

The checks are the public API's: they catch a client's wrong handle, however the tree was made. The library's own
traversal, the parser, the HTML renderer, the walk and the tree writer, reads the tree it is working on through
internal **trusted reads**, not exported by `use baruch` (`node_kind_trusted`, `first_child_trusted`,
`literal_trusted`...): the same result as the public accessor for every handle (the default for one that is not a
live node, or a node of another kind), without the status, so a read costs no check, no status reset and no dynamic
dispatch. A client calling `node_kind`, `literal` or any other accessor gets the checks, the codes and the messages
of this section.

The renderer and the tree writer also read the strings **in place**, through internal procedures that are not
exported either: `put_string_trusted` and `put_source_trusted` append a node's string (a literal, a destination, a
title) or bytes of the source to the caller's buffer, straight from the pool, each byte through a 256-entry escape
table when the caller gives one (`byte_escapes`: HTML text, an `href`); `string_length_trusted`,
`string_count_trusted`, `string_char_trusted` (the first or last UTF-8 character), `string_equals_trusted` and
`source_byte_trusted` answer a question about a string without copying it. A literal goes from the pool to the HTML
in one pass, with no allocated copy.

The parsers write the tree they build the same way, through internal **trusted writes** (`new_node_trusted`,
`append_child_trusted`, `set_span_trusted`, `set_int_slot_trusted`, `set_string_trusted`, with `insert_before_trusted`):
the values the public methods would accept, without the handle, kind and cycle checks and without the status, which
fail only when memory does (`BARUCH_ERR_ALLOCATION`). A node an extension's hook returns is linked only after the
parser's contract has checked it ([Extensions](/reference/extensions#the-contract)).

| Code | |
|---|---|
| `BARUCH_OK` | success |
| `BARUCH_ERR_ARGUMENT` | a value out of range: a heading level of 7, a slot of 0, an unregistered kind, an empty name |
| `BARUCH_ERR_NODE` | a handle that is not a live node: 0, beyond `last_node()`, a tombstone |
| `BARUCH_ERR_KIND` | a typed accessor on a node of another kind |
| `BARUCH_ERR_LINK` | an edit that would break the tree: a cycle, the root moved or unlinked, a sibling with no parent |
| `BARUCH_ERR_ALLOCATION` | memory could not be allocated |
| `BARUCH_ERR_IO` | a file could not be opened, read or written ([Input](/reference/input#errors)) |
| `BARUCH_ERR_CONTRACT` | an extension broke the hook contract during a parse ([Extensions](/reference/extensions#the-contract)) |
