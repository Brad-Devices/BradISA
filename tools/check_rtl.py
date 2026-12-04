#!/usr/bin/env python3
"""check_rtl.py -- the BradISA V2 RTL gate.

Three receipts, all mechanical:

  1. The Verilog tree compiles with Icarus under -g2012 -Wall with no warnings.
     A warning is not cosmetic here: the V1 tree carried truncation warnings
     that hid a 6-bit constant in a 4-bit field.
  2. tb_decode_coverage feeds all 64 opcode slots and checks the format, field
     roles, write enable and reserved flag of each one against an independent
     table: 50 assigned, 14 reserved, 0 failures.  A decoder that NOPs every
     slot fails this gate.
  3. tb_brad_core (70 execution checks) and tb_brad_isa (28 checks) pass.

Run directly:

    python3 tools/check_rtl.py

CI runs the same script.  If this fails, the numbers the site quotes about
the decoder and the core are not true and must not ship.
"""
import pathlib
import shutil
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
RTL = ROOT / "rtl" / "verilog"

COMMON = [
    "bradisa_defines.v",
    "brad_alu.v",
    "brad_regfile.v",
    "brad_decode.v",
    "brad_execute.v",
    "brad_core.v",
]

DECODE_TB = ["bradisa_defines.v", "brad_decode.v", "tb_decode_coverage.v"]
CORE_TB = COMMON + ["tb_brad_core.v"]
ISA_TB = COMMON + ["tb_brad_isa.v"]


def compile_and_run(name, sources, tmp, must_contain, wall=True, run_cwd=None):
    out = tmp / f"{name}.vvp"
    flags = ["-g2012", "-Wall"] if wall else ["-g2012"]
    cmd = ["iverilog", *flags, f"-I{RTL}", "-o", str(out), *sources]
    proc = subprocess.run(cmd, cwd=tmp, capture_output=True, text=True)
    if proc.returncode != 0:
        print(f"  {name}: compile FAILED")
        print(proc.stdout)
        print(proc.stderr)
        return False
    # -Wall is only meaningful when the whole compilation unit has a
    # timescale.  The legacy full-ISA tb has none, so it is built without
    # -Wall; the RTL modules are still checked with -Wall above.
    if wall and proc.stderr.strip():
        print(f"  {name}: compile emitted warnings -- treat as failure")
        print(proc.stderr)
        return False

    run = subprocess.run(["vvp", str(out)], cwd=run_cwd or tmp, capture_output=True, text=True)
    if run.returncode != 0:
        print(f"  {name}: simulation exited {run.returncode}")
        print(run.stdout[-2000:])
        return False
    for needle in must_contain:
        if needle not in run.stdout:
            print(f"  {name}: missing expected line: {needle!r}")
            print(run.stdout[-2000:])
            return False
    print(f"  {name}: ok")
    return True


def main():
    if not RTL.is_dir():
        sys.exit(f"check_rtl: no RTL tree at {RTL}")

    # Absolute paths keep the working directory free for the VCD dumps.
    decode_sources = [str(RTL / s) for s in DECODE_TB]
    core_sources = [str(RTL / s) for s in CORE_TB]
    isa_sources = [str(RTL / s) for s in ISA_TB]

    with tempfile.TemporaryDirectory(prefix="brad-rtl-") as td:
        tmp = pathlib.Path(td)
        # The full-ISA tb $readmemh's "../asm/tb_brad_isa_prog.mem" relative
        # to its working directory.  Recreate the rtl/verilog + rtl/asm pair
        # inside the scratch dir so no test artifact lands in the tree.
        isa_cwd = tmp / "verilog"
        isa_cwd.mkdir()
        (tmp / "asm").mkdir()
        image = ROOT / "rtl" / "asm" / "tb_brad_isa_prog.mem"
        if image.is_file():
            shutil.copy(image, tmp / "asm" / image.name)
        ok = compile_and_run(
            "decode-coverage", decode_sources, tmp,
            ["Total slots:    64", "Assigned:       50", "Reserved/undef: 14",
             "Failures:       0",
             "RESULT: PASS -- 50 assigned, 14 reserved, every slot checked"])
        ok = compile_and_run(
            "core-execution", core_sources, tmp,
            ["checks: 70", "errors: 0", "RESULT: PASS"]) and ok
        ok = compile_and_run(
            "full-isa", isa_sources, tmp,
            ["ISA checks run   : 28", "ISA checks failed : 0", "PASS"],
            wall=False, run_cwd=isa_cwd) and ok

    if not ok:
        sys.exit("check_rtl: FAIL")
    print("check_rtl: PASS -- 64/64 slots, 70 execution checks, 28 ISA checks")


if __name__ == "__main__":
    main()
