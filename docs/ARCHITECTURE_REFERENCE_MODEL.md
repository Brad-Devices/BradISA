# BradISA — Architecture Reference Model (ARM)

> *The authoritative architectural model for the Brad ISA family.*
> *Scope: BradISA V1 (Kinetic Gen1), V2 (extensions), and the intent for
> Gen2 (SVEXT). Defines what the architecture IS — the functional contract
> software is compiled against — independent of any one core implementation.*

---

## 1. Principles

1. **RISC-like fixed-width base**: 32-bit instructions, fixed register file,
   load/store memory model. Predictable decode, dense enough for a
   low-cost vertical stack.
2. **Asymmetric P/E cores, one ISA**: Phoenix (OoO) and Falcon (in-order)
   execute the *same* ISA; only performance and power differ. Software is
   not core-model-specific.
3. **Vector is first-class**: floating point lives in the vector register
   file (VSET), not scalar FP registers. The scalar core is an integer +,
   control machine; all FP/ML/DSP is vector work.
4. **Explicit privilege**: V2 defines three modes — User, Supervisor and
   Machine (`STATUS.M`, bit 7, the secure monitor). V1 defined User and
   Supervisor only; the vectored exception model and MSR-based control are
   unchanged. `docs/BRADISA_V2_ABI.md` §7 is the authority on the mode count.
5. **One fabric**: the BradFusion Fabric is the architectural interconnect —
   cores, NPU, memory controller, and GPU engines all hang off it. ISA-visible
   ordering and memory semantics are defined against the fabric.
6. **Honesty**: each capability is tagged [Gen1 (ships)] / [Gen2 (planned)] /
   [Vision (speculative)]. Nothing is claimed as real before it is.

---

## 2. Architectural State (Unprivileged)

> **Revised to BradISA V2.** The Gen 1 state was 16 GPRs with r1–r4 as arguments
> and r13/r14/r15 as sp/lr/pc. V2 widened the register file to 32 and moved the
> ABI, per `spec/bradisa_spec.tex` §2. The privilege levels and the
> exception table are unchanged.

| State | Count/Width | Notes |
|-------|-------------|-------|
| **GPRs r0–r31** | 32 × 32-bit (V2) | r0 hardwired zero; r1–r8 args (r1 = return); r9–r14 temporaries; r15 link; r16–r26 callee-saved; r27 sp, r28 gp, r29 tp; r30–r31 reserved; ABI table in the ARM appx. |
| **PC** | 32-bit | Internal state, 4-byte aligned — **not a GPR in V2** (there is no PC slot in the register file). BR ±128 KiB (16-bit word offset ×4); JMP/CALL ±4 MiB (21-bit word offset ×4); RET through lr; resume address in `EPC` |
| **Vector regs v0–v31** | 32 × 256-bit (VSET) | v0 = mask (Gen2 predication); ABI v1–v4 args, v8–v15 callee-saved |
| **Status MSRs** | VSTATUS.VE, POWER, etc. | Vector-enable, power/thermal |
| **Float** | none (scalar) | All FP in vector regs, lane 0 |

## 3. Privilege & Exceptions

| Level | Purpose | Entry |
|-------|---------|-------|
| **User (U)** | unprivileged applications | — (V2 only; V1 had U/S) |
| **Machine (M)** | reset, SBI/firmware, secure monitoring (BradSec) | vector table @ fixed addresses |
| **Supervisor (S)** | BradOS kernel | MTVEC-style vectored table |

Machine mode and User mode are both stated in `docs/BRADISA_V2_ABI.md` §7; the
table above is the companion view, not a second authority.

Vectored exception table (matching `bradisa_spec.tex`):

| Vector | Exception | Cause |
|--------|-----------|-------|
| 0x00 | reset / cold boot | — |
| 0x04 | undefined instruction | 1 |
| 0x08 | page fault | 2 |
| 0x0C | unaligned access | 3 |
| 0x10 | privilege violation | 4 |
| 0x14 | system call (software trap) | 5 |
| 0x18 | timer interrupt | 6 |
| 0x20–0x2C | external IRQ 0–3 | 7 |

## 4. ISA Extensions

| Extension | Status | Defines |
|-----------|--------|---------|
| **Base V2** | [SPEC; RTL + gates] | P/E-core scalar, control, load/store, 50 opcodes; no ECALL/MRET/RFE opcode assigned, so the trap vector is software-driven |
| **Compressed (16-bit)** | [V2 spec only — not shipped] | Dense encoding, mixed 16/32-bit words (`STATUS.C`) is described in `bradisa_v2_ext.tex`, but `bradasm` rejects `C.*`/`.compress` and the core has no compressed decode path. Do not compile for it. |
| **VSET (Vector)** | [Gen1] | 256-bit fixed-length SIMD; all FP lives here |
| **SVEXT (Scaleable Vector)** | [Gen2, intent] | SVE-style variable-length (128–512-bit), VL-agnostic code |
| **BradVector GPU ISA** | [Gen1] | SIMT warp ISA for Torox G1 GPU engines (separate but fabric-coherent) |
| **BA-ISA** | [Gen1] | BradApex block+vector accelerator ISA |

## 5. ABI & Calling Convention (Summary)

**Revised to the V2 ABI** (`docs/BRADISA_V2_ABI.md` is normative; the Gen 1
convention — four arguments, r8–r12 callee-saved, an architectural PC — is
retired). The V1 convention survives only in the legacy block of
`include/brad/bradisa.h` and in git history; no live guide teaches it.

- Scalar: 8 arguments in r1–r8 (a0–a7); r9–r14 caller-saved temporaries;
  r15 link (ra); **r16–r26 callee-saved** (11); r27 sp, r28 gp, r29 tp;
  r30–r31 reserved. Return value in r1; overflow on the stack.
- Vector: arguments in v1–v4; **v8–v15 callee-saved**; v1–v7 caller-saved.
  FP scalars ride in lane 0 of the arg/return vectors (v1 lane 0 for FP
  return).
- **No architectural PC register.** V2 removed it — control transfers read
  the link register (RET) or write it (JAL/CALL/JALR); software cannot read
  or write PC directly.
- The vector register file is saved/restored by the kernel on context switch
  (VSTATUS.VE gates execution so the unit can be left quiescent).

## 6. Relationship to Other Specs

| Doc | Role |
|-----|------|
| `spec/bradisa_spec.tex` | Base ISA **V2** normative spec (encoding, exceptions, pipeline models) |
| `spec/bradisa_v2_ext.tex` | V2 extensions: compressed (paper), Kestrel, VSET, power, branch predictor |
| `docs/BRADISA_V2_ABI.md` | Normative V2 ABI — the authority behind §5 |
| `rtl/verilog/bradisa_defines.v` | What the RTL actually decodes |
| `include/brad/bradisa.h`, `tools/bradasm/src/bradasm.c` | What the assembler actually emits |
| `tools/check_isa_drift.py` | Refuses disagreement between the last two and the spec |
| `GPU/GPU_ISA.md` | **BradVector** (Torox G1) SIMT ISA — a different ISA |
| `Compute/BRADAPEX_ACCELERATOR_SPEC.md` | BA-ISA |
| `docs/ARCHITECTURE_GUIDE.md` | Developer-oriented guide |
| the SoC integration document (Brad Devices internal tree) | SoC integration (cores + NPU + memory controller) |

---

*Normative sources: `spec/bradisa_spec.tex`, `spec/bradisa_v2_ext.tex`. This ARM is a companion model, not a replacement spec.*