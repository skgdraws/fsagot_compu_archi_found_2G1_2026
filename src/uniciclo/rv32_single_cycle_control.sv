// Control decoding for the combinational RV32 single-cycle datapath.
module rv32_single_cycle_control (
    input  logic [6:0] opcode,
    input  logic [2:0] funct3,
    input  logic [2:0] instruction_class,
    output logic       alu_uses_immediate,
    output logic       alu_uses_pc,
    output logic       is_branch,
    output logic       is_jal,
    output logic       is_jalr,
    output logic       is_load,
    output logic       is_store,
    output logic       is_fp_load,
    output logic       is_fp_store,
    output logic       is_atomic,
    output logic       is_csr,
    output logic       is_fence,
    output logic       is_fp_operation
);

    always_comb begin
        alu_uses_immediate = 1'b0;
        alu_uses_pc = 1'b0;
        is_branch = 1'b0;
        is_jal = 1'b0;
        is_jalr = 1'b0;
        is_load = 1'b0;
        is_store = 1'b0;
        is_fp_load = 1'b0;
        is_fp_store = 1'b0;
        is_atomic = (instruction_class == 3'd5);
        is_csr = (opcode == 7'b1110011) &&
                 (instruction_class == 3'd6) && (funct3 != 3'b000);
        is_fence = (opcode == 7'b0001111);
        is_fp_operation = (instruction_class == 3'd4) &&
                          (opcode != 7'b0000111) &&
                          (opcode != 7'b0100111);

        case (opcode)
            7'b0010011,
            7'b0000011,
            7'b0100011,
            7'b0000111,
            7'b0100111: begin
                alu_uses_immediate = 1'b1;
                is_load = (opcode == 7'b0000011);
                is_store = (opcode == 7'b0100011);
                is_fp_load = (opcode == 7'b0000111);
                is_fp_store = (opcode == 7'b0100111);
            end
            7'b0110111: alu_uses_immediate = 1'b1;
            7'b0010111: begin
                alu_uses_immediate = 1'b1;
                alu_uses_pc = 1'b1;
            end
            7'b1100011: is_branch = 1'b1;
            7'b1101111: is_jal = 1'b1;
            7'b1100111: is_jalr = 1'b1;
            default: begin end
        endcase
    end

endmodule
