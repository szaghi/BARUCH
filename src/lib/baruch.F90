!< BARUCH, Bidirectional AST Reader and Unparser for CommonMark, Hookable: the library's entry point.
module baruch
!< BARUCH, Bidirectional AST Reader and Unparser for CommonMark, Hookable: the library's entry point.
!<
!< A client needs `use baruch` only. Exported so far: the document (`markdown_document`, flat node arrays, a string
!< pool, and the sanitised source it is loaded from with its line index), the options (`markdown_options`: the
!< extensions registered and enabled, and `parse`), the extension interface (`markdown_extension`, its hooks, and
!< the `BLOCK_*`, `CONTENT_*` values they answer with), the node kinds with the slot layout and style values
!< (`NODE_*`, `SLOT_*`, `STRING_*`, ...), the walk's events (`EVENT_*`), and the status codes (`BARUCH_OK`,
!< `BARUCH_ERR_*`). `markdown_options%parse` builds the CommonMark block structure (`baruch_blocks`) and the inline
!< content of its paragraphs and headings (`baruch_inlines`), `markdown_options%render_html` writes a tree as HTML
!< (`baruch_html`), `markdown_options%walk` reads it as events (`baruch_walk`), `markdown_document%equal` compares two
!< trees by meaning (submodule `baruch_equal`), `markdown_options%write_markdown` writes a tree back as Markdown
!< (`baruch_writer`); `markdown_writer` writes Markdown block by block while a program runs, flushed after each block
!< (`baruch_stream`). The GFM extensions are types a client registers in its options (`gfm_table_extension`, module
!< `baruch_ext_table`, with its kinds, slots and alignment values; `gfm_strikethrough_extension`, module
!< `baruch_ext_strikethrough`; `gfm_tasklist_extension`, module `baruch_ext_tasklist`;
!< `gfm_autolink_extension`, module `baruch_ext_autolink`; `gfm_alert_extension`, module `baruch_ext_alert`;
!< `gfm_footnote_extension`, module `baruch_ext_footnote`), written through the extension interface only.
!<
!< Kinds come from PENF and text from StringiFor, used here so that the library archive holds them; neither is
!< re-exported, a client uses them directly.
use penf,               only : I4P
use stringifor,         only : string
use baruch_document,    only : markdown_document
use baruch_extension,   only : markdown_extension, BLOCK_UNMATCHED, BLOCK_MATCHED, BLOCK_FINISHED, &
                               CONTENT_NONE, CONTENT_BLOCKS, CONTENT_LINES
use baruch_options,     only : markdown_options
use baruch_stream,      only : markdown_writer
use baruch_ext_table,   only : gfm_table_extension, NODE_GFM_TABLE, NODE_GFM_TABLE_ROW, NODE_GFM_TABLE_CELL, &
                               SLOT_GFM_TABLE_COLUMNS, SLOT_GFM_ROW_HEADER, SLOT_GFM_CELL_ALIGN,         &
                               GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT
use baruch_ext_strikethrough, only : gfm_strikethrough_extension, NODE_GFM_STRIKETHROUGH
use baruch_ext_tasklist, only : gfm_tasklist_extension, NODE_GFM_TASK_MARKER, SLOT_GFM_TASK_CHECKED
use baruch_ext_autolink, only : gfm_autolink_extension, LINK_GFM_AUTOLINK
use baruch_ext_footnote, only : gfm_footnote_extension, NODE_GFM_FOOTNOTE_DEFINITION, NODE_GFM_FOOTNOTE_REFERENCE, &
                                SLOT_GFM_FOOTNOTE_INDEX, SLOT_GFM_FOOTNOTE_RANK
use baruch_ext_alert,    only : gfm_alert_extension, NODE_GFM_ALERT, SLOT_GFM_ALERT_TYPE, GFM_ALERT_NOTE, &
                                GFM_ALERT_TIP, GFM_ALERT_IMPORTANT, GFM_ALERT_WARNING, GFM_ALERT_CAUTION
use baruch_ext_container, only : vp_container_extension, NODE_VP_CONTAINER, NODE_VP_CONTAINER_TITLE,          &
                                 SLOT_VP_CONTAINER_TYPE, VP_CONTAINER_TIP, VP_CONTAINER_INFO, VP_CONTAINER_WARNING, &
                                 VP_CONTAINER_DANGER, VP_CONTAINER_DETAILS, VP_CONTAINER_V_PRE, VP_CONTAINER_RAW,   &
                                 VP_CONTAINER_CODE_GROUP
