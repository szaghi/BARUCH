# VitePress

The VitePress syntax measured in the owner's documentation: types a client registers in its
[options](/reference/extensions#the-options), each written through the public [extension interface](/reference/extensions)
alone. The core stays CommonMark; a parse uses the extensions registered and enabled in the options it is given.

```fortran
use baruch
type(markdown_options) :: options

call options%register(vp_container_extension())   ! name "container"
call options%parse(doc)
```

::: info Status (plan phase 6)
Written: custom containers (step 6.1). Each extension is measured on fixtures whose HTML is VitePress's own
([Conformance](/reference/conformance#vitepress)).
:::

| Type | Name | Kinds | Plan step |
|---|---|---|---|
| `vp_container_extension` | `container` | `NODE_VP_CONTAINER` (1200), `NODE_VP_CONTAINER_TITLE` (1201) | 6.1 |

The VitePress extensions number their kinds from 1200 to 1299; a client's own extensions can take any other number from
`NODE_EXTENSION_FIRST` (1000) up ([Kinds](/reference/extensions#kinds)). Their HTML is VitePress's where BARUCH can
reproduce it (the reference, its version and what is not reproduced: [Conformance](/reference/conformance#vitepress)).

## Containers

VitePress's custom containers (guide "Markdown Extensions"; markdown-it-container 4 in VitePress 1.6.4):

```markdown
::: tip Run the tests
`fobis build --mode tests-gnu`, then `bash scripts/run_tests.sh`.
:::

:::: details Nested
::: warning
Containers nest with longer markers outside.
:::
::::
```

- An **opening line** is three or more `:` (at most three spaces before them), then a name and, for the boxes, an
  optional title. The name is the first word of what follows the colons, with or without a space between (`:::tip`):
  `tip`, `info`, `warning`, `danger`, `details` (the boxes), `v-pre`, `raw`, `code-group`. Another name leaves the line
  to the core (a paragraph's text). It interrupts a paragraph; indented by four columns or more it is the core's
  indented code.
- A **closing line** is at least as many `:` as the opening line's, then nothing but spaces. It is searched on every
  line of the container, before the blocks inside are asked: a `:::` inside a fenced code block of the container
  closes the container, as markdown-it-container's line scan does. Containers nest with **longer markers outside**
  (`::::` around `:::`): a `:::` line closes every open container of three colons.
- Everything between is the **content**, read as blocks. A container never closed ends with its parent: the document,
  a list item, a block quote.

### The tree

| Node | Kind | | Fields |
|---|---|---|---|
| container | `NODE_VP_CONTAINER` (1200), block | holds the content's blocks | `SLOT_VP_CONTAINER_TYPE` (integer slot 1): `VP_CONTAINER_TIP` (1), `_INFO` (2), `_WARNING` (3), `_DANGER` (4), `_DETAILS` (5), `_V_PRE` (6), `_RAW` (7), `_CODE_GROUP` (8); for `v-pre`, `raw` and `code-group`, the text after the name (unused by VitePress) as `STRING_LITERAL` |
| container title | `NODE_VP_CONTAINER_TITLE` (1201), block of inline content | a box's title, when the source gives one: the container's first child | its inline nodes: emphasis, code spans, links (VitePress renders the title as Markdown) |

The walk reports both as blocks.

### HTML

VitePress's:

| Container | HTML |
|---|---|
| `tip`, `info`, `warning`, `danger` | `<div class="tip custom-block"><p class="custom-block-title">TIP</p>` (the title, else `TIP`, `INFO`, `WARNING`, `DANGER`), the content, `</div>` |
| `details` | `<details class="details custom-block"><summary>Details</summary>` (the title, else `Details`), the content, `</details>` |
| `v-pre` | `<div v-pre>`, the content, `</div>` |
| `raw` | `<div class="vp-raw">`, the content, `</div>` |
| `code-group` | `<div class="vp-code-group vp-adaptive-theme"><div class="tabs">` one radio input and label per tab `</div><div class="blocks">`, the content, `</div></div>` |

A code group's tabs are its fenced code blocks (the title is the info string's `[...]`, else its language, else `txt`)
and its HTML blocks with a `data-title="..."`. VitePress draws the tabs' ids at random; BARUCH numbers them in document
order (`group-1`, `tab-1`, `tab-2`, ...), so the HTML of a document is always the same.

### Written back

The opening line (`:::`, the name, the title written as inline Markdown or the literal), the content, the closing line.
The colons are the source's (three for a container built by hand), and more than those of any container inside: a
container written inside another always reads back inside it.
