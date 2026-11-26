// Front-end decoder for mixed 16/32-bit RV32GC instruction streams.
// The fetch input must place the halfword at the current PC in bits [15:0].
module rv32_instruction_decoder (
    input  logic [31:0] fetched_instruction,
    output logic [31:0] instruction,
    output logic [2:0]  instruction_length,
    output logic        instruction_illegal,
    output logic        decode_valid,
    output logic [2:0]  instruction_class,
    output logic [4:0]  rd,
    output logic [4:0]  rs1,
    output logic [4:0]  rs2,
    output logic [4:0]  rs3,
    output logic [31:0] immediate,
    output logic [6:0]  opcode,
    output logic [2:0]  funct3,
    output logic [6:0]  funct7,
    output logic [4:0]  alu_control,
    output logic        writes_integer_rd,
    output logic        writes_fp_rd,
    output logic        reads_memory,
    output logic        writes_memory
);

    logic is_compressed;
    logic compressed_illegal;

    rv32c_decompressor decompress (
        .instruction_in(fetched_instruction),
        .instruction_out(instruction),
        .is_compressed(is_compressed),
        .illegal(compressed_illegal)
    );

    rv32_decoder_32 decode (
        .instruction(instruction),
        .decode_valid(decode_valid),
        .instruction_class(instruction_class),
        .rd(rd),
        .rs1(rs1),
        .rs2(rs2),
        .rs3(rs3),
        .immediate(immediate),
        .opcode(opcode),
        .funct3(funct3),
        .funct7(funct7),
        .alu_control(alu_control),
        .writes_integer_rd(writes_integer_rd),
        .writes_fp_rd(writes_fp_rd),
        .reads_memory(reads_memory),
        .writes_memory(writes_memory)
    );

    assign instruction_length = is_compressed ? 3'd2 : 3'd4;
    assign instruction_illegal = compressed_illegal || !decode_valid;

endmodule
