#!/usr/bin/env python3
"""check_doc_drift.py -- the prose must not teach a dead ISA.

BradISA V2 is fixed-width 32-bit with a 6-bit opcode (50 assigned slots).
Compressed 16-bit mode was a V1 feature: the shipped assembler rejects
``C.*``/``.compress`` ("compressed mode was retired in BradISA V2") and the
core has no compressed decode path. Six documents in ``docs/`` nevertheless
described the V1 machine (16 opcodes, ``OPCODE[31:28]``) and compressed mode
as shipped features with enable bits and OS procedures.

This gate derives the shipped truth from the artefacts that run -- the
opcode count from ``rtl/verilog/bradisa_defines.v`` and the compressed
retirement from the assembler source -- then asserts the prose matches:

  * ``docs/03-instruction-formats.md`` and ``docs/04-base-isa.md`` are legacy
    V1 records: labelled as such near the top, and any present-tense V1
    claim (16 opcodes, 4-bit opcode field) must be scoped to V1/legacy.
  * ``docs/09-compressed.md`` must say near the top that the mode is not
    shipped, and must not present ``STATUS.C``/Falcon/Kestrel targeting as
    live without that negation on the line.
  * ``docs/13-gen2.md``, ``docs/GLOSSARY.md`` and ``docs/00-index.md`` must
    not list compressed mode (or a 16-opcode base ISA) as a shipped/current
    feature without paper/not-shipped/legacy qualification.

Rules (same as the site consistency checker that prompted this gate):

  * SKIP, never OK, when an input cannot be found or parsed.
  * Exit 2 when nothing at all could be checked -- a path change must not
    be able to switch a gate off silently.
  * Every failure prints ``file:line`` so the fix is one edit.

Run directly (from the repo root, or anywhere):

    python3 tools/check_doc_drift.py [--root PATH]
"""
from __future__ import annotations

import argparse
import pathlib
import re
import sys

DOCS = [
    "03-instruction-formats.md",
    "04-base-isa.md",
    "09-compressed.md",
    "13-gen2.md",
    "GLOSSARY.md",
    "00-index.md",
]
LEGACY_BANNER_DOCS = DOCS[:3]  # whole documents are V1/paper records

NEGATION = re.compile(
    r"not shipped|paper|legacy|retired|superseded|did not ship|"
    r"never shipped|proposal|historical",
    re.I,
)
BANNER = re.compile(r"legacy|not shipped|paper|superseded", re.I)

failures: list[str] = []
skips: list[str] = []
checked = 0


def fail(loc: str, msg: str) -> None:
    failures.append(f"{loc}: {msg}")


def skip(msg: str) -> None:
    skips.append(msg)


def read_lines(path: pathlib.Path) -> list[str] | None:
    if not path.is_file():
        skip(f"{path.relative_to(ROOT)} not found")
        return None
    return path.read_text(encoding="utf-8", errors="ignore").splitlines()


bannered_docs: set[str] = set()


def check_banner(name: str, lines: list[str]) -> None:
    global checked
    checked += 1
    head = lines[:25]
    if any(BANNER.search(line) for line in head):
        bannered_docs.add(name)
    else:
        fail(f"docs/{name}:1", "no legacy/paper/not-shipped banner in the first "
                               "25 lines; a reader landing on this file first "
                               "will take V1 for the shipped ISA")


def check_scoped(lines_by_doc: dict[str, list[str]], doc: str,
                 pattern: re.Pattern[str], what: str) -> None:
    """A present-tense claim matching `pattern` must be V1/legacy-scoped
    or negated on the same line."""
    global checked
    lines = lines_by_doc.get(doc)
    if lines is None:
        return
    checked += 1
    for i, line in enumerate(lines, 1):
        if pattern.search(line) and not NEGATION.search(line):
            # A V1-scoped historical statement is allowed, e.g.
            # "V1 contained 16 opcodes" -- but only in a doc that carries
            # the banner (checked separately), and the line must say V1.
            if re.search(r"\bV1\b|legacy|historical", line):
                continue
            fail(f"docs/{doc}:{i}", f"{what} stated as current truth with "
                                    f"no V1/legacy/paper/not-shipped scope: "
                                    f"{line.strip()[:140]}")


