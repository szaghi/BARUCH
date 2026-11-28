#!/usr/bin/env python3
"""Conformance fixtures of BARUCH: one Markdown/HTML pair per spec example (plan szaghi/BARUCH#1, step 1.4).

Usage: python3 -I scripts/spec/fixtures.py [--suite NAME]            write the fixtures of every suite (or of one)
       python3 -I scripts/spec/fixtures.py [--suite NAME] --check    compare them with the pinned source (exit 1 if not)
       python3 -I scripts/spec/fixtures.py --list                    print the suites, one per line:
                                                                      NAME<TAB>DIRECTORY<TAB>EXTENSIONS (comma
                                                                      separated, `-` for none), DIRECTORY relative to
                                                                      the repository root (read by scripts/spec.sh)

Each suite has a pinned source file, committed with its fixtures and checked against the SHA-256 recorded below, and
a fixtures directory holding

- ``index.tsv``: one line per example, ``example<TAB>section<TAB>start_line<TAB>end_line`` (the example number, the
  section of the spec it belongs to, and the lines of the spec it is written on), after a header line;
- ``examples/NNNN.md`` and ``examples/NNNN.html``: the example's Markdown and its expected HTML, ``NNNN`` the example
  number on four digits, the bytes exactly as in the source (UTF-8, LF line endings, tabs kept).

The fixtures are generated, never edited: ``--check`` regenerates them in memory and fails if a file differs, is
missing or is not expected, or if the source does not match its SHA-256. A later suite (GFM, VitePress) adds an entry
to ``SUITES`` with its own reader; ``scripts/spec.sh`` names the same suites.

The GFM suites (plan phase 5) share one pinned source, cmark-gfm's ``test/spec.txt`` (the GFM spec 0.29-gfm with its
examples tagged by extension, kept in ``src/tests/spec/gfm/`` with cmark-gfm's ``COPYING``; the spec text is CC-BY-SA
4.0, its header says so), read as cmark-gfm's ``spec_tests.py`` reads it: examples numbered in the order of the file,
all of them counted, ``→`` a tab. A suite takes the examples tagged with its extension (``table``, ``strikethrough``,
``autolink``; the two task list examples are tagged ``disabled`` in that file, so the suite takes them by section),
each run with that extension alone, as cmark-gfm runs them. Footnotes are not in the spec: their suites read
cmark-gfm's footnote tests, the footnote sections of ``test/extensions.txt`` and the examples of
``test/regression.txt`` tagged ``footnotes`` alone, both pinned in ``src/tests/spec/gfm/`` too. GitHub's alerts have no formal spec: their suite reads
BARUCH's own ``src/tests/spec/gfm/alerts.txt``, written in the same format from GitHub's documented syntax and pinned
the same way.
"""

from __future__ import annotations

import argparse
import functools
import hashlib
import json
import re
import sys
from collections.abc import Callable
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent.parent
SPEC_DIR = ROOT / "src" / "tests" / "spec"


@dataclass(frozen=True)
class Example:
    """One example of a spec: its number, section, lines in the spec, Markdown and expected HTML."""

    number: int
    section: str
    start_line: int
    end_line: int
    markdown: str
    html: str


@dataclass(frozen=True)
class Suite:
    """A conformance suite: its pinned source (URL, SHA-256), its fixtures directory and the reader of its source.

    ``title`` names the specification in the reports; ``extensions`` are the BARUCH extensions the driver enables for
    the suite (none for CommonMark: the core alone). ``source`` is a file of ``source_directory`` (default: the fixtures
    directory itself; the GFM suites share one source in ``src/tests/spec/gfm/``).
    """

    name: str
    title: str
    directory: Path
    source: str
    url: str
    sha256: str
    reader: Callable[[bytes], list[Example]]
    extensions: tuple[str, ...] = ()
    source_directory: Path | None = None

    @property
    def source_path(self) -> Path:
        """The pinned source file."""
        return (self.source_directory or self.directory) / self.source