use baruch_ext_math,     only : vp_math_extension, NODE_VP_MATH_INLINE, NODE_VP_MATH_DISPLAY
use baruch_ext_frontmatter, only : vp_frontmatter_extension, NODE_VP_FRONTMATTER, STRING_VP_FRONTMATTER_LANGUAGE, &
                                   STRING_VP_FRONTMATTER_CLOSING
use baruch_ext_anchor,  only : vp_anchor_extension, NODE_VP_ANCHOR
use baruch_ext_attrs,   only : vp_attrs_extension, NODE_VP_ATTRS
use baruch_ext_import,  only : vp_import_extension, NODE_VP_SNIPPET, NODE_VP_INCLUDE
use baruch_ext_toc,     only : vp_toc_extension, NODE_VP_TOC
use baruch_ext_fence_title, only : vp_fence_title_extension
use baruch_ext_underline, only : md4c_underline_extension, NODE_MD4C_UNDERLINE
use baruch_kinds_nodes, only : NODE_NONE,                                                                          &
                               NODE_DOCUMENT, NODE_BLOCK_QUOTE, NODE_LIST, NODE_ITEM, NODE_CODE_BLOCK,             &
                               NODE_HTML_BLOCK, NODE_PARAGRAPH, NODE_HEADING, NODE_THEMATIC_BREAK,                 &
                               NODE_LINK_REFERENCE_DEFINITION,                                                     &
                               NODE_TEXT, NODE_SOFTBREAK, NODE_LINEBREAK, NODE_CODE, NODE_HTML_INLINE, NODE_EMPH,  &
                               NODE_STRONG, NODE_LINK, NODE_IMAGE,                                                 &
                               NODE_BLOCK_FIRST, NODE_BLOCK_LAST, NODE_INLINE_FIRST, NODE_INLINE_LAST,             &
                               NODE_EXTENSION_FIRST,                                                               &
                               NODE_INT_SLOTS, NODE_STRING_SLOTS,                                                  &
                               SLOT_HEADING_LEVEL, SLOT_HEADING_FORM, SLOT_HEADING_CLOSING,                        &
                               SLOT_LIST_TYPE, SLOT_LIST_START, SLOT_LIST_TIGHT, SLOT_LIST_MARKER,                 &
                               SLOT_CODE_FORM, SLOT_CODE_FENCE_CHAR, SLOT_CODE_FENCE_LENGTH,                       &
                               SLOT_BREAK_CHAR, SLOT_EMPHASIS_CHAR, SLOT_LINK_FORM,                                &
                               SLOT_LINEBREAK_FORM, SLOT_LINEBREAK_SPACES, SLOT_CODE_TICKS,                        &
                               STRING_LITERAL, STRING_INFO, STRING_DESTINATION, STRING_TITLE, STRING_LABEL,        &
                               STRING_RAW,                                                                         &
                               HEADING_ATX, HEADING_SETEXT, LIST_BULLET, LIST_ORDERED, CODE_INDENTED, CODE_FENCED, &
                               LINK_INLINE, LINK_FULL, LINK_COLLAPSED, LINK_SHORTCUT, LINK_AUTOLINK,               &
                               LINEBREAK_BACKSLASH, LINEBREAK_SPACES
use baruch_walk,        only : EVENT_NONE, EVENT_ENTER_BLOCK, EVENT_LEAVE_BLOCK, EVENT_ENTER_SPAN, EVENT_LEAVE_SPAN, &
                               EVENT_TEXT
use baruch_status,      only : BARUCH_OK, BARUCH_ERR_ARGUMENT, BARUCH_ERR_NODE, BARUCH_ERR_KIND, BARUCH_ERR_LINK, &
                               BARUCH_ERR_ALLOCATION, BARUCH_ERR_IO, BARUCH_ERR_CONTRACT
