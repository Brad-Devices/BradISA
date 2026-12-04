// SPDX-License-Identifier: MIT
// BradISA V2 -- Decode Coverage Testbench
// Verifies all 64 opcode slots decode correctly:
//   * 50 assigned slots decode to the expected format, field roles and
//     register-write enable;
//   * 14 reserved slots assert undef and write nothing.
//
// This is not a "64 cycles elapsed" test.  The expectation table below is
// written independently of brad_decode.v, so a decoder that NOPs everything,
// assigns the wrong format, or leaves a slot undefined fails with the exact
// opcode and signal named.  Every check uses !== so an X from a hole in the
// DUT's case table is a failure too.

`include "bradisa_defines.v"

module tb_decode_coverage;

    reg         clk;
    reg         rst_n;
    reg         fetch_valid;
    reg  [31:0] fetch_pc;
    reg  [31:0] fetch_insn;
    reg         stall;
    reg         flush;

    wire [4:0]  rf_raddr1;
    wire [4:0]  rf_raddr2;
    reg  [31:0] rf_rdata1 = 32'd0;
    reg  [31:0] rf_rdata2 = 32'd0;

    wire        dec_valid;
    wire [5:0]  dec_opcode;
    wire [4:0]  dec_rd;
    wire [4:0]  dec_rs1;
    wire [4:0]  dec_rs2;
    wire [31:0] dec_rs1_val;
    wire [31:0] dec_rs2_val;
    wire [31:0] dec_pc;
    wire [31:0] dec_imm;
    wire        dec_reg_we;
    wire        dec_undef;
    wire [2:0]  dec_fmt;

    brad_decode dut (
        .clk(clk), .rst_n(rst_n),
        .fetch_valid(fetch_valid), .fetch_pc(fetch_pc), .fetch_insn(fetch_insn),
        .stall(stall), .flush(flush),
        .rf_raddr1(rf_raddr1), .rf_rdata1(rf_rdata1),
        .rf_raddr2(rf_raddr2), .rf_rdata2(rf_rdata2),
        .dec_valid(dec_valid), .dec_opcode(dec_opcode), .dec_rd(dec_rd),
        .dec_rs1(dec_rs1), .dec_rs2(dec_rs2), .dec_rs1_val(dec_rs1_val),
        .dec_rs2_val(dec_rs2_val), .dec_pc(dec_pc), .dec_imm(dec_imm),
        .dec_reg_we(dec_reg_we), .dec_undef(dec_undef), .dec_fmt(dec_fmt)
    );

    always #5 clk = ~clk;

    // ─── Independent expectation table ────────────────────────────
    // {reserved, reg_we, format}.  Written from bradisa_spec.tex, not read
    // from the DUT.  If this table and brad_decode.v disagree, CI goes red.
    localparam [4:0] E_RRR_W  = {1'b0, 1'b1, BRAD_FMT_RRR};
    localparam [4:0] E_NOP    = {1'b0, 1'b0, BRAD_FMT_RRR};
    localparam [4:0] E_RI_W   = {1'b0, 1'b1, BRAD_FMT_RI};
    localparam [4:0] E_SI_N   = {1'b0, 1'b0, BRAD_FMT_SI};
    localparam [4:0] E_BR_N   = {1'b0, 1'b0, BRAD_FMT_BR};
    localparam [4:0] E_JMP_N  = {1'b0, 1'b0, BRAD_FMT_JMP};
    localparam [4:0] E_JAL_W  = {1'b0, 1'b1, BRAD_FMT_JMP};
    localparam [4:0] E_IJ_W   = {1'b0, 1'b1, BRAD_FMT_IJ};
    localparam [4:0] E_U_W    = {1'b0, 1'b1, BRAD_FMT_U};
    localparam [4:0] E_SP_N   = {1'b0, 1'b0, BRAD_FMT_SP};
    localparam [4:0] E_RES    = {1'b1, 1'b0, BRAD_FMT_SP};

    function [4:0] expected(input [5:0] op);
        case (op)
            6'h00:            expected = E_NOP;      // NOP
            6'h01, 6'h02, 6'h03, 6'h04, 6'h05, 6'h06,
            6'h07, 6'h08, 6'h09, 6'h0A, 6'h0B, 6'h0C,
            6'h0D, 6'h0E:     expected = E_RRR_W;
            6'h0F:            expected = E_RES;
            6'h10, 6'h11, 6'h12, 6'h13, 6'h14, 6'h15,
            6'h16, 6'h17, 6'h18: expected = E_RI_W;
            6'h19, 6'h1A, 6'h1B, 6'h1C, 6'h1D, 6'h1E,
            6'h1F:            expected = E_RES;
            6'h20, 6'h21, 6'h22: expected = E_RI_W;  // loads
            6'h23, 6'h24, 6'h25: expected = E_SI_N;  // stores
            6'h26, 6'h27:     expected = E_RES;
            6'h28, 6'h29:     expected = E_U_W;
            6'h2A:            expected = E_JMP_N;    // JMP
            6'h2B, 6'h2C:     expected = E_JAL_W;    // JAL, CALL
            6'h2D:            expected = E_IJ_W;     // JALR
            6'h2E, 6'h2F:     expected = E_SP_N;     // RET, FENCE
            6'h30, 6'h31, 6'h32, 6'h33, 6'h34, 6'h35,
            6'h36, 6'h37:     expected = E_BR_N;
            6'h38, 6'h39, 6'h3A, 6'h3B: expected = E_RRR_W; // AMO
            6'h3C, 6'h3D, 6'h3E, 6'h3F: expected = E_RES;
            default:          expected = 5'bxxxxx;   // a hole must fail
        endcase
    endfunction

    integer op;
    integer assigned_count = 0;
    integer reserved_count = 0;
    integer fail_count = 0;
    reg [4:0] exp;
    reg [31:0] test_insn;

    task automatic mismatch(input [5:0] uop, input [80:0] what);
        // A short code is displayed per check below; this task only counts.
        fail_count = fail_count + 1;
        $display("  ERROR op=0x%02X: %0s (dutop=%h insn=%h undef=%b/%b fmt=%0d/%0d we=%b/%b)",
                 uop, what, dec_opcode, fetch_insn, dec_undef, exp[4],
                 dec_fmt, exp[2:0], dec_reg_we, exp[3]);
    endtask

    initial begin
        $dumpfile("tb_decode_coverage.vcd");
        $dumpvars(0, tb_decode_coverage);

        clk = 0;
        rst_n = 0;
        fetch_valid = 0;
        fetch_pc = 32'd0;
        fetch_insn = 32'd0;
        stall = 0;
        flush = 0;

        #15 rst_n = 1;

        for (op = 0; op < 64; op = op + 1) begin
            exp = expected(op[5:0]);

            // Construct an instruction with known fields for this format.
            // rd=7, rs1=11, rs2=13, imm16=0x1234, imm21=0x12345.
            case (exp[2:0])
                BRAD_FMT_RRR: test_insn = {op[5:0], 5'd7, 5'd11, 5'd13, 11'd0};
                BRAD_FMT_RI, BRAD_FMT_SI, BRAD_FMT_BR, BRAD_FMT_IJ:
                              test_insn = {op[5:0], 5'd7, 5'd11, 16'h1234};
                BRAD_FMT_JMP, BRAD_FMT_U:
                              test_insn = {op[5:0], 5'd7, 21'h12345};
                default:      test_insn = {op[5:0], 26'd0};  // SP / reserved
            endcase

            fetch_valid = 1;
            fetch_pc = op * 4;
            fetch_insn = test_insn;
            @(posedge clk);
            #1;

            if (exp[4]) reserved_count = reserved_count + 1;
            else        assigned_count = assigned_count + 1;

            if (dec_valid !== 1'b1)
                mismatch(op[5:0], "dec_valid");
            if (dec_undef !== exp[4])
                mismatch(op[5:0], "dec_undef");
            if (dec_fmt !== exp[2:0])
                mismatch(op[5:0], "dec_fmt");
            if (dec_reg_we !== exp[3])
                mismatch(op[5:0], "dec_reg_we");

            // Field roles matter: a decoder can get the format right and
            // still put the store data in the wrong slice.
            if (!exp[4]) begin
                case (exp[2:0])
                    BRAD_FMT_RRR: begin
                        if (dec_rd !== (op[5:0] == 6'h00 ? 5'd0 : 5'd7)) mismatch(op[5:0], "rd");
                        if (dec_rs1 !== 5'd11) mismatch(op[5:0], "rs1");
                        if (dec_rs2 !== 5'd13) mismatch(op[5:0], "rs2");
                        if (dec_imm !== 32'd0) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_RI: begin
                        if (dec_rd !== 5'd7) mismatch(op[5:0], "rd");
                        if (dec_rs1 !== 5'd11) mismatch(op[5:0], "rs1");
                        if (dec_rs2 !== 5'd0) mismatch(op[5:0], "rs2");
                        if (dec_imm !== 32'h00001234) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_SI: begin
                        if (dec_rd !== 5'd0) mismatch(op[5:0], "rd");
                        if (dec_rs1 !== 5'd11) mismatch(op[5:0], "rs1");
                        if (dec_rs2 !== 5'd7) mismatch(op[5:0], "rs2");
                        if (dec_imm !== 32'h00001234) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_BR: begin
                        if (dec_rd !== 5'd0) mismatch(op[5:0], "rd");
                        if (dec_rs1 !== 5'd7) mismatch(op[5:0], "rs1");
                        if (dec_rs2 !== 5'd11) mismatch(op[5:0], "rs2");
                        if (dec_imm !== 32'h000048D0) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_IJ: begin
                        if (dec_rd !== 5'd7) mismatch(op[5:0], "rd");
                        if (dec_rs1 !== 5'd11) mismatch(op[5:0], "rs1");
                        if (dec_imm !== 32'h00001234) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_JMP: begin
                        if (dec_rd !== (op[5:0] == 6'h2C ? BRAD_LR : 5'd7)) mismatch(op[5:0], "rd");
                        if (dec_imm !== 32'h00048D14) mismatch(op[5:0], "imm");
                    end
                    BRAD_FMT_U: begin
                        if (dec_rd !== 5'd7) mismatch(op[5:0], "rd");
                        if (dec_imm !== 32'h00012345) mismatch(op[5:0], "imm");
                    end
                endcase
            end
        end

        fetch_valid = 0;
        #20;

        $display("");
        $display("=== DECODE COVERAGE SUMMARY ===");
        $display("  Total slots:    64");
        $display("  Assigned:       %0d", assigned_count);
        $display("  Reserved/undef: %0d", reserved_count);
        $display("  Failures:       %0d", fail_count);

        if (assigned_count == 50 && reserved_count == 14 && fail_count == 0)
            $display("  RESULT: PASS -- 50 assigned, 14 reserved, every slot checked");
        else
            $display("  RESULT: FAIL -- assigned=%0d reserved=%0d failures=%0d",
                     assigned_count, reserved_count, fail_count);

        $finish;
    end

endmodule