def read_commonmark_json(data: bytes) -> list[Example]:
    """Read the examples of a CommonMark ``spec.json`` (as ``spec_tests.py --dump-tests`` writes it).

    Parameters
    ----------
    data : bytes
        The JSON file.

    Returns
    -------
    list[Example]
        The examples, in the order of the file.
    """
    return [
        Example(
            number=int(e["example"]),
            section=str(e["section"]),
            start_line=int(e["start_line"]),
            end_line=int(e["end_line"]),
            markdown=str(e["markdown"]),
            html=str(e["html"]),
        )
        for e in json.loads(data.decode("utf-8"))
    ]


SPEC_FENCE = "`" * 32


def read_spec_txt(
    data: bytes,
    tags: frozenset[str],
    section: str | None = None,
    sections: frozenset[str] | None = None,
    exact_tags: bool = False,
    flags_section: bool = False,
) -> list[Example]:
    """Read the examples of a spec in the ``spec.txt`` format (cmark-gfm's ``test/spec_tests.py`` reading).

    Every example is numbered in the order of the file, whatever its tags; the ones kept are those with one of
    ``tags`` among their tags (the words after ``example`` on the opening fence) and, when ``section`` is given, in the
    section of that name (the text of the last ``#`` heading before the example). With ``sections`` the examples of
    those sections are kept whatever their tags (cmark-gfm's ``extensions.txt`` tags none); with ``exact_tags`` an
    example is kept when its tags are exactly ``tags`` (``regression.txt`` tags each example with the extensions it
    runs with).

    Parameters
    ----------
    data : bytes
        The spec file.
    tags : frozenset[str]
        The example tags kept.
    section : str or None
        The section kept, every section when None.
    sections : frozenset[str] or None
        Sections whose examples are kept whatever their tags.
    exact_tags : bool
        Keep an example only when its tags are exactly ``tags``.
    flags_section : bool
        md4c's format: after the HTML a second ``.`` line and the flags the example runs with (not part of the HTML).

    Returns
    -------
    list[Example]
        The examples kept, in the order of the file.
    """
    examples: list[Example] = []
    number = 0
    start = 0
    state = 0  # 0 text, 1 the example's Markdown, 2 its HTML
    example_tags: list[str] = []
    heading = ""
    markdown: list[str] = []
    html: list[str] = []
    for n, line in enumerate(data.decode("utf-8").splitlines(keepends=True), start=1):
        stripped = line.strip()
        if stripped.startswith(SPEC_FENCE + " example"):
            state = 1
            example_tags = stripped[len(SPEC_FENCE + " example") :].split()
        elif stripped == SPEC_FENCE:
            state = 0
            number += 1
            if sections is not None:
                kept = heading in sections
            elif exact_tags:
                kept = frozenset(example_tags) == tags
            else:
                kept = bool(tags.intersection(example_tags)) and (section is None or heading == section)
            if kept:
                examples.append(
                    Example(
                        number=number,
                        section=heading,
                        start_line=start,
                        end_line=n,
                        markdown="".join(markdown).replace("\u2192", "\t"),
                        html="".join(html).replace("\u2192", "\t"),
                    )
                )
            start = 0
            markdown = []
            html = []
        elif stripped == "." and state == 2 and flags_section:
            state = 3
        elif stripped == ".":
            state = 2
        elif state == 1:
            if start == 0:
                start = n - 1
            markdown.append(line)
        elif state == 2:
            html.append(line)
        elif state == 0 and line.startswith("#"):
            match = HEADING.match(line)
            if match:
                heading = line[match.end() :].strip()
    return examples


HEADING = re.compile("#+ ")
GFM_DIR = SPEC_DIR / "gfm"
GFM_SOURCE = "spec.txt"
GFM_URL = "https://raw.githubusercontent.com/github/cmark-gfm/0.29.0.gfm.14/test/spec.txt"
GFM_SHA256 = "7d8e5814befec287ac116786d81ff14e0adc9b13295b4494649e995408fd871c"
GFM_TITLE = "GFM 0.29-gfm (cmark-gfm 0.29.0.gfm.14 test/spec.txt)"


