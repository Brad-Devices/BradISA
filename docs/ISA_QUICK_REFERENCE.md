# BradISA V2 — Quick Reference Card

> **This is the V2 encoding.** The old V1 card in this file is retired: 16
> GPRs, 4-bit opcode, 16 instructions and no way to build a 32-bit address.
> V2 supersedes it completely — **6-bit opcode, 32 GPRs, 50 assigned
> instructions, seven 32-bit formats, 14 explicitly reserved slots.**
>
> **Three descriptions of one ISA:** `spec/bradisa_spec.tex` (normative
> contract), `rtl/verilog/bradisa_defines.v` (what the RTL decodes) and
> `include/brad/bradisa.h` + `tools/bradasm/src/bradasm.c` (what the assembler
> emits). `python3 tools/check_isa_drift.py` refuses to let them disagree.
> This card is a convenience; the spec wins.

---

## Data Model

| Parameter | Value |
|---|---|
| Word size | 32 bits (4 bytes) |
| Address space | 32-bit byte-addressed, little-endian |
| Page size | 4 KiB |
| Instruction length | 32 bits, fixed |
| Compressed 16-bit encoding | **not shipped** — see "Compressed" below |
| Float | no scalar FP registers; FP lives in the vector file |

---

## Registers

### Scalar GPRs (32 × 32-bit)

| Reg | ABI | Purpose |
|---|---|---|
| r0 | zero | Hardwired zero — writes discarded |
| r1–r8 | a0–a7 | Arguments 0–7; `r1` also returns |
| r9–r14 | t0–t5 | Caller-saved temporaries |
| r15 | lr / ra | Link register; return address on `CALL` |
| r16–r26 | s0–s10 | Callee-saved (11 registers) |
| r27 | sp | Stack pointer (16-byte aligned) |
| r28 | gp | Global pointer |
| r29 | tp | Thread pointer |
| r30–r31 | — | Reserved |

**There is no architectural PC register.** The PC is internal state,
4-byte aligned; control transfer goes through `lr` (`CALL`/`RET`) or
`JALR`, and PC-relative addressing is `AUIPC`. A saved context carries the
resume address in `EPC`, not in a GPR slot.

### Vector Registers (32 × 256-bit, VSET)

| Reg | ABI | Purpose |
|---|---|---|
| v0 | vm | Mask / zero-vector; reserved for Gen2 predication |
| v1–v4 | va0–va3 | Arguments; FP scalars in lane 0; `v1` lane 0 returns FP |
| v5–v7 | vt0–vt2 | Caller-saved temporaries |
| v8–v15 | vs0–vs7 | Callee-saved |
| v16–v31 | vt3–vt18 | Caller-saved temporaries |

SEW selects the active row: 32 × int8 / 16 × int16 / 8 × int32 or FP32 /
4 × int64 or FP64. `VSTATUS.VE` (MSR 23, bit 0) gates execution.

---

## Instruction Formats — all exactly 32 bits

| Format | [31:26] | [25:21] | [20:16] | [15:11] | [10:6] | [5:0] |
|---|---|---|---|---|---|---|
| RRR | op | rd | rs1 | rs2 | — (zero) | — |
| RI | op | rd | rs1 | imm[15:0] | | |
| SI | op | rs2 | rs1 | imm[15:0] | | |
| BR | op | rs1 | rs2 | offset[15:0] | | |
| IJ | op | rd | rs1 | imm[15:0] | | |
| JMP | op | rd | offset[20:0] | | | |
| U | op | rd | imm[20:0] | | | |

- **RRR:** bits [10:0] must be zero; non-zero is an illegal instruction.
- **RI:** `imm[15:0]` sign-extends to 32 bits, **except** `ANDI`/`ORI`/`XORI`,
  which zero-extend (bitwise ops).
- **SI:** the [25:21] field is the **store data source**, not a destination.
- **BR:** `PC = insn_pc + 4 + sext(offset) × 4` → ±128 KiB.
  `BZ`/`BNZ` encode `rs2 = 0`.
- **JMP:** `PC = insn_pc + 4 + sext(offset) × 4` → ±4 MiB.
- **IJ:** `JALR` computes the target before writing `rd`, so
  `JALR lr, lr, 0` is a correct tail call.
- **U:** `LUI: rd = sext(imm) << 11`; `AUIPC: rd = PC + (sext(imm) << 11)`.
  `LUI` + `ADDI` builds any 32-bit constant — the instruction V1 lacked.
- **RET:** fixed word `0xB8000000` (opcode `0x2E`, every other bit zero);
  jumps to `lr` and does not modify it. `0xF0000000` is a V1 word.

---

## Instruction Set — 50 assigned opcodes

