module tb_rv32_fp_unit_model;

    logic [31:0] instruction;
    logic [63:0] source_a, source_b, source_c;
    logic [31:0] integer_source_a;
    logic [2:0] frm;
    logic [63:0] result;
    logic [31:0] integer_result;
    logic writes_fp, writes_integer, valid;

    rv32_fp_unit_model dut (.*);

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

        // FADD.D: 1.0 + 2.0 = 3.0
        instruction = 32'h0220_80D3;
        source_a = 64'h3FF0_0000_0000_0000;
        source_b = 64'h4000_0000_0000_0000;
        #1;
        if (!valid || !writes_fp ||
            result !== 64'h4008_0000_0000_0000)
            $fatal(1, "Error en FADD.D: valid=%b result=%h", valid, result);

        // FEQ.S y FCVT.S.W.
        instruction = 32'hA022_A0D3;
        source_a = {32'hFFFF_FFFF, 32'h3F80_0000};
        source_b = source_a;
        #1;
        if (!valid || !writes_integer || integer_result != 32'd1)
            $fatal(1, "Error en FEQ.S");

        instruction = 32'hD000_00D3;
        integer_source_a = 32'd3;
        #1;
        if (!valid || !writes_fp ||
            result !== {32'hFFFF_FFFF, 32'h4040_0000})
            $fatal(1, "Error en FCVT.S.W");

        // FMV.X.W preserves the exact single-precision bit pattern.
        instruction = 32'hE000_0053;
        source_a = {32'hFFFF_FFFF, 32'h8000_0000};
        #1;
        if (!valid || !writes_integer || integer_result != 32'h8000_0000)
            $fatal(1, "Error en FMV.X.W");

        $display("Pruebas basicas del modelo de FPU RV32F/D pasaron.");
        $finish;
    end

endmodule
