module tb_rv32_decoder_32;

    logic [31:0] instruction;
    logic decode_valid;
    logic [2:0] instruction_class;
    logic [4:0] rd, rs1, rs2, rs3, alu_control;
    logic [31:0] immediate;
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;
    logic writes_integer_rd, writes_fp_rd, reads_memory, writes_memory;

    rv32_decoder_32 dut (.*);

    initial begin
        // ADDI x5, x0, -1
        instruction = 32'hFFF0_0293;
        #1;
        if (!decode_valid || rd != 5'd5 || rs1 != 5'd0 ||
            immediate != 32'hFFFF_FFFF || alu_control != 5'h00 ||
            !writes_integer_rd)
            $fatal(1, "Error decodificando ADDI");

        // MUL x3, x1, x2
        instruction = 32'h0220_81B3;
        #1;
        if (!decode_valid || instruction_class != 3'd1 ||
            rd != 5'd3 || rs1 != 5'd1 || rs2 != 5'd2 ||
            alu_control != 5'h0A)
            $fatal(1, "Error decodificando MUL");

        // SW x2, 12(x1)
        instruction = 32'h0020_A623;
        #1;
        if (!decode_valid || !writes_memory || reads_memory ||
            immediate != 32'd12 || rs1 != 5'd1 || rs2 != 5'd2)
            $fatal(1, "Error decodificando SW");

        // FLW f1, 0(x2)
        instruction = 32'h0001_2087;
        #1;
        if (!decode_valid || instruction_class != 3'd4 ||
            !writes_fp_rd || !reads_memory || rd != 5'd1)
            $fatal(1, "Error decodificando FLW");

        // FMADD.S es legal; el formato reservado de 128 bits no lo es en RV32GC.
        instruction = 32'h0820_80C3;
        #1;
        if (!decode_valid || instruction_class != 3'd4 || !writes_fp_rd)
            $fatal(1, "Error decodificando FMADD.S");
        instruction = 32'h0400_00C3;
        #1;
        if (decode_valid || writes_fp_rd)
            $fatal(1, "Se acepto un formato FMA reservado");

        // LR.W exige rs2=x0; un funct5 atomico reservado tampoco es valido.
        instruction = {5'b00010, 2'b00, 5'd0, 5'd2, 3'b010, 5'd3, 7'b0101111};
        #1;
        if (!decode_valid || writes_memory)
            $fatal(1, "Error decodificando LR.W");
        instruction = {5'b00101, 2'b00, 5'd2, 5'd1, 3'b010, 5'd3, 7'b0101111};
        #1;
        if (decode_valid || writes_memory || writes_integer_rd)
            $fatal(1, "Se acepto un AMO reservado");

        // CSR funct3 reservado y opcode no soportado.
        instruction = 32'h0000_4073;
        #1;
        if (decode_valid || writes_integer_rd)
            $fatal(1, "Se acepto un CSR con funct3 reservado");
        instruction = 32'h0000_000B;
        #1;
        if (decode_valid)
            $fatal(1, "Se acepto un opcode no soportado");

        $display("Pruebas del decodificador RV32I/M/F/D/A/system pasaron.");
        $finish;
    end

endmodule
