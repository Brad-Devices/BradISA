# BradISA Documentation

The official programmer-visible reference for the Brad Devices instruction-set architecture.

## Repository layout

```
spec/
  bradisa_spec.tex          V2 base ISA (normative; supersedes V1 in full)
  bradisa_v2_ext.tex        V2 extensions — compressed, Kestrel, Falcon-Lite, VSET, power (normative)
rtl/
  verilog/                  Verilog RTL (-g2012)
    bradisa_defines.v       V2 opcode and constant package
    brad_regfile.v          32 × 32-bit register file
    brad_alu.v              ALU (ADD/SUB/MUL/DIV/REM/AND/OR/XOR/shifts)
    brad_core.v             Falcon top level (F → D → WB, combinational EX)
    tb_brad_core.v          execution testbench (70 checks)
    tb_decode_coverage.v    exhaustive 64-slot decode gate
    falcon_lite_core.v      Falcon-Lite (3-stage) compile-only twin
    kestrel_core.v          Kestrel (8-stage) compile-only twin
  vhdl/                     VHDL-2008 RTL (same design)
  fpga/tangnano9k/          Tang Nano 9K board top + boot ROM
docs/
  00-index.md               you are here
  01-quickstart.md          orientation, first program, how to simulate
  02-data-model.md          words, bytes, address space, alignment, endianness
  03-instruction-formats.md V1 encoding families (legacy)
  04-base-isa.md            V1 opcode reference — 16 instructions (legacy; V2 supersedes)
  05-abi.md                 calling convention, register map, stack discipline
  06-exceptions.md          vector table, cause codes, trap flow
  07-msr-reference.md       model-specific registers — V1 and V2
  08-vector.md              VSET extension — full programmer's reference
  09-compressed.md          16-bit compressed instruction encoding
  10-power.md               power management — C-states, DVFS, perf counters
  11-toolchain.md           reference assembler (bradasm) and emulator (brad_core_emu)
  12-fpga.md                Falcon V2 RTL: pipeline, hazard model, synthesis
  13-gen2.md                SVEXT and future extensions
  GLOSSARY.md               every term, one line each
```

## What is BradISA

BradISA is the scalar instruction-set architecture shared by every Brad Devices CPU core: Falcon (efficiency-class), Kestrel (mid-range), Phoenix (performance-class). The applied encoding is **V2**: 32 general-purpose integer registers, a 6-bit opcode with 64 slots (50 assigned, 14 reserved), seven formats plus the SP code, and a flat 32-bit byte-addressable address space.

V2 supersedes V1 in full. V1 binaries are not valid V2 programs; the V1 pages in this tree are retained as history and for the legacy cycle emulator only.

V2 adds four extensions:

| Extension | Summary |
|---|---|
| Compressed | 16-bit encoding described in the V2 extension spec — **not shipped**: `bradasm` rejects `C.*` and the core has no compressed decode path |
| VSET | Fixed 32×256-bit vector / SIMD registers, FP and integer lanes |
| Power management | C-states, DVFS, per-unit clock-gating, PMRs |
| Kestrel + Falcon-Lite | new core models that consume the extensions |

## Authority

The normative specifications are:

- `spec/bradisa_spec.tex` — V2 base ISA (title page: BradISA V2 Specification)
- `spec/bradisa_v2_ext.tex` — V2 extensions (VSET, power; compressed is a paper proposal — see [09-compressed.md](09-compressed.md))

The C header (`include/brad/bradisa.h`), the Verilog package
(`rtl/verilog/bradisa_defines.v`) and the `bradasm` mnemonic table are checked
against one another by `tools/check_isa_drift.py`; a disagreement fails CI.

In case of conflict, the LaTeX source takes precedence over these markdown documents. Where the markdown diverges, the spec is the truth.

## Reading order

New to BradISA? Start here:

1. [Quick-start](01-quickstart.md) — orientation and a first program
2. [Data model](02-data-model.md) — how memory and data are organised
3. [V2 base ISA](../../spec/bradisa_spec.tex) — the applied encoding (normative)
4. [ABI](BRADISA_V2_ABI.md) — the applied 32-register V2 calling convention

`04-base-isa.md` is the V1 historical reference, not the applied opcode set.

Already familiar? Jump to the reference:

- [Instruction formats](03-instruction-formats.md) — encoding bit-layouts
- [Exceptions](06-exceptions.md) — trap table and cause codes
- [MSR reference](07-msr-reference.md) — every model-specific register
- [VSET](08-vector.md) — vector / SIMD extension
- [Compressed](09-compressed.md) — 16-bit instructions
- [Power](10-power.md) — C-states, DVFS, performance counters
- [Toolchain](11-toolchain.md) — every developer-facing tool
- [FPGA](12-fpga.md) — synthesising the Falcon RTL core

## Cross-reference to existing docs

The following long-form documents in `docs/` are also part of this release and complement the numbered guides above:

- [`ARCHITECTURE_GUIDE.md`](ARCHITECTURE_GUIDE.md) — V2 programmer's guide: ABI, exceptions, P/E contract, two-ISA boundary
- [`ARCHITECTURE_REFERENCE_MODEL.md`](ARCHITECTURE_REFERENCE_MODEL.md) — V2 architectural contract: state, privilege, encoding authority
- [`ISA_QUICK_REFERENCE.md`](ISA_QUICK_REFERENCE.md) — one-page V2 card: 50 opcodes, seven 32-bit formats, ABI, MSRs, VSET
- [`TOOLCHAIN_GUIDE.md`](TOOLCHAIN_GUIDE.md) — BradVector toolchain pointer; the CPU assembler is `bradasm` in `tools/bradasm/`

## Targets

| Core | Pipeline | Issue | IPC | DMIPS/MHz | Extensions | Target |
|---|---|---|---|---|---|---|
| Falcon-Lite | 3-stage | 1 | 0.55/0.70 | ~1.8 | — | ultra-efficient MCU |
| Falcon | 5-stage | 1 | 0.9/1.0 | 2.2 | VSET | efficiency-class |
| Kestrel | 8-stage | 2 | 1.2/1.8 | 3.0 | VSET, power | mid-range |
| Phoenix-C | 10-stage | 8 | 2.2/5.0 | 5.5 | all | compact performance |
| Phoenix-W | 10-stage | 8 | 2.2/5.0 | 5.5 | all | workstation-class |

All cores share the same ISA. Binary compatibility is absolute.

Compressed 16-bit mode ([09-compressed.md](09-compressed.md)) is a paper
proposal and is implemented in none of these cores — the shipped V2 core
has no compressed decode path and the assembler rejects `C.*` forms.

## Normative references

- `bradisa_spec.tex` — V2 base ISA
- `bradisa_v2_ext.tex` — V2 extensions
- `rtl/verilog/brad_core.v` — Falcon V2 Verilog (golden reference for structural tests)

## Licence

ISA documentation and RTL are released under the [MIT licence](../LICENSE).
