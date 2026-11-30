module tb_rv32_fp_unit_model;

    logic [31:0] instruction;
    logic [63:0] source_a, source_b, source_c;
    logic [31:0] integer_source_a;
    logic [2:0] frm;
    logic [63:0] result;
    logic [31:0] integer_result;
    logic [4:0] exception_flags;
    logic writes_fp, writes_integer, valid;

    rv32_fp_unit_model dut (.*);

    task automatic fp_instruction(
        input logic [6:0] funct7,
        input logic [4:0] source2,
        input logic [4:0] source1,
        input logic [2:0] funct3,
        input logic [4:0] destination,
        input logic [6:0] opcode
    );
        instruction = {funct7, source2, source1, funct3, destination, opcode};
        #1;
    endtask

    task automatic check_fp_result(
        input logic [63:0] expected,
        input string operation_name
    );
        if (!valid || !writes_fp || writes_integer || result !== expected)
            $fatal(1, "%s: valid=%b fp=%b int=%b resultado=%h esperado=%h",
                   operation_name, valid, writes_fp, writes_integer,
                   result, expected);
    endtask

    initial begin
        // FADD.S: 1.0 + 2.0 = 3.0
        instruction = 32'h0020_80D3;
        source_a = {32'hFFFF_FFFF, 32'h3F80_0000};
        source_b = {32'hFFFF_FFFF, 32'h4000_0000};
        source_c = 64'b0;
        integer_source_a = 32'b0;
        frm = 3'b000;
        #1;
        if (!valid || !writes_fp || writes_integer ||
            result !== {32'hFFFF_FFFF, 32'h4040_0000})
            $fatal(1, "Error en FADD.S: valid=%b result=%h", valid, result);

        source_a = {32'hFFFF_FFFF, 32'h4040_0000};
        source_b = {32'hFFFF_FFFF, 32'h4000_0000};
        fp_instruction(7'b0000100, 5'd1, 5'd2, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h3F80_0000}, "FSUB.S");
        fp_instruction(7'b0001000, 5'd1, 5'd2, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h40C0_0000}, "FMUL.S");
        fp_instruction(7'b0001100, 5'd1, 5'd2, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h3FC0_0000}, "FDIV.S");
        source_a = {32'hFFFF_FFFF, 32'h7F80_0000};
        source_b = source_a;
        fp_instruction(7'b0001100, 5'd1, 5'd2, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h7FC0_0000}, "FDIV.S Inf/Inf");
        if (!exception_flags[4])
            $fatal(1, "FDIV.S Inf/Inf no levanto NV");
        source_a = {32'hFFFF_FFFF, 32'hC000_0000};
        fp_instruction(7'b0101100, 5'd0, 5'd2, 3'b000, 5'd3, 7'b1010011);
        if (!valid || !exception_flags[4])
            $fatal(1, "FSQRT.S negativo no levanto NV");
        source_a = {32'hFFFF_FFFF, 32'h4080_0000};
        fp_instruction(7'b0101100, 5'd0, 5'd2, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h4000_0000}, "FSQRT.S");

        // FSGNJ/FSGNJN/FSGNJX copy, invert, or xor just the sign bit.
        source_a = {32'hFFFF_FFFF, 32'h3F80_0000};
        source_b = {32'hFFFF_FFFF, 32'hC000_0000};
        fp_instruction(7'b0010000, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'hBF80_0000}, "FSGNJ.S");
        fp_instruction(7'b0010000, 5'd2, 5'd1, 3'b001, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h3F80_0000}, "FSGNJN.S");
        fp_instruction(7'b0010000, 5'd2, 5'd1, 3'b010, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'hBF80_0000}, "FSGNJX.S");

        // MIN/MAX handle NaNs and signed zero per the RISC-V operation rules.
        source_a = {32'hFFFF_FFFF, 32'h7FC0_0001};
        source_b = {32'hFFFF_FFFF, 32'h3F80_0000};
        fp_instruction(7'b0010100, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h3F80_0000}, "FMIN.S with qNaN");
        if (exception_flags != 5'b0)
            $fatal(1, "FMIN.S no debe invalidar un qNaN");
        source_a = {32'hFFFF_FFFF, 32'h8000_0000};
        source_b = {32'hFFFF_FFFF, 32'h0000_0000};
        fp_instruction(7'b0010100, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h8000_0000}, "FMIN.S signed zero");
        fp_instruction(7'b0010100, 5'd2, 5'd1, 3'b001, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h0000_0000}, "FMAX.S signed zero");

        // Compare, NaN classification, boxing, and conversion boundary cases.
        source_a = {32'hFFFF_FFFF, 32'h7FC0_0001};
        source_b = {32'hFFFF_FFFF, 32'h3F80_0000};
        fp_instruction(7'b1010000, 5'd2, 5'd1, 3'b010, 5'd3, 7'b1010011);
        if (!valid || !writes_integer || integer_result != 0 ||
            exception_flags != 0)
            $fatal(1, "FEQ.S con qNaN debe ser falso sin NV");
        fp_instruction(7'b1010000, 5'd2, 5'd1, 3'b001, 5'd3, 7'b1010011);
        if (!valid || integer_result != 0 || !exception_flags[4])
            $fatal(1, "FLT.S con qNaN debe ser falso y levantar NV");
        source_a = {32'h0000_0000, 32'h3F80_0000};
        fp_instruction(7'b0000000, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h7FC0_0000},
                        "NaN boxing de operando S");

        // FADD.D: 1.0 + 2.0 = 3.0
        instruction = 32'h0220_80D3;
        source_a = 64'h3FF0_0000_0000_0000;
        source_b = 64'h4000_0000_0000_0000;
        #1;
        if (!valid || !writes_fp ||
            result !== 64'h4008_0000_0000_0000)
            $fatal(1, "Error en FADD.D: valid=%b result=%h", valid, result);
        source_a = 64'h4008_0000_0000_0000; // 3.0
        source_b = 64'h4000_0000_0000_0000; // 2.0
        fp_instruction(7'b0000101, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h3FF0_0000_0000_0000, "FSUB.D");
        fp_instruction(7'b0001001, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h4018_0000_0000_0000, "FMUL.D");
        fp_instruction(7'b0001101, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h3FF8_0000_0000_0000, "FDIV.D");
        source_a = 64'h7FF0_0000_0000_0000;
        source_b = source_a;
        fp_instruction(7'b0001101, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h7FF8_0000_0000_0000, "FDIV.D Inf/Inf");
        if (!exception_flags[4])
            $fatal(1, "FDIV.D Inf/Inf no levanto NV");
        source_a = 64'h4010_0000_0000_0000; // 4.0
        fp_instruction(7'b0101101, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h4000_0000_0000_0000, "FSQRT.D");
        source_a = 64'h7FF8_0000_0000_0001;
        source_b = 64'h3FF0_0000_0000_0000;
        fp_instruction(7'b0010101, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h3FF0_0000_0000_0000, "FMIN.D with qNaN");
        source_a = 64'h8000_0000_0000_0000;
        source_b = 64'h0000_0000_0000_0000;
        fp_instruction(7'b0010101, 5'd2, 5'd1, 3'b001, 5'd3, 7'b1010011);
        check_fp_result(64'h0000_0000_0000_0000, "FMAX.D signed zero");
        source_a = 64'h3FF0_0000_0000_0000;
        source_b = 64'hC000_0000_0000_0000;
        fp_instruction(7'b0010001, 5'd2, 5'd1, 3'b010, 5'd3, 7'b1010011);
        check_fp_result(64'hBFF0_0000_0000_0000, "FSGNJX.D");

        // FEQ.S and FLE.D.
        instruction = 32'hA022_A0D3;
        source_a = {32'hFFFF_FFFF, 32'h3F80_0000};
        source_b = source_a;
        #1;
        if (!valid || !writes_integer || integer_result != 32'd1)
            $fatal(1, "Error en FEQ.S");
        source_a = 64'h4008_0000_0000_0000;
        source_b = 64'h4000_0000_0000_0000;
        fp_instruction(7'b1010001, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || !writes_integer || integer_result != 0)
            $fatal(1, "FLE.D debe ser falso para 3.0 <= 2.0");
        source_a = 64'hC00C_0000_0000_0000; // -3.5
        fp_instruction(7'b1100001, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFC)
            $fatal(1, "FCVT.W.D RNE no redondeo -3.5 a -4");
        fp_instruction(7'b1100001, 5'd0, 5'd1, 3'b001, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFD)
            $fatal(1, "FCVT.W.D RTZ no redondeo -3.5 a -3");
        fp_instruction(7'b1100001, 5'd0, 5'd1, 3'b011, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFD)
            $fatal(1, "FCVT.W.D RUP no redondeo -3.5 a -3");
        fp_instruction(7'b1100001, 5'd0, 5'd1, 3'b010, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFC)
            $fatal(1, "FCVT.W.D RDN no redondeo -3.5 a -4");
        source_a = 64'h41F0_0000_0000_0000; // 2^32
        fp_instruction(7'b1100001, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFF ||
            !exception_flags[4])
            $fatal(1, "FCVT.WU.D overflow saturation/NV failed");
        source_a = 64'hC008_0000_0000_0000; // -3.0
        integer_source_a = 32'hFFFF_FFFD;
        fp_instruction(7'b1101001, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || result !== 64'hC008_0000_0000_0000)
            $fatal(1, "FCVT.D.W signed conversion failed");
        source_a = 64'h41EF_FFFF_FFE0_0000; // 4294967295.0
        fp_instruction(7'b1100001, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFF ||
            exception_flags[4])
            $fatal(1, "FCVT.WU.D max representable value failed");
        fp_instruction(7'b1100001, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'h7FFF_FFFF ||
            !exception_flags[4])
            $fatal(1, "FCVT.W.D positive overflow saturation/NV failed");

        // Signed and unsigned integer-to-FP, including the unsigned high bit.
        instruction = 32'hD000_00D3;
        integer_source_a = 32'd3;
        #1;
        if (!valid || !writes_fp ||
            result !== {32'hFFFF_FFFF, 32'h4040_0000})
            $fatal(1, "Error en FCVT.S.W");
        integer_source_a = 32'hFFFF_FFFF;
        fp_instruction(7'b1101000, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h4F80_0000}, "FCVT.S.WU max");
        fp_instruction(7'b1101001, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || result !== $realtobits(4294967295.0))
            $fatal(1, "FCVT.D.WU max: result=%h", result);

        // FMA encodings all retain the expected sign combination.
        source_a = {32'hFFFF_FFFF, 32'h3FC0_0000}; // 1.5
        source_b = {32'hFFFF_FFFF, 32'h4000_0000}; // 2.0
        source_c = {32'hFFFF_FFFF, 32'h3F80_0000}; // 1.0
        instruction = {5'd3, 2'b00, 5'd2, 5'd1, 3'b000, 5'd4, 7'b1000011};
        #1;
        check_fp_result({32'hFFFF_FFFF, 32'h4080_0000}, "FMADD.S");
        instruction[6:0] = 7'b1000111;
        #1;
        check_fp_result({32'hFFFF_FFFF, 32'h4000_0000}, "FMSUB.S");
        instruction[6:0] = 7'b1001011;
        #1;
        check_fp_result({32'hFFFF_FFFF, 32'hC000_0000}, "FNMSUB.S");
        instruction[6:0] = 7'b1001111;
        #1;
        check_fp_result({32'hFFFF_FFFF, 32'hC080_0000}, "FNMADD.S");
        source_a = 64'h3FF8_0000_0000_0000; // 1.5
        source_b = 64'h4000_0000_0000_0000; // 2.0
        source_c = 64'h3FF0_0000_0000_0000; // 1.0
        instruction = {5'd3, 2'b01, 5'd2, 5'd1, 3'b000, 5'd4, 7'b1000011};
        #1;
        check_fp_result(64'h4010_0000_0000_0000, "FMADD.D");

        // All conversion rounding modes, saturation, NaN boxing, and flags.
        source_a = {32'hFFFF_FFFF, 32'h4020_0000}; // 2.5
        fp_instruction(7'b1100000, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 2)
            $fatal(1, "FCVT.W.S RNE ties-to-even failed");
        fp_instruction(7'b1100000, 5'd0, 5'd1, 3'b100, 5'd3, 7'b1010011);
        if (!valid || integer_result != 3)
            $fatal(1, "FCVT.W.S RMM ties-away failed");
        source_a = {32'hFFFF_FFFF, 32'h7F80_0000};
        fp_instruction(7'b1100000, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'h7FFF_FFFF ||
            !exception_flags[4])
            $fatal(1, "FCVT.W.S +Inf saturation/NV failed");
        fp_instruction(7'b1100000, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        source_a = {32'hFFFF_FFFF, 32'h4F80_0000}; // 2^32
        #1;
        if (!valid || integer_result != 32'hFFFF_FFFF ||
            !exception_flags[4])
            $fatal(1, "FCVT.WU.S overflow: valid=%b result=%h flags=%b",
                   valid, integer_result, exception_flags);
        source_a = {32'hFFFF_FFFF, 32'hBFC0_0000}; // -1.5
        frm = 3'b011;
        fp_instruction(7'b1100000, 5'd0, 5'd1, 3'b111, 5'd3, 7'b1010011);
        if (!valid || integer_result != 32'hFFFF_FFFF)
            $fatal(1, "FCVT.W.S dynamic RUP did not round toward +infinity");
        frm = 3'b101;
        #1;
        if (valid)
            $fatal(1, "FCVT.W.S accepted reserved dynamic frm");
        frm = 3'b000;

        // Precision conversion, FMV, FCLASS and invalid rounding encodings.
        source_a = 64'h4009_21FB_5444_2D18;
        fp_instruction(7'b0100000, 5'd1, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || !writes_fp || result[63:32] != 32'hFFFF_FFFF)
            $fatal(1, "FCVT.S.D failed NaN boxing");
        source_a = result;
        fp_instruction(7'b0100001, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        if (!valid || !writes_fp || result !== 64'h4009_21FB_6000_0000)
            $fatal(1, "FCVT.D.S failed");
        source_a = {32'hFFFF_FFFF, 32'h8000_0000};
        instruction = 32'hE000_0053;
        #1;
        if (!valid || !writes_integer || integer_result != 32'h8000_0000)
            $fatal(1, "FMV.X.W preserves its bit pattern");
        integer_source_a = 32'h8000_0001;
        fp_instruction(7'b1111000, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result({32'hFFFF_FFFF, 32'h8000_0001}, "FMV.W.X");
        fp_instruction(7'b1111001, 5'd0, 5'd1, 3'b000, 5'd3, 7'b1010011);
        check_fp_result(64'h0000_0000_8000_0001, "FMV.D.X");
        source_a = 64'h7FF8_0000_0000_0001;
        instruction = {7'b1110001, 5'd0, 5'd1, 3'b001, 5'd3, 7'b1010011};
        #1;
        if (!valid || !writes_integer || integer_result != 32'h0000_0200)
            $fatal(1, "FCLASS.D qNaN classification failed");
        source_a = {32'hFFFF_FFFF, 32'h8000_0000};
        instruction = {7'b1110000, 5'd0, 5'd1, 3'b001, 5'd3, 7'b1010011};
        #1;
        if (!valid || integer_result != 32'h0000_0008)
            $fatal(1, "FCLASS.S negative zero classification failed");
        fp_instruction(7'b0000000, 5'd2, 5'd1, 3'b101, 5'd3, 7'b1010011);
        if (valid)
            $fatal(1, "FADD.S accepted a reserved rounding mode");
        fp_instruction(7'b0001100, 5'd2, 5'd1, 3'b000, 5'd3, 7'b1010011);
        source_a = {32'hFFFF_FFFF, 32'h3F80_0000};
        source_b = {32'hFFFF_FFFF, 32'h0000_0000};
        #1;
        if (!exception_flags[3])
            $fatal(1, "FDIV.S no establecio DZ");

        $display("Pruebas de operaciones RV32F/D y conversiones pasaron.");
        $finish;
    end

endmodule