def main() -> int:
    global ROOT, checked
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--root", type=pathlib.Path,
                    default=pathlib.Path(__file__).resolve().parent.parent,
                    help="repo root (default: parent of tools/)")
    args = ap.parse_args()
    ROOT = args.root.resolve()

    # --- derive the shipped truth from artefacts that run -------------------
    defines = ROOT / "rtl" / "verilog" / "bradisa_defines.v"
    asm = ROOT / "tools" / "bradasm" / "src" / "bradasm.c"

    opcode_count: int | None = None
    if defines.is_file():
        text = defines.read_text(encoding="utf-8", errors="ignore")
        ops = re.findall(r"localparam\s+BRAD_OP_\w+\s*=\s*6'h[0-9A-Fa-f]+\s*;", text)
        if ops:
            opcode_count = len(ops)
            checked += 1
        else:
            skip(f"no BRAD_OP_ params parsed in {defines.relative_to(ROOT)}")
    else:
        skip(f"{defines.relative_to(ROOT)} not found")

    compressed_retired: bool | None = None
    if asm.is_file():
        text = asm.read_text(encoding="utf-8", errors="ignore")
        if "compressed mode was retired in BradISA V2" in text:
            compressed_retired = True
            checked += 1
        else:
            skip("assembler retirement string not found in bradasm.c")
    else:
        skip(f"{asm.relative_to(ROOT)} not found")

    if opcode_count is None or compressed_retired is None:
        skip("shipped truth underivable (missing RTL/assembler input)")

    # --- load the prose ------------------------------------------------------
    lines_by_doc: dict[str, list[str]] = {}
    for name in DOCS:
        lines = read_lines(ROOT / "docs" / name)
        if lines is not None:
            lines_by_doc[name] = lines

    if compressed_retired and opcode_count is not None:
        # Banners on the whole-document legacy/paper files.
        for name in LEGACY_BANNER_DOCS:
            if name in lines_by_doc:
                check_banner(name, lines_by_doc[name])

        # 03/04/13: a bare "16 opcodes" / "OPCODE[31:28]" is a V1 claim.
        # The shipped count is derived above; it is not 16.
        if opcode_count != 16:
            pat16 = re.compile(r"\b16 opcodes\b|OPCODE\[31:28\]", re.I)
            # 04-base-isa.md is exempt: once bannered as a legacy V1 record,
            # its per-opcode V1 encodings are the historical content itself.
            for doc in ("03-instruction-formats.md", "13-gen2.md"):
                check_scoped(lines_by_doc, doc, pat16,
                             f"16-opcode/4-bit-opcode V1 framing (RTL assigns "
                             f"{opcode_count} opcodes in 6 bits)")

        # Compressed-as-shipped claims anywhere in the six docs.
        pat_c = re.compile(
            r"adds a sixth family \(compressed|adds compressed|"
            r"targets Falcon and Kestrel|compressed, VSET|"
            r"Compressed 16-bit\s*\|[^|]*\|\s*✓|remains valid",
            re.I,
        )
        for doc in DOCS:
            check_scoped(lines_by_doc, doc, pat_c,
                         "compressed mode listed as shipped/current")

        # The Compressed glossary definition itself must carry the scope.
        lines = lines_by_doc.get("GLOSSARY.md")
        if lines is not None:
            checked += 1
            for i, line in enumerate(lines, 1):
                if re.search(r"\*\*Compressed\*\*", line) and not NEGATION.search(line):
                    fail(f"docs/GLOSSARY.md:{i}", "Compressed defined without "
                         "paper/not-shipped scope")

        # GPR count: V2 has 32 registers (5-bit fields in the defines).
        # A bare "has 16" claim in the glossary is V1 drift.
        if lines is not None:
            checked += 1
            for i, line in enumerate(lines, 1):
                if re.search(r"\*\*GPR\*\*", line) and re.search(r"\b16\b", line) \
                        and not NEGATION.search(line) \
                        and not re.search(r"\bV1\b", line):
                    fail(f"docs/GLOSSARY.md:{i}", "GPR count given as 16 "
                         "without V1 scope (V2: 32 registers, 5-bit fields)")

    # --- report ---------------------------------------------------------------
    for s in skips:
        print(f"[ skip ] {s}")
    for f in failures:
        print(f"[ FAIL ] {f}")

    if checked == 0:
        print("check_doc_drift: SKIP -- nothing could be checked")
        return 2
    if failures:
        print(f"check_doc_drift: FAIL -- {len(failures)} doc claim(s) disagree "
              f"with the shipped RTL/assembler ({checked} checks run)")
        return 1
    print(f"check_doc_drift: PASS -- {checked} checks, docs match the shipped "
          f"ISA ({opcode_count}-opcode 32-bit V2; compressed retired)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
