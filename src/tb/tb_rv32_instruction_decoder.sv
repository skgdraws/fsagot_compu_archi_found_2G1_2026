module tb_rv32_instruction_decoder;

    logic [31:0] fetched_instruction;
    logic [31:0] instruction;
    logic [2:0] instruction_length;
    logic instruction_illegal, decode_valid;
    logic [2:0] instruction_class;
    logic [4:0] rd, rs1, rs2, rs3, alu_control;
    logic [31:0] immediate;
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;
    logic writes_integer_rd, writes_fp_rd, reads_memory, writes_memory;

    rv32_instruction_decoder dut (.*);

    initial begin
        fetched_instruction = 32'h0000_0485; // C.ADDI x9, 1
        #1;
        if (instruction != 32'h0014_8493 || instruction_length != 3'd2 ||
            instruction_illegal || !decode_valid || rd != 5'd9 ||
            alu_control != 5'h00)
            $fatal(1, "Error integrando C con el decodificador RV32I");

        fetched_instruction = 32'hFFF0_0293; // ADDI x5, x0, -1
        #1;
        if (instruction != fetched_instruction || instruction_length != 3'd4 ||
            instruction_illegal || !decode_valid || immediate != 32'hFFFF_FFFF)
            $fatal(1, "Error decodificando instruccion RV32I de 32 bits");

        fetched_instruction = 32'h0000_0000; // C reserved
        #1;
        if (!instruction_illegal || decode_valid || writes_integer_rd)
            $fatal(1, "No se notifico instruccion comprimida ilegal");

        $display("Pruebas del front-end RV32GC pasaron.");
        $finish;
    end

endmodule
