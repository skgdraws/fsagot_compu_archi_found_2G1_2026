module tb_rv32c_decompressor;

    logic [31:0] instruction_in;
    logic [31:0] instruction_out;
    logic is_compressed;
    logic illegal;

    rv32c_decompressor dut (.*);

    task automatic check_instruction(
        input logic [31:0] encoded,
        input logic [31:0] expected,
        input logic expected_compressed,
        input logic expected_illegal
    );
        begin
            instruction_in = encoded;
            #1;
            if (instruction_out !== expected ||
                is_compressed !== expected_compressed ||
                illegal !== expected_illegal) begin
                $error(
                    "entrada=%h esperado=%h compressed=%b illegal=%b, obtenido=%h compressed=%b illegal=%b",
                    encoded, expected, expected_compressed, expected_illegal,
                    instruction_out, is_compressed, illegal
                );
                $fatal(1);
            end
        end
    endtask

    initial begin
        // Instrucciones de 32 bits pasan sin alteracion.
        check_instruction(32'hFFF0_0293, 32'hFFF0_0293, 1'b0, 1'b0);

        // C.NOP y C.ADDI x9, x9, 1.
        check_instruction(32'h0000_0001, 32'h0000_0013, 1'b1, 1'b0);
        check_instruction(32'h0000_0485, 32'h0014_8493, 1'b1, 1'b0);
        check_instruction(32'h0000_4415, 32'h0050_0413, 1'b1, 1'b0);

        // C.ADDI4SPN x8, sp, 4 y C.LW x9, 4(x10).
        check_instruction(32'h0000_0040, 32'h0041_0413, 1'b1, 1'b0);
        check_instruction(32'h0000_4144, 32'h0045_2483, 1'b1, 1'b0);

        // C.FLD f9, 8(x10) y C.FSW f9, 4(x10).
        check_instruction(32'h0000_2504, 32'h0085_3487, 1'b1, 1'b0);
        check_instruction(32'h0000_E144, 32'h0095_2227, 1'b1, 1'b0);

        // C.JAL +2, C.JR x1, C.EBREAK y C.BEQZ x8, +2.
        check_instruction(32'h0000_2009, 32'h0020_00EF, 1'b1, 1'b0);
        check_instruction(32'h0000_8082, 32'h0000_8067, 1'b1, 1'b0);
        check_instruction(32'h0000_9002, 32'h0010_0073, 1'b1, 1'b0);
        check_instruction(32'h0000_C009, 32'h0004_0163, 1'b1, 1'b0);

        // C.LWSP x9, 4(sp), C.FLDSP f9, 8(sp), C.SWSP x9, 4(sp).
        check_instruction(32'h0000_4492, 32'h0041_2483, 1'b1, 1'b0);
        check_instruction(32'h0000_2486, 32'h0081_3487, 1'b1, 1'b0);
        check_instruction(32'h0000_C226, 32'h0091_2223, 1'b1, 1'b0);

        // Reserved encodings and unsupported >32-bit instruction prefixes trap.
        check_instruction(32'h0000_0000, 32'b0, 1'b1, 1'b1);
        check_instruction(32'h0000_4002, 32'b0, 1'b1, 1'b1);
        check_instruction(32'h0000_001F, 32'b0, 1'b0, 1'b1);

        $display("Pruebas del descompresor RV32C pasaron.");
        $finish;
    end

endmodule