def gfm_suite(name: str, tag: str, extension: str, section: str | None = None) -> Suite:
    """Return a GFM suite: the examples of the pinned ``spec.txt`` tagged ``tag`` (in ``section``), one extension."""
    return Suite(
        name=name,
        title=GFM_TITLE,
        directory=GFM_DIR / name.removeprefix("gfm-"),
        source=GFM_SOURCE,
        url=GFM_URL,
        sha256=GFM_SHA256,
        reader=functools.partial(read_spec_txt, tags=frozenset({tag}), section=section),
        extensions=(extension,),
        source_directory=GFM_DIR,
    )


VP_DIR = SPEC_DIR / "vitepress"
VP_URL = (
    "written for BARUCH from VitePress's guide (Markdown Extensions) and its plugins' tests; HTML by VitePress 1.6.4 "
    "(scripts/spec/vitepress_reference.mjs)"
)


def vp_suite(name: str, extensions: tuple[str, ...], sha256: str, title: str) -> Suite:
    """Return a VitePress suite: every example of ``src/tests/spec/vitepress/<feature>.txt``, its extensions."""
    feature = name.removeprefix("vp-")
    return Suite(
        name=name,
        title=title,
        directory=VP_DIR / feature,
        source=f"{feature}.txt",
        url=VP_URL,
        sha256=sha256,
        reader=functools.partial(read_spec_txt, tags=frozenset(), exact_tags=True),
        extensions=extensions,
        source_directory=VP_DIR,
    )