implicit none
private
! the document
public :: markdown_document
! the options
public :: markdown_options
! the streaming writer
public :: markdown_writer
! the extension interface
public :: markdown_extension
public :: BLOCK_UNMATCHED, BLOCK_MATCHED, BLOCK_FINISHED
public :: CONTENT_NONE, CONTENT_BLOCKS, CONTENT_LINES
! the GFM extensions (plan phase 5)
public :: gfm_table_extension, gfm_strikethrough_extension, gfm_tasklist_extension, gfm_autolink_extension
public :: gfm_alert_extension, gfm_footnote_extension
public :: NODE_GFM_TABLE, NODE_GFM_TABLE_ROW, NODE_GFM_TABLE_CELL, NODE_GFM_STRIKETHROUGH, NODE_GFM_TASK_MARKER
public :: SLOT_GFM_TASK_CHECKED, LINK_GFM_AUTOLINK
public :: NODE_GFM_ALERT, SLOT_GFM_ALERT_TYPE
public :: GFM_ALERT_NOTE, GFM_ALERT_TIP, GFM_ALERT_IMPORTANT, GFM_ALERT_WARNING, GFM_ALERT_CAUTION
public :: NODE_GFM_FOOTNOTE_DEFINITION, NODE_GFM_FOOTNOTE_REFERENCE, SLOT_GFM_FOOTNOTE_INDEX, SLOT_GFM_FOOTNOTE_RANK
public :: SLOT_GFM_TABLE_COLUMNS, SLOT_GFM_ROW_HEADER, SLOT_GFM_CELL_ALIGN
public :: GFM_ALIGN_NONE, GFM_ALIGN_LEFT, GFM_ALIGN_CENTER, GFM_ALIGN_RIGHT
! the VitePress extensions (plan phase 6)
public :: vp_container_extension
public :: NODE_VP_CONTAINER, NODE_VP_CONTAINER_TITLE, SLOT_VP_CONTAINER_TYPE
public :: VP_CONTAINER_TIP, VP_CONTAINER_INFO, VP_CONTAINER_WARNING, VP_CONTAINER_DANGER, VP_CONTAINER_DETAILS
public :: VP_CONTAINER_V_PRE, VP_CONTAINER_RAW, VP_CONTAINER_CODE_GROUP
public :: vp_math_extension, NODE_VP_MATH_INLINE, NODE_VP_MATH_DISPLAY
public :: vp_frontmatter_extension, NODE_VP_FRONTMATTER, STRING_VP_FRONTMATTER_LANGUAGE, STRING_VP_FRONTMATTER_CLOSING
public :: vp_anchor_extension, NODE_VP_ANCHOR
public :: vp_attrs_extension, NODE_VP_ATTRS
public :: vp_import_extension, NODE_VP_SNIPPET, NODE_VP_INCLUDE
public :: vp_toc_extension, NODE_VP_TOC
public :: vp_fence_title_extension
! md4c's underline dialect (plan step 6.9, not CommonMark)
public :: md4c_underline_extension, NODE_MD4C_UNDERLINE
! node kinds
public :: NODE_NONE
public :: NODE_DOCUMENT, NODE_BLOCK_QUOTE, NODE_LIST, NODE_ITEM, NODE_CODE_BLOCK, NODE_HTML_BLOCK, NODE_PARAGRAPH
public :: NODE_HEADING, NODE_THEMATIC_BREAK, NODE_LINK_REFERENCE_DEFINITION
public :: NODE_TEXT, NODE_SOFTBREAK, NODE_LINEBREAK, NODE_CODE, NODE_HTML_INLINE, NODE_EMPH, NODE_STRONG, NODE_LINK
public :: NODE_IMAGE
public :: NODE_BLOCK_FIRST, NODE_BLOCK_LAST, NODE_INLINE_FIRST, NODE_INLINE_LAST, NODE_EXTENSION_FIRST
! slot layout and values
public :: NODE_INT_SLOTS, NODE_STRING_SLOTS
public :: SLOT_HEADING_LEVEL, SLOT_HEADING_FORM, SLOT_HEADING_CLOSING
public :: SLOT_LIST_TYPE, SLOT_LIST_START, SLOT_LIST_TIGHT, SLOT_LIST_MARKER
public :: SLOT_CODE_FORM, SLOT_CODE_FENCE_CHAR, SLOT_CODE_FENCE_LENGTH
public :: SLOT_BREAK_CHAR, SLOT_EMPHASIS_CHAR, SLOT_LINK_FORM
public :: SLOT_LINEBREAK_FORM, SLOT_LINEBREAK_SPACES, SLOT_CODE_TICKS
public :: STRING_LITERAL, STRING_INFO, STRING_DESTINATION, STRING_TITLE, STRING_LABEL, STRING_RAW
public :: HEADING_ATX, HEADING_SETEXT, LIST_BULLET, LIST_ORDERED, CODE_INDENTED, CODE_FENCED
public :: LINK_INLINE, LINK_FULL, LINK_COLLAPSED, LINK_SHORTCUT, LINK_AUTOLINK
public :: LINEBREAK_BACKSLASH, LINEBREAK_SPACES
! walk events
public :: EVENT_NONE, EVENT_ENTER_BLOCK, EVENT_LEAVE_BLOCK, EVENT_ENTER_SPAN, EVENT_LEAVE_SPAN, EVENT_TEXT
! status codes
public :: BARUCH_OK, BARUCH_ERR_ARGUMENT, BARUCH_ERR_NODE, BARUCH_ERR_KIND, BARUCH_ERR_LINK, BARUCH_ERR_ALLOCATION
public :: BARUCH_ERR_IO, BARUCH_ERR_CONTRACT
endmodule baruch
