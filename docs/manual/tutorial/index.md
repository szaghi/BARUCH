# Tutorial

Seven chapters, from a document built by hand to an extension of your own, each on a program you can compile and run.
Read them in order: each one uses what the ones before it showed. The code, its output and the figures on every page
are generated from `docs/examples/src` by `scripts/docs_examples.sh`; the [Quick start](/guide/quickstart) shows how to
build a program against the library.

| Chapter | What it shows |
|---|---|
| [1. A document by hand](./01-document) | a tree built node by node, read back through the accessors, misused, edited and compacted |
| [2. Read a document](./02-read) | a file parsed, its tree inspected: what each block means and how it was written |
| [3. Render HTML](./03-render) | an HTML fragment and a standalone page; the tree as the walk's events |
| [4. Inline content](./04-inlines) | code spans, autolinks, raw HTML, references, line breaks, emphasis, links and images in the tree |
| [5. Edit and write back](./05-write) | a parsed document changed and written back, in its own style or the canonical one |
| [6. A run report](./06-report) | a solver-like loop writing its report while it runs, with the streaming writer |
| [7. Write an extension](./07-extension) | a `%%` block and a `%name%` inline through the public interface, a `==` delimiter, the contract |

After the tutorial, the [Cookbook](/manual/cookbook) has short recipes, one task each, and the
[Reference](/reference/) every public entity.
