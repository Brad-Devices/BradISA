// SPDX-License-Identifier: MIT
// BradISA V2 -- Decode Stage
// Decodes 6-bit opcodes into seven formats plus the SP code (NOP/RET/FENCE),
// reads the 32-register file.  All 64 slots are covered by the exhaustive
// table below: 50 assigned, 14 reserved (undef insn).
//
// Two conventions the execute stage relies on:
//   * Branch and jump offsets arrive here as a word offset and are shifted
//     left by two, so dec_imm is already a byte displacement.
//   * LUI/AUIPC leaves the 21-bit immediate unshifted; execute applies the
//     << 11.  Every other immediate is sign-extended to 32 bits.

`include "bradisa_defines.v"

module brad_decode (
    input  wire         clk,
    input  wire         rst_n,
    // From fetch
    input  wire         fetch_valid,
    input  wire [31:0]  fetch_pc,
    input  wire [31:0]  fetch_insn,
    // Pipeline control
    input  wire         stall,
    input  wire         flush,
    // Register file read ports
    output wire [4:0]   rf_raddr1,
    input  wire [31:0]  rf_rdata1,
    output wire [4:0]   rf_raddr2,
    input  wire [31:0]  rf_rdata2,
    // Output to execute stage
    output reg          dec_valid,
    output reg  [5:0]   dec_opcode,
    output reg  [4:0]   dec_rd,
    output reg  [4:0]   dec_rs1,
    output reg  [4:0]   dec_rs2,
    output reg  [31:0]  dec_rs1_val,
    output reg  [31:0]  dec_rs2_val,
    output reg  [31:0]  dec_pc,
    output reg  [31:0]  dec_imm,
    output reg          dec_reg_we,
    output reg          dec_undef,      // 1 = reserved/unknown opcode
    output reg  [2:0]   dec_fmt         // see BRAD_FMT_* in bradisa_defines.v
);

    // ─── Raw fields ────────────────────────────────────────────
    // The bit position of "rs1" and "rs2" moves with the format, so these
    // names describe the fixed slices, not the roles.  The per-format block
    // below assigns the roles.
    wire [5:0]  opcode = fetch_insn[31:26];
    wire [4:0]  f_rd   = fetch_insn[25:21];   // RRR/RI/IJ/U rd, SI/BR rs1
    wire [4:0]  f_rs1  = fetch_insn[20:16];   // RRR/RI/IJ rs1, SI/BR rs2
    wire [4:0]  f_rs2  = fetch_insn[15:11];   // RRR rs2
    wire [15:0] imm16  = fetch_insn[15:0];    // RI/SI/BR/IJ immediate
    wire [20:0] imm21  = fetch_insn[20:0];    // JMP/U immediate

    // ─── One exhaustive slot table ────────────────────────────
    // Range comparisons can leave holes: change one bound and a slot quietly
    // falls through to SP and executes as a NOP.  Every one of the 64 six-bit
    // slots is therefore listed exactly once below.  Bit 3 is "reserved";
    // bits [2:0] are the format code.  tb_decode_coverage checks this table
    // against an independently written expectation, so a hole cannot pass.
    localparam [3:0] SLOT_RRR = {1'b0, BRAD_FMT_RRR};
    localparam [3:0] SLOT_RI  = {1'b0, BRAD_FMT_RI};
    localparam [3:0] SLOT_SI  = {1'b0, BRAD_FMT_SI};
    localparam [3:0] SLOT_BR  = {1'b0, BRAD_FMT_BR};
    localparam [3:0] SLOT_IJ  = {1'b0, BRAD_FMT_IJ};
    localparam [3:0] SLOT_JMP = {1'b0, BRAD_FMT_JMP};
    localparam [3:0] SLOT_U   = {1'b0, BRAD_FMT_U};
    localparam [3:0] SLOT_SP  = {1'b0, BRAD_FMT_SP};
    localparam [3:0] SLOT_RES = {1'b1, BRAD_FMT_SP};

    function [3:0] slot_info(input [5:0] op);
        case (op)
            // 0x00-0x0E: ALU register-register (NOP included; rd forced to 0).
            6'h00, 6'h01, 6'h02, 6'h03, 6'h04, 6'h05, 6'h06, 6'h07,
            6'h08, 6'h09, 6'h0A, 6'h0B, 6'h0C, 6'h0D, 6'h0E: slot_info = SLOT_RRR;
            6'h0F: slot_info = SLOT_RES;
            // 0x10-0x18: ALU immediate; 0x20-0x22: loads (RI field shape).
            6'h10, 6'h11, 6'h12, 6'h13, 6'h14, 6'h15, 6'h16, 6'h17,
            6'h18, 6'h20, 6'h21, 6'h22: slot_info = SLOT_RI;
            6'h19, 6'h1A, 6'h1B, 6'h1C, 6'h1D, 6'h1E, 6'h1F: slot_info = SLOT_RES;
            // 0x23-0x25: stores.
            6'h23, 6'h24, 6'h25: slot_info = SLOT_SI;
            6'h26, 6'h27: slot_info = SLOT_RES;
            // 0x28-0x29 upper immediate; 0x2A-0x2C jumps; 0x2D JALR;
            // 0x2E RET and 0x2F FENCE have no operand fields (SP).
            6'h28, 6'h29: slot_info = SLOT_U;
            6'h2A, 6'h2B, 6'h2C: slot_info = SLOT_JMP;
            6'h2D: slot_info = SLOT_IJ;
            6'h2E, 6'h2F: slot_info = SLOT_SP;
            // 0x30-0x37: branches; 0x38-0x3B: atomics (RRR field shape).
            6'h30, 6'h31, 6'h32, 6'h33, 6'h34, 6'h35, 6'h36, 6'h37: slot_info = SLOT_BR;
            6'h38, 6'h39, 6'h3A, 6'h3B: slot_info = SLOT_RRR;
            6'h3C, 6'h3D, 6'h3E, 6'h3F: slot_info = SLOT_RES;
            // A slot missing from this table is a bug, not a NOP: let X
            // propagate so the coverage gate fails loudly.
            default: slot_info = 4'bxxxx;
        endcase
    endfunction

    wire [3:0] slot      = slot_info(opcode);
    wire       is_undef  = slot[3];
    wire [2:0] fmt_code  = slot[2:0];

    // Derived chips (one per consumer; keeping them named makes the field
    // extraction below readable and mirrors the VHDL tree's idiom).
    wire fmt_rrr   = (fmt_code == BRAD_FMT_RRR);
    wire fmt_ri    = (fmt_code == BRAD_FMT_RI);
    wire fmt_si    = (fmt_code == BRAD_FMT_SI);
    wire fmt_u     = (fmt_code == BRAD_FMT_U);
    wire fmt_jmp   = (fmt_code == BRAD_FMT_JMP);
    wire fmt_ij    = (fmt_code == BRAD_FMT_IJ);
    wire fmt_br    = (fmt_code == BRAD_FMT_BR);
    wire fmt_amo   = (opcode >= 6'h38 && opcode <= 6'h3B);
    wire is_ret    = (opcode == 6'h2E);
    wire is_fence  = (opcode == 6'h2F);
    wire is_nop    = (opcode == 6'h00);

    // ─── Register write enable ────────────────────────────────
    // NOP, stores, branches, JMP, RET and FENCE write no register.
    // CALL writes the link register (r15) regardless of its rd field.
    wire reg_we = ((fmt_rrr || fmt_ri || fmt_u || fmt_amo) && !is_nop) ||
                  (opcode == 6'd43) ||   // JAL
                  (opcode == 6'd44) ||   // CALL
                  (opcode == 6'd45);     // JALR

    // ─── Register file read addresses ─────────────────────────
    // RRR/AMO : rs1 = [20:16], rs2 = [15:11]
    // RI/IJ   : rs1 = [20:16]
    // SI      : rs1 = [20:16], rs2 (store data) = [25:21]
    // BR      : rs1 = [25:21], rs2 = [20:16]
    // RET     : reads the link register r15
    // JMP/U   : no register read
    assign rf_raddr1 = fmt_br     ? f_rd  :
                       is_ret     ? BRAD_LR :
                       (fmt_rrr || fmt_ri || fmt_si || fmt_ij || fmt_amo) ? f_rs1 :
                       5'd0;
    assign rf_raddr2 = fmt_rrr ? f_rs2 :
                       fmt_amo ? f_rs2 :
                       fmt_si  ? f_rd  :
                       fmt_br  ? f_rs1 :
                       5'd0;

    // The format code now comes from the exhaustive table above.  AMO still
    // reuses the RRR field shape; brad_execute distinguishes it by opcode.

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            dec_valid   <= 1'b0;
            dec_opcode  <= 6'd0;
            dec_rd      <= 5'd0;
            dec_rs1     <= 5'd0;
            dec_rs2     <= 5'd0;
            dec_rs1_val <= 32'd0;
            dec_rs2_val <= 32'd0;
            dec_pc      <= 32'd0;
            dec_imm     <= 32'd0;
            dec_reg_we  <= 1'b0;
            dec_undef   <= 1'b0;
            dec_fmt     <= BRAD_FMT_SP;
        end else if (flush) begin
            dec_valid <= 1'b0;
        end else if (!stall) begin
            dec_valid   <= fetch_valid;
            dec_opcode  <= opcode;
            dec_pc      <= fetch_pc;
            dec_undef   <= is_undef;
            dec_fmt     <= fmt_code;

            // Field extraction.  Roles, not slices:
            //   RRR/AMO : rd, rs1, rs2
            //   RI/IJ   : rd, rs1, sext(imm16)
            //   SI      : rs1, rs2 (from [25:21]), sext(imm16)
            //   BR      : rs1 (from [25:21]), rs2 (from [20:16]), sext(imm16)<<2
            //   JMP     : rd, sext(imm21)<<2   (CALL overrides rd with lr)
            //   U       : rd, sext(imm21)      (execute shifts by 11)
            if (fmt_rrr || fmt_amo) begin
                dec_rd   <= is_nop ? 5'd0 : f_rd;
                dec_rs1  <= f_rs1;
                dec_rs2  <= f_rs2;
                dec_imm  <= 32'd0;
            end else if (fmt_ri) begin
                dec_rd   <= f_rd;
                dec_rs1  <= f_rs1;
                dec_rs2  <= 5'd0;
                dec_imm  <= { {16{imm16[15]}}, imm16 };
            end else if (fmt_si) begin
                dec_rd   <= 5'd0;   // stores have no destination
                dec_rs1  <= f_rs1;
                dec_rs2  <= f_rd;   // [25:21] holds the store source
                dec_imm  <= { {16{imm16[15]}}, imm16 };
            end else if (fmt_br) begin
                dec_rd   <= 5'd0;
                dec_rs1  <= f_rd;   // [25:21]
                dec_rs2  <= f_rs1;  // [20:16]
                dec_imm  <= { {14{imm16[15]}}, imm16, 2'b00 };  // bytes
            end else if (fmt_ij) begin
                dec_rd   <= f_rd;
                dec_rs1  <= f_rs1;
                dec_rs2  <= 5'd0;
                dec_imm  <= { {16{imm16[15]}}, imm16 };
            end else if (fmt_jmp) begin
                dec_rd   <= (opcode == 6'd44) ? BRAD_LR : f_rd;  // CALL -> lr
                dec_rs1  <= 5'd0;
                dec_rs2  <= 5'd0;
                dec_imm  <= { {9{imm21[20]}}, imm21, 2'b00 };    // bytes
            end else if (fmt_u) begin
                dec_rd   <= f_rd;
                dec_rs1  <= 5'd0;
                dec_rs2  <= 5'd0;
                dec_imm  <= { {11{imm21[20]}}, imm21 };
            end else begin
                // RET, FENCE, NOP
                dec_rd   <= 5'd0;
                dec_rs1  <= 5'd0;
                dec_rs2  <= 5'd0;
                dec_imm  <= 32'd0;
            end

            dec_rs1_val <= rf_rdata1;
            dec_rs2_val <= rf_rdata2;
            dec_reg_we  <= reg_we && !is_undef;
        end
    end

endmodule
