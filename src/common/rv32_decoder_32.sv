// Decodificador de instrucciones de 32 bits RV32I/RV32M y despacho de clases
// RV32A/RV32F/RV32D/CSR. Las instrucciones C deben expandirse antes de este
// modulo; funct fields se exponen para que las unidades especializadas decodifiquen.
module rv32_decoder_32 (
    input  logic [31:0] instruction,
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

    localparam logic [2:0] CLASS_NONE   = 3'd0;
    localparam logic [2:0] CLASS_INTEGER= 3'd1;
    localparam logic [2:0] CLASS_MEMORY = 3'd2;
    localparam logic [2:0] CLASS_BRANCH = 3'd3;
    localparam logic [2:0] CLASS_FLOAT  = 3'd4;
    localparam logic [2:0] CLASS_ATOMIC = 3'd5;
    localparam logic [2:0] CLASS_SYSTEM = 3'd6;

    always_comb begin
        opcode = instruction[6:0];
        rd = instruction[11:7];
        funct3 = instruction[14:12];
        rs1 = instruction[19:15];
        rs2 = instruction[24:20];
        funct7 = instruction[31:25];
        rs3 = instruction[31:27];

        decode_valid = 1'b0;
        instruction_class = CLASS_NONE;
        immediate = 32'b0;
        alu_control = 5'h00;
        writes_integer_rd = 1'b0;
        writes_fp_rd = 1'b0;
        reads_memory = 1'b0;
        writes_memory = 1'b0;

        case (opcode)
            7'b0110111: begin // LUI
                decode_valid = 1'b1;
                instruction_class = CLASS_INTEGER;
                immediate = {instruction[31:12], 12'b0};
                alu_control = 5'h12;
                writes_integer_rd = 1'b1;
            end
            7'b0010111: begin // AUIPC
                decode_valid = 1'b1;
                instruction_class = CLASS_INTEGER;
                immediate = {instruction[31:12], 12'b0};
                writes_integer_rd = 1'b1;
            end
            7'b0010011: begin // OP-IMM
                immediate = {{20{instruction[31]}}, instruction[31:20]};
                instruction_class = CLASS_INTEGER;
                writes_integer_rd = 1'b1;
                case (funct3)
                    3'b000: begin decode_valid = 1'b1; alu_control = 5'h00; end // ADDI
                    3'b010: begin decode_valid = 1'b1; alu_control = 5'h03; end // SLTI
                    3'b011: begin decode_valid = 1'b1; alu_control = 5'h04; end // SLTIU
                    3'b100: begin decode_valid = 1'b1; alu_control = 5'h05; end // XORI
                    3'b110: begin decode_valid = 1'b1; alu_control = 5'h08; end // ORI
                    3'b111: begin decode_valid = 1'b1; alu_control = 5'h09; end // ANDI
                    3'b001: begin
                        decode_valid = (funct7 == 7'b0000000);
                        alu_control = 5'h02;
                    end
                    3'b101: begin
                        decode_valid = (funct7 == 7'b0000000) ||
                                       (funct7 == 7'b0100000);
                        alu_control = (funct7 == 7'b0100000) ? 5'h07 : 5'h06;
                    end
                    default: decode_valid = 1'b0;
                endcase
            end
            7'b0110011: begin // OP / OP-M
                instruction_class = CLASS_INTEGER;
                writes_integer_rd = 1'b1;
                if (funct7 == 7'b0000001) begin
                    decode_valid = 1'b1;
                    case (funct3)
                        3'b000: alu_control = 5'h0A; // MUL
                        3'b001: alu_control = 5'h0B; // MULH
                        3'b010: alu_control = 5'h0C; // MULHSU
                        3'b011: alu_control = 5'h0D; // MULHU
                        3'b100: alu_control = 5'h0E; // DIV
                        3'b101: alu_control = 5'h0F; // DIVU
                        3'b110: alu_control = 5'h10; // REM
                        3'b111: alu_control = 5'h11; // REMU
                    endcase
                end else begin
                    case (funct3)
                        3'b000: begin
                            decode_valid = (funct7 == 7'b0000000) ||
                                           (funct7 == 7'b0100000);
                            alu_control = (funct7 == 7'b0100000) ? 5'h01 : 5'h00;
                        end
                        3'b001: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h02; end
                        3'b010: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h03; end
                        3'b011: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h04; end
                        3'b100: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h05; end
                        3'b101: begin
                            decode_valid = (funct7 == 7'b0000000) ||
                                           (funct7 == 7'b0100000);
                            alu_control = (funct7 == 7'b0100000) ? 5'h07 : 5'h06;
                        end
                        3'b110: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h08; end
                        3'b111: begin decode_valid = (funct7 == 7'b0000000); alu_control = 5'h09; end
                    endcase
                end
            end
            7'b0000011: begin // Loads enteros
                decode_valid = (funct3 == 3'b000) || (funct3 == 3'b001) ||
                               (funct3 == 3'b010) || (funct3 == 3'b100) ||
                               (funct3 == 3'b101);
                instruction_class = CLASS_MEMORY;
                immediate = {{20{instruction[31]}}, instruction[31:20]};
                writes_integer_rd = 1'b1;
                reads_memory = 1'b1;
            end
            7'b0100011: begin // Stores enteros
                decode_valid = (funct3 == 3'b000) || (funct3 == 3'b001) ||
                               (funct3 == 3'b010);
                instruction_class = CLASS_MEMORY;
                immediate = {{20{instruction[31]}}, instruction[31:25],
                             instruction[11:7]};
                writes_memory = 1'b1;
            end
            7'b1100011: begin // Branches
                decode_valid = (funct3 == 3'b000) || (funct3 == 3'b001) ||
                               (funct3 == 3'b100) || (funct3 == 3'b101) ||
                               (funct3 == 3'b110) || (funct3 == 3'b111);
                instruction_class = CLASS_BRANCH;
                immediate = {{19{instruction[31]}}, instruction[31],
                             instruction[7], instruction[30:25],
                             instruction[11:8], 1'b0};
                alu_control = 5'h01;
            end
            7'b1101111: begin // JAL
                decode_valid = 1'b1;
                instruction_class = CLASS_BRANCH;
                immediate = {{11{instruction[31]}}, instruction[31],
                             instruction[19:12], instruction[20],
                             instruction[30:21], 1'b0};
                writes_integer_rd = 1'b1;
            end
            7'b1100111: begin // JALR
                decode_valid = (funct3 == 3'b000);
                instruction_class = CLASS_BRANCH;
                immediate = {{20{instruction[31]}}, instruction[31:20]};
                writes_integer_rd = 1'b1;
            end
            7'b0000111, 7'b0100111: begin
                // FLW/FLD y FSW/FSD.
                decode_valid = (funct3 == 3'b010) || (funct3 == 3'b011);
                instruction_class = CLASS_FLOAT;
                immediate = (opcode == 7'b0000111)
                          ? {{20{instruction[31]}}, instruction[31:20]}
                          : {{20{instruction[31]}}, instruction[31:25],
                             instruction[11:7]};
                writes_fp_rd = (opcode == 7'b0000111);
                reads_memory = (opcode == 7'b0000111);
                writes_memory = (opcode == 7'b0100111);
            end
            7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111: begin
                // FMADD/FMSUB/FNMSUB/FNMADD: fmt=00 para S, 01 para D.
                decode_valid = (instruction[26:25] == 2'b00) ||
                               (instruction[26:25] == 2'b01);
                instruction_class = CLASS_FLOAT;
                writes_fp_rd = 1'b1;
            end
            7'b1010011: begin
                instruction_class = CLASS_FLOAT;
                writes_integer_rd = 1'b0;
                case (funct7)
                    7'b0000000, 7'b0000001, // FADD.S/D
                    7'b0000100, 7'b0000101, // FSUB.S/D
                    7'b0001000, 7'b0001001, // FMUL.S/D
                    7'b0001100, 7'b0001101: begin // FDIV.S/D
                        decode_valid = 1'b1;
                        writes_fp_rd = 1'b1;
                    end
                    7'b0101100, 7'b0101101: begin // FSQRT.S/D
                        decode_valid = (rs2 == 5'd0);
                        writes_fp_rd = decode_valid;
                    end
                    7'b0010000, 7'b0010001: begin // FSGNJ*
                        decode_valid = (funct3 != 3'b011) &&
                                       (funct3 != 3'b100) &&
                                       (funct3 != 3'b101) &&
                                       (funct3 != 3'b110) &&
                                       (funct3 != 3'b111);
                        writes_fp_rd = decode_valid;
                    end
                    7'b0010100, 7'b0010101: begin // FMIN/FMAX
                        decode_valid = (funct3 == 3'b000) ||
                                       (funct3 == 3'b001);
                        writes_fp_rd = decode_valid;
                    end
                    7'b1010000, 7'b1010001: begin // FLE/FLT/FEQ
                        decode_valid = (funct3 == 3'b000) ||
                                       (funct3 == 3'b001) ||
                                       (funct3 == 3'b010);
                        writes_integer_rd = decode_valid;
                    end
                    7'b1100000, 7'b1100001: begin // FCVT.W[U].S/D
                        decode_valid = (rs2 == 5'd0) || (rs2 == 5'd1);
                        writes_integer_rd = decode_valid;
                    end
                    7'b1101000, 7'b1101001: begin // FCVT.S/D.W[U]
                        decode_valid = (rs2 == 5'd0) || (rs2 == 5'd1);
                        writes_fp_rd = decode_valid;
                    end
                    7'b0100000: begin // FCVT.S.D
                        decode_valid = (rs2 == 5'd1);
                        writes_fp_rd = decode_valid;
                    end
                    7'b0100001: begin // FCVT.D.S
                        decode_valid = (rs2 == 5'd0);
                        writes_fp_rd = decode_valid;
                    end
                    7'b1110000: begin // FMV.X.W / FCLASS.S
                        decode_valid = (rs2 == 5'd0) &&
                                       ((funct3 == 3'b000) ||
                                        (funct3 == 3'b001));
                        writes_integer_rd = decode_valid;
                    end
                    7'b1110001: begin // FCLASS.D (FMV.X.D es RV64-only)
                        decode_valid = (rs2 == 5'd0) &&
                                       (funct3 == 3'b001);
                        writes_integer_rd = decode_valid;
                    end
                    7'b1111000: begin // FMV.W.X
                        decode_valid = (rs2 == 5'd0) &&
                                       (funct3 == 3'b000);
                        writes_fp_rd = decode_valid;
                    end
                    7'b1111001: begin // FMV.D.X
                        decode_valid = (rs2 == 5'd0) &&
                                       (funct3 == 3'b000);
                        writes_fp_rd = decode_valid;
                    end
                    default: decode_valid = 1'b0;
                endcase
            end
            7'b0101111: begin // RV32A atomics; funct fields select the operation.
                instruction_class = CLASS_ATOMIC;
                decode_valid = (funct3 == 3'b010) &&
                    ((instruction[31:27] == 5'b00010 && rs2 == 5'd0) ||
                     (instruction[31:27] == 5'b00011) ||
                     (instruction[31:27] == 5'b00001) ||
                     (instruction[31:27] == 5'b00000) ||
                     (instruction[31:27] == 5'b00100) ||
                     (instruction[31:27] == 5'b01100) ||
                     (instruction[31:27] == 5'b01000) ||
                     (instruction[31:27] == 5'b10000) ||
                     (instruction[31:27] == 5'b10100) ||
                     (instruction[31:27] == 5'b11000) ||
                     (instruction[31:27] == 5'b11100));
                writes_integer_rd = decode_valid;
                reads_memory = decode_valid;
                writes_memory = decode_valid &&
                                (instruction[31:27] != 5'b00010);
            end
            7'b0001111: begin // FENCE y FENCE.I (Zifencei).
                instruction_class = CLASS_SYSTEM;
                if (funct3 == 3'b000) begin
                    decode_valid = (rd == 5'd0) && (rs1 == 5'd0);
                end else if (funct3 == 3'b001) begin
                    decode_valid = (instruction[31:20] == 12'b0) &&
                                   (rs1 == 5'd0) && (rd == 5'd0);
                end
            end
            7'b1110011: begin // ECALL, EBREAK y CSR Zicsr.
                instruction_class = CLASS_SYSTEM;
                if (funct3 == 3'b000) begin
                    decode_valid = (instruction == 32'h0000_0073) ||
                                   (instruction == 32'h0010_0073) ||
                                   (instruction == 32'h3020_0073);
                end else begin
                    decode_valid = (funct3 == 3'b001) ||
                                   (funct3 == 3'b010) ||
                                   (funct3 == 3'b011) ||
                                   (funct3 == 3'b101) ||
                                   (funct3 == 3'b110) ||
                                   (funct3 == 3'b111);
                    writes_integer_rd = decode_valid;
                end
            end
            default: decode_valid = 1'b0;
        endcase

        // Nunca exponer efectos laterales para una codificacion ilegal.
        if (!decode_valid) begin
            instruction_class = CLASS_NONE;
            writes_integer_rd = 1'b0;
            writes_fp_rd = 1'b0;
            reads_memory = 1'b0;
            writes_memory = 1'b0;
            alu_control = 5'b0;
            immediate = 32'b0;
        end
    end

endmodule