SUITES: dict[str, Suite] = {
    "commonmark": Suite(
        name="commonmark",
        title="CommonMark 0.31.2",
        directory=SPEC_DIR / "commonmark-0.31.2",
        source="spec.json",
        url="https://spec.commonmark.org/0.31.2/spec.json",
        sha256="d431b29d97b6f73e69d547109cf5081578fac931e72afe95639ebe766c1b2a20",
        reader=read_commonmark_json,
    ),
    "gfm-table": gfm_suite("gfm-table", "table", "table"),
    "gfm-strikethrough": gfm_suite("gfm-strikethrough", "strikethrough", "strikethrough"),
    "gfm-tasklist": gfm_suite("gfm-tasklist", "disabled", "tasklist", section="Task list items (extension)"),
    "gfm-autolink": gfm_suite("gfm-autolink", "autolink", "autolink"),
    "gfm-footnote": Suite(
        name="gfm-footnote",
        title="cmark-gfm 0.29.0.gfm.14 test/extensions.txt, the footnote sections",
        directory=GFM_DIR / "footnote",
        source="extensions.txt",
        url="https://raw.githubusercontent.com/github/cmark-gfm/0.29.0.gfm.14/test/extensions.txt",
        sha256="a2a45e98be9fca95f564f927265a0f63beea6cae5369d1cf4bde44caa51b2a3a",
        reader=functools.partial(
            read_spec_txt,
            tags=frozenset(),
            sections=frozenset(
                {
                    "Footnotes",
                    "When a footnote is used multiple times, we insert multiple backrefs.",
                    "Footnote reference labels are href escaped",
                }
            ),
        ),
        extensions=("footnote",),
        source_directory=GFM_DIR,
    ),
    "gfm-footnote-regression": Suite(
        name="gfm-footnote-regression",
        title="cmark-gfm 0.29.0.gfm.14 test/regression.txt, the examples run with footnotes alone",
        directory=GFM_DIR / "footnote-regression",
        source="regression.txt",
        url="https://raw.githubusercontent.com/github/cmark-gfm/0.29.0.gfm.14/test/regression.txt",
        sha256="0920d7e8134d5e4ec3693f3f52d904b42de45e23a66c29f54fe714dc54213fd9",
        reader=functools.partial(read_spec_txt, tags=frozenset({"footnotes"}), exact_tags=True),
        extensions=("footnote",),
        source_directory=GFM_DIR,
    ),
    "gfm-alert": Suite(
        name="gfm-alert",
        title="GitHub alerts (BARUCH's fixtures, from GitHub's documented syntax)",
        directory=GFM_DIR / "alert",
        source="alerts.txt",
        url="written for BARUCH from https://docs.github.com/en/get-started/writing-on-github/"
        "getting-started-with-writing-and-formatting-on-github/basic-writing-and-formatting-syntax#alerts",
        sha256="5753a3e65ce5ea928abb70a9b4d51ae343daea047c26847c760076928cac90a6",
        reader=functools.partial(read_spec_txt, tags=frozenset({"alert"})),
        extensions=("alert",),
        source_directory=GFM_DIR,
    ),
    "md4c-underline": Suite(
        name="md4c-underline",
        title="md4c 0.6.0 test/spec-underline.txt (MD_FLAG_UNDERLINE)",
        directory=SPEC_DIR / "md4c" / "underline",
        source="spec-underline.txt",
        url="https://raw.githubusercontent.com/mity/md4c/v0.6.0/test/spec-underline.txt",
        sha256="c4588feccb2d611db3d57e5260c0b166fcef60377e541380261136c9a33f756f",
        reader=functools.partial(read_spec_txt, tags=frozenset(), exact_tags=True, flags_section=True),
        extensions=("underline",),
        source_directory=SPEC_DIR / "md4c",
    ),
    "vp-container": vp_suite(
        "vp-container",
        ("container",),
        "fb8b86ed43c16a6a4ed3393407b715870d4fdecf5b02fcd064faeb7cd99a2907",
        "VitePress custom containers (BARUCH's fixtures, HTML by VitePress 1.6.4)",
    ),
    "vp-math": vp_suite(
        "vp-math",
        ("math",),
        "12799485ba0faea98b0139bb510d69f5762089de19870024429d93a676830b26",
        "Math, markdown-it-mathjax3 syntax (BARUCH's fixtures, HTML by VitePress 1.6.4, math in BARUCH's form)",
    ),
    "vp-frontmatter": vp_suite(
        "vp-frontmatter",
        ("frontmatter",),
        "227bdaf66b2879ab77239e4d8a996ad70abb1c2937363c5834df74a3c28b0588",
        "Front matter (BARUCH's fixtures, HTML by VitePress 1.6.4)",
    ),
    "vp-anchor": vp_suite(
        "vp-anchor",
        ("anchor",),
        "4e939c94b9d5d8517d6803f11eb89fc78c76f89d32697336f62caff87271521e",
        "Heading anchors (BARUCH's fixtures, HTML by VitePress 1.6.4)",
    ),
    "vp-attrs": vp_suite(
        "vp-attrs",
        ("attrs",),
        "774e97bcabde99d1f775e9c24ed1e2445ad0fae5122626f8610048f7fbdc6c17",
        "Attributes (BARUCH's fixtures, HTML by VitePress 1.6.4)",
    ),
    "vp-import": vp_suite(
        "vp-import",
        ("import",),
        "764dcdeca081a2891023805463894c4dbfa01ebd01d39dfaccb01cb2eb59f6cf",
        "Snippet imports and file inclusions (BARUCH's fixtures, HTML by VitePress 1.6.4, snippets in BARUCH's form)",
    ),
    "vp-toc": vp_suite(
        "vp-toc",
        ("toc", "anchor"),
        "cda5245db9ee37025d4713f88d3a717832c4c708d038d02070b2d90b4f9d23c0",
        "Table of contents marker (BARUCH's fixtures, HTML by VitePress 1.6.4; with the anchors, for explicit ids)",
    ),
    "vp-fence-title": vp_suite(
        "vp-fence-title",
        ("fence_title",),
        "0e46e05e9574c0c3000a854d8603e5bf11a8cec392e76340d1932f34d12dd88f",
        "Fence titles (BARUCH's fixtures, HTML by VitePress 1.6.4)",
    ),
}