| Op | Mnemonic | Fmt | Operation |
|---|---|---|---|
| 0x00 | NOP | — | no operation |
| 0x01 | ADD | RRR | rs1 + rs2 |
| 0x02 | SUB | RRR | rs1 − rs2 |
| 0x03 | MUL | RRR | low 32 bits |
| 0x04 | MULHU | RRR | high 32 bits, unsigned |
| 0x05 | DIV | RRR | signed; zero divisor raises |
| 0x06 | DIVU | RRR | unsigned |
| 0x07 | REM | RRR | signed remainder |
| 0x08 | REMU | RRR | unsigned remainder |
| 0x09 | AND | RRR | bitwise and |
| 0x0A | OR | RRR | bitwise or |
| 0x0B | XOR | RRR | bitwise xor |
| 0x0C | SHL | RRR | `rs1 << rs2[4:0]` |
| 0x0D | SHR | RRR | logical `>>` |
| 0x0E | SAR | RRR | arithmetic `>>` |
| 0x0F | — | — | **reserved** |
| 0x10 | ADDI | RI | `rs1 + sext(imm)` |
| 0x11 | ANDI | RI | `rs1 & zext(imm)` |
| 0x12 | ORI | RI | `rs1 \| zext(imm)` |
| 0x13 | XORI | RI | `rs1 ^ zext(imm)` |
| 0x14 | SLLI | RI | `rs1 << imm[4:0]` — **also the syscall *vector address*** |
| 0x15 | SRLI | RI | logical immediate shift |
| 0x16 | SRAI | RI | arithmetic immediate shift |
| 0x17 | SLTI | RI | `rs1 < sext(imm) ? 1 : 0` |
| 0x18 | SLTIU | RI | `rs1 < zext(imm) ? 1 : 0` |
| 0x19–0x1F | — | — | **reserved (7 slots)** |
| 0x20 | LDW | RI | `rd = mem[rs1 + sext(imm)]` |
| 0x21 | LHU | RI | zero-extended halfword load |
| 0x22 | LHBU | RI | zero-extended byte load |
| 0x23 | STW | SI | store low 32 bits of rs2 |
| 0x24 | SH | SI | store low 16 bits |
| 0x25 | SB | SI | store low 8 bits |
| 0x26–0x27 | — | — | **reserved (2 slots)** |
| 0x28 | LUI | U | `sext(imm) << 11` |
| 0x29 | AUIPC | U | `PC + (sext(imm) << 11)` |
| 0x2A | JMP | JMP | unconditional |
| 0x2B | JAL | JMP | `rd = pc + 4`; jump |
| 0x2C | CALL | JMP | `lr = pc + 4`; jump |
| 0x2D | JALR | IJ | indirect call / function pointer |
| 0x2E | RET | — | `PC = lr` |
| 0x2F | FENCE | — | ordering barrier |
| 0x30 | BEQ | BR | `rs1 == rs2` |
| 0x31 | BNE | BR | `rs1 != rs2` |
| 0x32 | BLT | BR | signed `<` |
| 0x33 | BGE | BR | signed `>=` |
| 0x34 | BLTU | BR | unsigned `<` |
| 0x35 | BGEU | BR | unsigned `>=` |
| 0x36 | BZ | BR | `rs1 == 0` (`rs2 = 0`) |
| 0x37 | BNZ | BR | `rs1 != 0` (`rs2 = 0`) |
| 0x38 | LR.W | — | load-reserved word |
| 0x39 | SC.W | — | store-conditional word |
| 0x3A | AMOSWAP.W | — | atomic swap |
| 0x3B | AMOADD.W | — | atomic add |
| 0x3C–0x3F | — | — | **reserved, extension escape (4 slots)** |

Word accesses must be 4-byte aligned and halfword accesses 2-byte aligned;
misalignment raises an exception. 50 assigned + 14 reserved = 64 slots.

---

## Calling Convention

| Rule | Detail |
|---|---|
| Scalar args | `r1`–`r8` (a0–a7); return in `r1`; spill right-to-left |
| Caller-saved | `r9`–`r14`, `r1`–`r8` |
| Callee-saved | `r16`–`r26` |
| Link / stack | `r15` = `lr`; `r27` = `sp` |
| Vector args | `v1`–`v4`; FP scalars in lane 0 |
| Vector callee-saved | `v8`–`v15`; `v0` reserved for Gen2 mask |
| Stack | grows down, 16-byte aligned on entry; no red zone |
| PC | not a register; resume address in `EPC` |

`docs/BRADISA_V2_ABI.md` is normative. The old four-argument, `r8`–`r12`
callee-saved, architectural-PC convention is V1 and retired.

