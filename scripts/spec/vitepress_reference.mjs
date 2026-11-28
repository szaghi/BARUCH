// The expected HTML of BARUCH's VitePress suites, from the reference implementation (plan szaghi/BARUCH#1, phase 6).
//
// Usage: node scripts/spec/vitepress_reference.mjs [--check] FILE...
//
// FILE is a source of a vp-* suite (src/tests/spec/vitepress/*.txt, the spec.txt format: each example's Markdown, a
// line ".", its HTML, between fences of 32 backticks). The script renders every example's Markdown with the reference
// and writes the result as the example's HTML, in place; with --check it only compares and exits 1 on a difference.
// It runs locally, never in CI: the suites read the committed files (scripts/spec/fixtures.py pins their SHA-256).
//
// The reference is VitePress's own Markdown renderer, `createMarkdownRenderer` of the vitepress package installed for
// the docs (docs/node_modules: VitePress 1.6.4, which bundles markdown-it 14.1, markdown-it-container 4,
// markdown-it-attrs 4.3, markdown-it-anchor 9.2, @mdit-vue/plugin-frontmatter and plugin-toc 2.1; markdown-it-mathjax3
// 4.3.2 for math), with VitePress's defaults but for what BARUCH does not reproduce:
//
// - code highlighting off (`highlight` returning '': markdown-it's own <pre><code class="language-X">), and the
//   pre-wrapper of VitePress (a <div class="language-X"> with a copy button around every fence) undone: BARUCH
//   renders a code block as CommonMark does;
// - automatic heading ids off (`anchor.level: []`): BARUCH computes no slugs; an explicit `{#id}` still sets one;
// - XHTML void tags (`xhtmlOut: true`: <br />, <img ... />), as CommonMark's reference renderer writes them;
// - code groups: the random ids of the tabs (nanoid) numbered in document order, `group-1`, `tab-1`, ...;
// - math: markdown-it-mathjax3 typesets with MathJax into SVG; its parse is kept and its renderer replaced by BARUCH's
//   form, `<span class="math inline">\(...\)</span>` and `<div class="math display">\[...\]</div>`;
// - snippet imports (`<<<`): VitePress reads the file; BARUCH never does, the parse is kept and the renderer replaced
//   by BARUCH's form, a `<div class="vp-snippet">` with the path, region, lines, language and title as data-*.
import { readFileSync, writeFileSync } from 'node:fs'
import { dirname, resolve } from 'node:path'
import { fileURLToPath } from 'node:url'

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..', '..')
const { createMarkdownRenderer } = await import(resolve(root, 'docs/node_modules/vitepress/dist/node/index.js'))
const FENCE = '`'.repeat(32)

const md = await createMarkdownRenderer('@', {
  highlight: () => '',
  anchor: { level: [] },
  xhtmlOut: true,
  math: true,
}, '/', { warn: () => {}, error: () => {}, info: () => {} })

const escapeHtml = md.utils.escapeHtml
const plain = new md.renderer.constructor() // markdown-it's default rules
let source = '' // the example being rendered (the snippet rule reads its lines)

// VitePress's snippet path syntax (vitepress/src/node/markdown/plugins/snippet.ts, rawPathRegexp)
const rawPathRegexp =
  /^(.+?(?:(?:\.([a-z0-9]+))?))(?:(#[\w-]+))?(?: ?(?:{(\d+(?:[,-]\d+)*)? ?(\S+)? ?(\S+)?}))? ?(?:\[(.+)\])?$/
md.renderer.rules.fence = (tokens, idx, options, env, self) => {
  const token = tokens[idx]
  if (token.src) {
    const line = source.split('\n')[token.map[0]]
    const raw = line.trim().slice(3).trim()
    const [, path = '', , region = '', lines = '', lang = '', , title = ''] = rawPathRegexp.exec(raw) || []
    const data = [['path', path], ['region', region.slice(1)], ['lines', lines], ['lang', lang], ['title', title]]
    return '<div class="vp-snippet"' + data.filter(([, v]) => v).map(([k, v]) => ` data-${k}="${escapeHtml(v)}"`).join('')
      + '></div>\n'
  }
  token.info = token.info.replace(/\[.*\]/, '').replace(/ active$/, '').replace(/ active /, ' ')
  return plain.rules.fence(tokens, idx, options, env, self)
}
md.renderer.rules.math_inline = (tokens, idx) =>
  `<span class="math inline">\\(${escapeHtml(tokens[idx].content)}\\)</span>`
md.renderer.rules.math_block = (tokens, idx) =>
  `<div class="math display">\\[${escapeHtml(tokens[idx].content)}\\]</div>\n`

function render(markdown) {
  source = markdown
  let html = md.render(markdown, { path: resolve(root, 'docs/index.md'), relativePath: 'index.md' })
  const ids = new Map()
  html = html.replace(/(name|id|for)="(group|tab)-([^"]*)"/g, (all, attr, kind, id) => {
    const key = kind + ':' + id
    if (!ids.has(key)) ids.set(key, [...ids.keys()].filter((k) => k.startsWith(kind + ':')).length + 1)
    return `${attr}="${kind}-${ids.get(key)}"`
  })
  return html
}

const check = process.argv.includes('--check')
let differences = 0
for (const file of process.argv.slice(2).filter((a) => a !== '--check')) {
  const lines = readFileSync(file, 'utf8').split('\n')
  const out = []
  let state = 0 // 0 text, 1 Markdown, 2 HTML
  let markdown = []
  let n = 0
  for (const line of lines) {
    if (state === 0 && line.startsWith(FENCE + ' example')) {
      state = 1; markdown = []; out.push(line)
    } else if (state === 1 && line === '.') {
      state = 2; out.push(line)
      n += 1
      const html = render(markdown.join('\n').replace(/→/g, '\t') + '\n').replace(/\t/g, '→')
      out.push(...html.replace(/\n$/, '').split('\n').filter((l, i, a) => !(a.length === 1 && l === '')))
    } else if (state === 2 && line === FENCE) {
      state = 0; out.push(line)
    } else if (state === 2) {
      // the old HTML: dropped (rewritten above)
    } else {
      if (state === 1) markdown.push(line)
      out.push(line)
    }
  }
  const text = out.join('\n')
  if (check) {
    if (text !== readFileSync(file, 'utf8')) { console.log(`vitepress_reference: ${file}: differs`); differences++ }
    else console.log(`vitepress_reference: ${file}: ${n} examples equal to the reference`)
  } else {
    writeFileSync(file, text)
    console.log(`vitepress_reference: ${file}: ${n} examples rendered`)
  }
}
process.exit(differences ? 1 : 0)