def expected_files(suite: Suite) -> dict[str, bytes]:
    """Return the fixtures of a suite as they must be: relative path to bytes.

    Parameters
    ----------
    suite : Suite
        The suite.

    Returns
    -------
    dict[str, bytes]
        ``index.tsv`` and every ``examples/NNNN.md``, ``examples/NNNN.html``.

    Raises
    ------
    SystemExit
        If the source is missing or does not match its SHA-256.
    """
    path = suite.source_path
    if not path.is_file():
        sys.exit(f"fixtures: {suite.name}: missing source {path.relative_to(ROOT)} (download {suite.url})")
    data = path.read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if digest != suite.sha256:
        sys.exit(f"fixtures: {suite.name}: {path.relative_to(ROOT)} has SHA-256 {digest}, pinned {suite.sha256}")
    examples = suite.reader(data)
    numbers = [e.number for e in examples]
    if len(set(numbers)) != len(numbers):
        sys.exit(f"fixtures: {suite.name}: duplicated example numbers")
    index = ["example\tsection\tstart_line\tend_line"]
    files: dict[str, bytes] = {}
    for e in examples:
        if "\t" in e.section or "\n" in e.section:
            sys.exit(f"fixtures: {suite.name}: example {e.number}: a tab or line feed in the section name")
        index.append(f"{e.number}\t{e.section}\t{e.start_line}\t{e.end_line}")
        files[f"examples/{e.number:04d}.md"] = e.markdown.encode("utf-8")
        files[f"examples/{e.number:04d}.html"] = e.html.encode("utf-8")
    files["index.tsv"] = ("\n".join(index) + "\n").encode("utf-8")
    return files


def existing_files(suite: Suite) -> set[str]:
    """Return the generated files present on disk: ``index.tsv`` and the files under ``examples/``."""
    present = {
        p.relative_to(suite.directory).as_posix() for p in (suite.directory / "examples").glob("*") if p.is_file()
    }
    if (suite.directory / "index.tsv").is_file():
        present.add("index.tsv")
    return present


def write(suite: Suite) -> None:
    """Write the fixtures of a suite, removing the generated files that are no longer expected."""
    files = expected_files(suite)
    (suite.directory / "examples").mkdir(parents=True, exist_ok=True)
    for name in sorted(existing_files(suite) - files.keys()):
        (suite.directory / name).unlink()
    for name, data in files.items():
        target = suite.directory / name
        if not target.is_file() or target.read_bytes() != data:
            target.write_bytes(data)
    print(f"fixtures: {suite.name}: {(len(files) - 1) // 2} examples in {suite.directory.relative_to(ROOT)}")


def check(suite: Suite) -> int:
    """Compare the fixtures of a suite with its pinned source; return the number of differences (each printed)."""
    files = expected_files(suite)
    present = existing_files(suite)
    differences = 0
    for name in sorted(files.keys() | present):
        target = suite.directory / name
        if name not in files:
            print(f"fixtures: {suite.name}: unexpected {target.relative_to(ROOT)}")
        elif name not in present:
            print(f"fixtures: {suite.name}: missing {target.relative_to(ROOT)}")
        elif target.read_bytes() != files[name]:
            print(f"fixtures: {suite.name}: differs {target.relative_to(ROOT)}")
        else:
            continue
        differences += 1
    if differences == 0:
        print(f"fixtures: {suite.name}: {(len(files) - 1) // 2} examples equal to the pinned {suite.source}")
    return differences


def main() -> int:
    """Write or check the fixtures of the suites named on the command line."""
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--suite", choices=sorted(SUITES), help="one suite (default: every suite)")
    parser.add_argument("--check", action="store_true", help="compare with the pinned source, exit 1 on a difference")
    parser.add_argument("--list", action="store_true", help="print the suites: name, directory, extensions")
    args = parser.parse_args()
    if args.list:
        for s in SUITES.values():
            print(f"{s.name}\t{s.directory.relative_to(ROOT).as_posix()}\t{','.join(s.extensions) or '-'}")
        return 0
    suites = [SUITES[args.suite]] if args.suite else list(SUITES.values())
    if args.check:
        return 1 if sum(check(s) for s in suites) > 0 else 0
    for s in suites:
        write(s)
    return 0


if __name__ == "__main__":
    sys.exit(main())