---

## Exceptions — fixed vector table

| Vector | Exception | Cause |
|---|---|---|
| 0x00 | Reset / cold boot | — |
| 0x04 | Undefined instruction | 1 |
| 0x08 | Page fault | 2 |
| 0x0C | Unaligned access | 3 |
| 0x10 | Privilege violation | 4 |
| 0x14 | System call | 5 |
| 0x18 | Timer interrupt | 6 |
| 0x20–0x2C | External IRQ 0–3 | 7 |

**No `ECALL`, `RFE` or `MRET` opcode is assigned in V2.** `0x14` is a vector
*address*; opcode `0x14` is `SLLI`. `RFE` belongs in the `0x3C`–`0x3F`
extension escape. Until then, trap entry is software-injected
(`docs/BRADISA_V2_ABI.md` §6).

---

## MSR Map

### Base MSRs

| Idx | Name | Description |
|---|---|---|
| 0 | STATUS | Flags: IE(0), SVC(1), HALTED(2), WFE(3), EXC_PEND(8) |
| 1 | CAUSE | Cause of last exception |
| 2 | EPC | Exception program counter |
| 3 | EAR | Exception address |
| 4 | PAGE_BASE | Page table base |
| 5 | TICK | Cycle counter |
| 6 | CORE_ID | Core identifier |
| 7 | CLUSTER_ID | Cluster identifier |

### V2 additions (spec-level, `bradisa_v2_ext.tex`)

| Idx | Name | Idx | Name |
|---|---|---|---|
| 8 | PM_CTRL | 16 | PERF_CNT0 |
| 9 | PSTATE | 17 | PERF_CNT1 |
| 10 | PSTATES | 18 | PERF_CNT_CTRL |
| 11 | VOLTAGE | 19 | L2_PART |
| 12 | FREQ | 20 | L3_PART |
| 13 | ENERGY | 21 | CG_MASK |
| 14 | PWR_CAP | 22 | DBG_CTRL |
| 15 | TEMP | 23 | VSTATUS |

**VSTATUS (23):** bit 0 `VE` (0 → any vector instruction traps as undefined,
cause 1), bits 5 `VILL` (sticky illegal vector encoding), 6 `VFP` (sticky FP
exception).

---

## Vector Extension (VSET) — summary

The full class/funct tables are in `spec/bradisa_v2_ext.tex`; the shipped
`bradasm` table covers the 50 scalar opcodes only.

| Class | Format | Operations |
|---|---|---|
| 000 | VV | V.ADD SUB MUL AND OR XOR SHL SHR MIN MAX CMPEQ CMPLT ABS MOV |
| 001 | VV | V.FADD FSUB FMUL FMADD FMIN FMAX FCMPEQ FCMPLT FABS FNEG FSQRT |
| 010 | VM | V.LW V.SW (gather/scatter reserved for Gen2) |
| 011 | VV | V.SUM FSUM MAX MIN FMAX FMIN DOT FDOT — result in lane 0 |
| 100 | VV | V.CVT.SF / .FS / .UF / .FU, V.WIDEN, V.NARROW |
| 101 | VX | V.BCAST ADDX SUBX MULX FADDX FMULX INS |
| 110 | VSC | V.EXT (read lane 0 into a scalar GPR) |

**Encoding caveat, stated plainly:** the base spec §4 reserves `0x3C`–`0x3F`
as the vector extension escape, while `bradisa_v2_ext.tex` currently gives
VSET primary opcode `0xF` (with `0xF0000000` pinned to V1 `RET`). The two
normative documents disagree; this card records both and does not settle the
choice. Do not hand-encode a VSET word — use the spec and the toolchain gate.

---

## Compressed 16-bit encoding (V2 spec — not shipped)

`bradisa_v2_ext.tex` describes a 16-bit compressed mode enabled by `STATUS.C`
(bit 4), with `C.*` mnemonics and two words packed per 32-bit word. The
shipped assembler **rejects** `C.*` and `.compress` ("compressed mode was
retired in BradISA V2"), and the core has no compressed decode path. Treat it
as paper, not as a target.

---

## Example — a scalar loop that assembles today

```asm
# r1 = accumulator, r2 = countdown
loop:
    ADD   r1, r1, r2
    ADDI  r2, r2, -1
    BNZ   r2, loop
    RET
```

---

*Normative sources: `spec/bradisa_spec.tex` (V2 base),
`spec/bradisa_v2_ext.tex` (VSET, MSRs), `docs/BRADISA_V2_ABI.md` (ABI).
Machine-checkable sources: `bradisa_defines.v`, `bradisa.h`, `bradasm.c`,
`tools/check_isa_drift.py`.*
