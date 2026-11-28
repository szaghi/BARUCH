# Conventions

The rules every page assumes: how BARUCH treats its input, reports a failure, behaves in a parallel program, names a
node and what it exports. The tutorial and the reference rely on them without repeating them.

## Every byte sequence is a document

Parsing never fails: there is no Markdown syntax error, and a malformed input is sanitised, not rejected.

| Input | What BARUCH does |
|---|---|
| UTF-8 | the core encoding |
| malformed UTF-8 sequence, U+0000 | replaced by U+FFFD |
| UTF-8 byte order mark | stripped |
| UTF-16 or UTF-32 with a byte order mark | converted to UTF-8 (StringiFor's `to_utf8`) |
| Latin-1, windows-1252 | converted to UTF-8 when the caller says so (`encoding=`) |
| LF, CR, CRLF line endings | read alike, kept as they are in the buffer (lines indexed); written as LF (CRLF on option) |

Byte offsets (node spans, walk events) refer to the document's own sanitised buffer, which the document keeps and
exposes, not to the caller's original bytes. The rules in detail: [Input](/reference/input).

## Errors are returned, never stopped on

A procedure that can fail has optional `stat` and `errmsg` arguments: `stat = 0` on success, a nonzero code and a
message otherwise. BARUCH never executes `stop` or `error stop`: the caller decides what a failure means. The failures
are few, because parsing never fails:

- input and output (a file that cannot be opened, read or written);
- API misuse (an accessor called on a node of the wrong kind, a handle that is not a node, an `end_list` with no list
  open in the streaming writer);
- an extension breaking the hook contract.

## MPI- and OpenMP-agnostic

BARUCH runs inside parallel programs without knowing it:

- no MPI is linked or called; a program writes one report per rank, or one from rank 0, as it chooses
  ([One report per MPI rank](/manual/cookbook#one-report-per-mpi-rank));
- no mutable module state: no `save` variables, no module variables, no module-level registry (the extensions enabled
  for a parse live in the options object the caller passes);
- reentrant procedures: different threads can parse different documents at the same time, with one options object
  shared by all of them (the parse reads it, never changes it);
- units are opened with `newunit=`; nothing is written to a preconnected unit (`output_unit`, `error_unit`) unless the
  caller passes it;
- errors are returned, never stopped on: no rank or thread takes the program down;
- any number of writers can be open at once.

Verified, not assumed:

| Check | Command | Result |
|---|---|---|
| no state, no fixed unit, no stop in `src/lib` | `bash scripts/audit_state.sh` | 0 SAVE, 0 initialised variables, 0 module variables, 0 fixed or preconnected units, 0 `stop` |
| 8 OpenMP threads | `baruch_test_threads`: the 652 CommonMark examples, each parsed twice (CommonMark alone, and with three extensions, two options objects shared by every thread), rendered as HTML, written back as Markdown and reported by a streaming writer into a file of its own | every output byte-identical to the serial run |

The threaded run passes with **nvfortran** (26.9, `-mp`: `fobis build --mode tests-nvf-omp`; 20 runs of 20) and
**ifx** (2026.2, `-qopenmp`: `fobis build --mode tests-intel --openmp`). Each needs a workaround of a compiler defect
in the library's source, the defect described at the site: nvfortran `-mp` reads a host variable set by a sibling
internal procedure before the call (the writer's emphasis search passes the result back explicitly), ifx 2026.2
`-qopenmp` finalizes a local zero-size array as one element (the "no extension" arrays are allocatable). One compiler
cannot run the threaded test:

- **gfortran** (11 to 16.2, `tests-gnu-omp`): the length of a function result of deferred length
  (`character(:), allocatable`) goes through a `static` temporary of the caller, shared by every thread (GCC PR
  113797). Two threads calling such a function at once corrupt each other's strings, in BARUCH, in StringiFor, in
  any library returning strings this way. A gfortran program calls BARUCH from one thread at a time (MPI ranks are
  processes, not threads: unaffected).

Serially (every other mode), the same test runs and compares; the CI runs it in each compiler's test mode.

## Handles are integers

A node is an integer index into its document, valid while the document lives: editing (append, insert, unlink) never
renumbers nodes. An unlinked node is a tombstone until the caller compacts the document, the one operation that
renumbers.

## Names

`use baruch` is the only module a client needs. The public names are four types, `markdown_document`,
`markdown_options`, `markdown_writer` and `markdown_extension`, the extensions BARUCH ships (`gfm_*_extension`,
`vp_*_extension`, `md4c_underline_extension`) and named constants (node kinds, slots, events, status codes); the
procedures are type-bound methods. The full list: [Reference](/reference/#what-use-baruch-exports). PENF's kinds and StringiFor's `string` are not re-exported: a client that wants them uses those
libraries directly.
