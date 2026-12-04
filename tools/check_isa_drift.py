#!/usr/bin/env python3
"""check_isa_drift.py -- one ISA, three artefacts, no silent disagreement.

BradISA V2 is described in three places:

  * rtl/verilog/bradisa_defines.v   -- what the hardware decodes
  * include/brad/bradisa.h           -- what the C assembler emits
  * tools/bradasm/src/bradasm.c      -- the mnemonic table the assembler uses

A value can be right in two of them and wrong in the third.  The RTL and the
assembler are what actually run, and a disagreement between them is not a
documentation bug: it is a program that assembles and then executes as a
different instruction.

This gate parses all three, compares the opcode map, register map, field
shifts and fixed RET encoding, and asserts the mnemonic table covers every
assigned opcode exactly once.  It also refuses stale reserved ranges from the
original eight-bit encoding proposal: six opcode bits end at 0x3F, so a
"0x50-0x5F reserved" comment is a lie that will eventually become a hole.

Run directly:

    python3 tools/check_isa_drift.py
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
VERILOG = ROOT / "rtl" / "verilog" / "bradisa_defines.v"
HEADER = ROOT / "include" / "brad" / "bradisa.h"
ASM = ROOT / "tools" / "bradasm" / "src" / "bradasm.c"


def fail(msg: str) -> None:
    print(f"  FAIL  {msg}")
    raise SystemExit("check_isa_drift: FAIL")


def read(path: pathlib.Path) -> str:
    if not path.is_file():
        fail(f"missing {path.relative_to(ROOT)}")
    return path.read_text(encoding="utf-8")


def verilog_opcodes(text: str) -> dict[str, int]:
    return {m.group(1): int(m.group(2), 16)
            for m in re.finditer(r"localparam\s+BRAD_OP_(\w+)\s*=\s*6'h([0-9A-Fa-f]+)\s*;", text)}


def c_opcodes(text: str) -> dict[str, int]:
    return {m.group(1): int(m.group(2), 16)
            for m in re.finditer(r"BRAD_V2_OP_(\w+)\s*=\s*0x([0-9A-Fa-f]+)", text)}


def verilog_registers(text: str) -> dict[str, int]:
    return {m.group(1): int(m.group(2))
            for m in re.finditer(r"localparam\s+BRAD_(\w+)\s*=\s*5'd(\d+)\s*;", text)}


def c_registers(text: str) -> dict[str, int]:
    # Longest alternatives first so S10 is not read as S1 followed by 0.
    pattern = r"#define\s+BRAD_V2_(R0|S10|S[0-9]|A[0-7]|T[0-5]|LR|RA|SP|GP|TP)\s+(\d+)\b"
    return {m.group(1): int(m.group(2)) for m in re.finditer(pattern, text)}


def compare(name: str, verilog: dict[str, int], c: dict[str, int]) -> None:
    missing = sorted(set(verilog) - set(c))
    extra = sorted(set(c) - set(verilog))
    if missing:
        fail(f"{name}: in the RTL but not the C header: {', '.join(missing)}")
    if extra:
        fail(f"{name}: in the C header but not the RTL: {', '.join(extra)}")
    for key in sorted(verilog):
        if verilog[key] != c[key]:
            fail(f"{name} {key}: RTL says {verilog[key]:#x}, header says {c[key]:#x}")


def check_field_shifts(verilog: str, header: str) -> None:
    for suffix, want in (("OPCODE_SHIFT", 26), ("RD_SHIFT", 21),
                         ("RS1_SHIFT", 16), ("RS2_SHIFT", 11)):
        m = re.search(rf"localparam\s+BRAD_{suffix}\s*=\s*(\d+)\s*;", verilog)
        if not m:
            fail(f"RTL does not define BRAD_{suffix}")
        if int(m.group(1)) != want:
            fail(f"BRAD_{suffix}: RTL says {m.group(1)}, V2 format says {want}")

        m = re.search(rf"#define\s+BRAD_V2_{suffix}\s+(\d+)\b", header)
        if not m:
            fail(f"C header does not define BRAD_V2_{suffix}")
        if int(m.group(1)) != want:
            fail(f"BRAD_V2_{suffix}: header says {m.group(1)}, V2 format says {want}")


def check_ret_encoding(verilog: str, header: str, opcodes: dict[str, int]) -> None:
    want = (opcodes["RET"] << 26) & 0xFFFFFFFF

    m = re.search(r"localparam\s+BRAD_RET_ENCODING\s*=\s*32'h([0-9A-Fa-f]+)\s*;", verilog)
    if not m:
        fail("RTL does not define BRAD_RET_ENCODING")
    got = int(m.group(1), 16)
    if got != want:
        fail(f"BRAD_RET_ENCODING: RTL says {got:#010x}, opcode 0x{opcodes['RET']:02X} << 26 is {want:#010x}")

    m = re.search(r"#define\s+BRAD_V2_RET_ENCODING\s+(0x[0-9A-Fa-f]+)u?", header)
    if not m:
        fail("C header does not define BRAD_V2_RET_ENCODING")
    got = int(m.group(1), 16)
    if got != want:
        fail(f"BRAD_V2_RET_ENCODING: header says {got:#010x}, want {want:#010x}")


def check_assembler_table(asm: str, opcodes: dict[str, int]) -> None:
    rows = re.findall(r'\{\s*"([^"]+)"\s*,\s*BRAD_V2_OP_(\w+)\s*,', asm)
    if not rows:
        fail("assembler mnemonic table not found in tools/bradasm/src/bradasm.c")

    names = [name for name, _ in rows]
    ops = [op for _, op in rows]

    if len(set(names)) != len(names):
        dupes = sorted({n for n in names if names.count(n) > 1})
        fail(f"duplicate mnemonic in assembler table: {', '.join(dupes)}")
    if len(set(ops)) != len(ops):
        dupes = sorted({o for o in ops if ops.count(o) > 1})
        fail(f"opcode assigned to more than one mnemonic: {', '.join(dupes)}")

    missing = sorted(set(opcodes) - set(ops))
    extra = sorted(set(ops) - set(opcodes))
    if missing:
        fail(f"assembler table does not cover: {', '.join(missing)}")
    if extra:
        fail(f"assembler table names non-existent opcodes: {', '.join(extra)}")


def check_no_stale_reserved_ranges(verilog: str, header: str) -> None:
    # Six opcode bits encode 0x00-0x3F only.  The 8-bit proposal's 0x50/0x60
    # ranges are not reserved -- they are unencodable, and leaving them in the
    # canonical package invites someone to "fix" the decoder with dead slots.
    for text, where in ((verilog, "bradisa_defines.v"), (header, "bradisa.h")):
        for m in re.finditer(r"0x(4[0-9A-Fa-f]|5[0-9A-Fa-f]|6[0-3])\b[^\n]*reserved", text):
            fail(f"{where}: reserved slot {m.group(0)!r} is outside the 6-bit opcode space")


def main() -> None:
    verilog = read(VERILOG)
    header = read(HEADER)
    asm = read(ASM)

    v_ops = verilog_opcodes(verilog)
    c_ops = c_opcodes(header)
    compare("opcode", v_ops, c_ops)

    if len(v_ops) != 50:
        fail(f"expected 50 assigned opcodes, found {len(v_ops)}")
    if any(op > 0x3F for op in v_ops.values()):
        fail("an assigned opcode is outside the 6-bit field")

    v_regs = verilog_registers(verilog)
    c_regs = c_registers(header)
    compare("register", v_regs, c_regs)

    check_field_shifts(verilog, header)
    check_ret_encoding(verilog, header, v_ops)
    check_assembler_table(asm, v_ops)
    check_no_stale_reserved_ranges(verilog, header)

    print(f"check_isa_drift: PASS -- {len(v_ops)} opcodes, {len(v_regs)} register names, "
          f"field shifts, RET encoding, assembler table complete")


if __name__ == "__main__":
    main()
