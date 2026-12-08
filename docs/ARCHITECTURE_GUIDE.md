# BradISA — Architecture Guide

> *The developer-facing guide to programming BradISA V2 (Kinetic). Companion to
> `docs/ARCHITECTURE_REFERENCE_MODEL.md` (the architectural contract) and the
> normative specs.*
> *Audience: OS/kernel engineers, compiler and toolchain teams, firmware, and
> performance engineers writing for BradCore / Atlas Core.*
> **BradVector is a different ISA** — the GPU/accelerator side ([BradVector ISA](https://github.com/Brad-Devices/BradVector),
> microarchitecture). CPU and GPU share SPMP
> memory over the BradFusion Fabric; they never share instructions.

**Claim tags:** **[SPEC]** normative in `spec/bradisa_spec.tex` /
`bradisa_v2_ext.tex` or `docs/BRADISA_V2_ABI.md` · **[DESIGNED]** decided, not
shipped in gates · **[TARGET]** aspiration with no measurement behind it ·
**[Gen2 intent]** planned, not in the shipped core. V2 supersedes V1 *in
full*: every encoding changed, and no V1 binary has ever run on silicon.

---

## 1. The Big Picture

**[SPEC]** Brad is a **one-ISA, big-little ecosystem**: Phoenix (out-of-order)
and Falcon (in-order) execute the same 32-bit BradISA instruction stream, so
one binary can be scheduled across either core. Don't code to a core — code
to the ISA.

**[DESIGNED]** The RTL and board ROM that exist today are **Falcon-class**.
Phoenix is a paper design with a written microarchitecture
(`docs/KINETIC_MICROARCHITECTURE.md` §3), not a shipped core. Absolute IPC and
DMIPS figures in that document are **[TARGET]**, never receipts.

**[SPEC]** The scalar core is an integer/control engine: **no scalar floating
point registers exist**. FP, ML, DSP and media live in the vector file —
**32 × 256-bit** VSET registers, 8 × FP32 lanes. "Reach for `float`" means
"reach for a vector register", and the compiler legaliser makes that obligatory.

**[SPEC]** V2 has 32 GPRs, a 6-bit opcode (64 slots: 50 assigned, 14
explicitly reserved), and seven formats — RRR, RI, SI, BR, IJ, JMP, U — each
exactly 32 bits. There is **no architectural PC register**: control transfers
read or write the link register, and `AUIPC` supplies PC-relative addressing.

---

## 2. Getting Started

### 2.1 The first program that really assembles

```text
# r2 = mem[r1 + 0] + 7; return
LDW   r2, r1, 0
ADDI  r2, r2, 7
RET
```

Every mnemonic above is in the shipped `tools/bradasm/src/bradasm.c` table, which
agrees opcode-for-opcode with `rtl/verilog/bradisa_defines.v` and
`include/brad/bradisa.h` — `python3 tools/check_isa_drift.py` is the gate
that proves it. `RET` is the fixed word `0xB8000000` (opcode `0x2E` in the
six-bit field), **not** the V1 `0xF0000000`.

### 2.2 Floating point is vector work

```text
V.FADD  v1, v2, v3       # v1[i] = v2[i] + v3[i], 0 <= i < 8
V.EXT   r1, v1, ---      # read lane 0 into a scalar GPR
```

**[SPEC]** These mnemonics are defined in `spec/bradisa_v2_ext.tex`
(VSET) with MSR 23 `VSTATUS.VE` gating execution: a vector instruction with
`VE = 0` traps as undefined (cause 1). The OS sets `VE` at context switch.
**[DESIGNED]** The shipped CPU assembler currently has no vector mnemonics —
its table covers the 50 scalar opcodes. The snippet is the architectural
contract, not a claim that `bradasm` assembles it today.

VLEN is fixed at 256 bits on Gen1: 8 × FP32/int32, 4 × FP64/int64,
16 × int16, 32 × int8. Use the active lane count for the element width.

---

## 3. Stack & ABI Rules

**[SPEC]** `docs/BRADISA_V2_ABI.md` is normative; the four-argument, `r8`–`r12`
callee-saved V1 convention is retired.

| Role | Registers |
|---|---|
| Zero | `r0` (writes discarded) |
| Arguments | `r1`–`r8` (`a0`–`a7`); return value in `r1` |
| Caller-saved temporaries | `r9`–`r14` (`t0`–`t5`) |
| Link | `r15` (`lr` / `ra`) |
| Callee-saved | `r16`–`r26` (`s0`–`s10`) — preserve or break callers |
| Stack / global / thread | `r27` (`sp`), `r28` (`gp`), `r29` (`tp`) |
| Reserved | `r30`–`r31` |

- **FP scalars:** pass in lane 0 of an argument vector (`v1`–`v4`); FP return
  is lane 0 of `v1`.
- **Vector ABI:** arguments `v1`–`v4`; caller-saved `v1`–`v7`; callee-saved
  `v8`–`v15`; `v0` is reserved as the Gen2 predication mask.
- **Stack:** grows down, 16-byte aligned on entry; `sp` points to the last
  used slot. There is no red zone and no leaf fast path that omits frame setup.
- **No architectural PC register** — a context save does not carry a PC slot
  in the GPR bank; the resume address lives in the trap frame (`EPC`).

---

## 4. Exceptions & Syscalls

- **[SPEC]** The vectored table occupies fixed words `0x00`–`0x2C`: reset,
  undefined (cause 1), page fault (2), unaligned access (3), privilege
  violation (4), system call (5), timer (6), external IRQ 0–3 (7).
- **[SPEC]** **There is no assigned `ECALL` opcode in V2.** The word at
  `0x14` is the *system-call vector address*, not an opcode — opcode `0x14`
  is `SLLI`. There is no `MRET` either; `RFE` is specified to live in the
  extension escape range `0x3C`–`0x3F` and has no assigned opcode yet.
- **[DESIGNED]** Kernel seed entry is a **software-injected trap** (a `CALL`
  to a fixed entry point) so trap dispatch, cause routing, syscall dispatch
  and context save/restore can be proven before hardware entry exists. See
  the kernel track's coherence ledger (outside this repository), I-09 / D1 and
  `docs/BRADISA_V2_ABI.md` §6. The five-step trap delivery sequence is written
  down there; do not invent a sixth.

---

## 5. Performance Guidance

### 5.1 Phoenix vs Falcon

| | Phoenix | Falcon |
|--|---------|--------|
| Status | **[DESIGNED]** paper core | **[DESIGNED]** the RTL that exists |
| Pipeline | 10 stages, octa-issue, out-of-order, ROB 128 | 5 stages, in-order, single-issue |
| Branch pred | tournament, 12-bit global | static / BTFNT |
| Vector datapath | 256-bit/cycle | 128-bit/cycle on Gen1 |
| Use for | hot loops, interactive | idle, background, NPU-fed |

**[TARGET]** Typical/peak IPC and DMIPS/MHz are written in
`docs/KINETIC_MICROARCHITECTURE.md` §2 as targets. Nothing in this table has been
measured on silicon; do not promote a target into a shipped number.

**[DESIGNED]** The binary must not assume vector width. A reduction laid out
for Phoenix's 8 lanes is a different sequence on Falcon's 4; the compiler
must know its target core.

### 5.2 Vector performance

- **[SPEC]** Match the element width (SEW) to the datapath: 8 × FP32/int32,
  4 × FP64, 16 × int16, 32 × int8.
- **[DESIGNED]** Cross-lane operations are limited on Gen1; Gen2 SVEXT adds
  predication and `v0` becomes the mask.
- **[SPEC]** Reductions land in vector lane 0 — read scalars from there via
  `V.EXT`, not from the GPRs.

### 5.3 Memory

- **[SPEC]** The BradFusion Fabric is the coherence point. Use
  non-temporal / streaming hints for large copies rather than bouncing them
  through the fabric.
- **[SPEC]** SPMP is a **logical unified pool**, not a physical memory: CPU,
  GPU and NPU see one address space. Zero-copy is real. Don't DMA-copy what
  the fabric already coalesces.
- Page-table format, TLB semantics and BRADABI access classes are owned by
  BRADABI (owned by the OS track, outside this repository), not by the ISA. `docs/KINETIC_MICROARCHITECTURE.md`
  §6 states the cache/TLB *sizes*; it does not define their semantics.

---

## 6. GPU (Torox G1) Programming Notes

- **BradVector is a separate ISA**: 32-thread SIMT warps, float-domain data
  path, its own register file. It is not "BradISA on the GPU". The two ISAs
  meet at SPMP memory over the fabric and nowhere else.
- The GPU sees the same SPMP pool CPU code sees; shared memory is not a
  second allocator.
- BA-ISA (BradApex) is a third, datacentre-oriented block+vector ISA — do not
  mix it with Torox G1 shader code.
- For the BradVector software toolchain (`bradc`, BVRT, `braddev`, WASM) see
  `docs/TOOLCHAIN_GUIDE.md` and [BradVector ISA](https://github.com/Brad-Devices/BradVector). Its self-test
  numbers are BradVector receipts, not BradISA ones.

---

## 7. Headroom, not receipts

- **[Gen2 intent]** SVEXT: variable-length vector (128–512-bit),
  vector-length-agnostic code, new `VSTATUS.SVL` / `ID_VECTOR` probing. Keep
  Gen1 vector loops written for the active lane count and they port cleanly.
- **[Gen2 intent]** Predication with `v0` as a mask — reserve `v0` now.
- **[DESIGNED, not shipped]** The V2 extension document describes a 16-bit
  compressed encoding, but the shipped `bradasm` **rejects** `C.*` and
  `.compress` ("compressed mode was retired in BradISA V2") and the core has
  no compressed decode path. Toolchain auto-packing of hot loops is an
  aspiration. Do not design code that depends on 16-bit words.

---

## 8. Tooling & Where Things Live

| Need | Go to |
|------|-------|
| Normative encoding, formats, exceptions | `spec/bradisa_spec.tex` |
| VSET, power MSRs, compressed (spec-level) | `spec/bradisa_v2_ext.tex` |
| Calling convention (normative) | `docs/BRADISA_V2_ABI.md` |
| What the hardware decodes | `rtl/verilog/bradisa_defines.v` |
| What the assembler emits | `include/brad/bradisa.h`, `tools/bradasm/src/bradasm.c` |
| The drift gate over those three | `tools/check_isa_drift.py` |
| Core design, P/E contract | `docs/KINETIC_MICROARCHITECTURE.md` |
| Architectural companion model | `docs/ARCHITECTURE_REFERENCE_MODEL.md` |
| BradVector (GPU) SIMT ISA | [BradVector ISA](https://github.com/Brad-Devices/BradVector) |
| SoC integration | the SoC integration document (Brad Devices internal tree) |
| BradVector toolchain | `docs/TOOLCHAIN_GUIDE.md` |

---

*Keep the honesty guardrails: design for Gen2 intent, ship only what carries a
receipt. `00-index.md` explains why the ISA carries the performance weight.*
