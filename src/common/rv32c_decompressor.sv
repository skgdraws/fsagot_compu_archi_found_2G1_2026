// Expande instrucciones C de RV32GC a instrucciones base de 32 bits.
// Las instrucciones C reservadas se marcan illegal. Los HINT definidos por la
// ISA se convierten en NOP, que conserva su semantica arquitectonica.
module rv32c_decompressor (
    input  logic [31:0] instruction_in,
    output logic [31:0] instruction_out,
    output logic        is_compressed,
    output logic        illegal
);

    logic [15:0] c;
    logic [4:0] rd;
    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd_prime;
    logic [4:0] rs1_prime;
    logic [4:0] rs2_prime;
    logic [11:0] immediate_i;
    logic [11:0] immediate_s;
    logic [12:0] immediate_b;
    logic [20:0] immediate_j;
    logic [19:0] immediate_u;

    function automatic logic [31:0] encode_i(
        input logic [11:0] immediate,
        input logic [4:0] source,
        input logic [2:0] function3,
        input logic [4:0] destination,
        input logic [6:0] operation
    );
        encode_i = {immediate, source, function3, destination, operation};
    endfunction

    function automatic logic [31:0] encode_s(
        input logic [11:0] immediate,
        input logic [4:0] source2,
        input logic [4:0] source1,
        input logic [2:0] function3,
        input logic [6:0] operation
    );
        encode_s = {immediate[11:5], source2, source1, function3,
                    immediate[4:0], operation};
    endfunction

    function automatic logic [31:0] encode_r(
        input logic [6:0] function7,
        input logic [4:0] source2,
        input logic [4:0] source1,
        input logic [2:0] function3,
        input logic [4:0] destination,
        input logic [6:0] operation
    );
        encode_r = {function7, source2, source1, function3,
                    destination, operation};
    endfunction

    function automatic logic [31:0] encode_b(
        input logic [12:0] immediate,
        input logic [4:0] source2,
        input logic [4:0] source1,
        input logic [2:0] function3
    );
        encode_b = {immediate[12], immediate[10:5], source2, source1,
                    function3, immediate[4:1], immediate[11], 7'b1100011};
    endfunction

    function automatic logic [31:0] encode_j(
        input logic [20:0] immediate,
        input logic [4:0] destination
    );
        encode_j = {immediate[20], immediate[10:1], immediate[11],
                    immediate[19:12], destination, 7'b1101111};
    endfunction

    always_comb begin
        c = instruction_in[15:0];
        rd = c[11:7];
        rs1 = c[11:7];
        rs2 = c[6:2];
        rd_prime = {2'b01, c[4:2]};
        rs1_prime = {2'b01, c[9:7]};
        rs2_prime = {2'b01, c[4:2]};

        instruction_out = 32'h0000_0013;
        is_compressed = (c[1:0] != 2'b11);
        illegal = 1'b0;

        immediate_i = 12'b0;
        immediate_s = 12'b0;
        immediate_b = 13'b0;
        immediate_j = 21'b0;
        immediate_u = 20'b0;

        if (!is_compressed) begin
            // RV32GC contiene solo istruzioni standard di 16 o 32 bits.
            if (instruction_in[4:2] == 3'b111) begin
                illegal = 1'b1;
                instruction_out = 32'b0;
            end else begin
                instruction_out = instruction_in;
            end
        end else begin
            case (c[1:0])
                2'b00: begin
                    case (c[15:13])
                        3'b000: begin // C.ADDI4SPN
                            immediate_i = {2'b00, c[10:7], c[12:11],
                                           c[5], c[6], 2'b00};
                            if (immediate_i == 12'b0)
                                illegal = 1'b1;
                            else
                                instruction_out = encode_i(
                                    immediate_i, 5'd2, 3'b000,
                                    rd_prime, 7'b0010011);
                        end
                        3'b001: begin // C.FLD
                            immediate_i = {4'b0, c[6:5], c[12:10], 3'b000};
                            instruction_out = encode_i(
                                immediate_i, rs1_prime, 3'b011,
                                rd_prime, 7'b0000111);
                        end
                        3'b010: begin // C.LW
                            immediate_i = {5'b0, c[5], c[12:10],
                                           c[6], 2'b00};
                            instruction_out = encode_i(
                                immediate_i, rs1_prime, 3'b010,
                                rd_prime, 7'b0000011);
                        end
                        3'b011: begin // C.FLW (RV32F)
                            immediate_i = {5'b0, c[5], c[12:10],
                                           c[6], 2'b00};
                            instruction_out = encode_i(
                                immediate_i, rs1_prime, 3'b010,
                                rd_prime, 7'b0000111);
                        end
                        3'b100: illegal = 1'b1;
                        3'b101: begin // C.FSD
                            immediate_s = {4'b0, c[6:5], c[12:10],
                                           3'b000};
                            instruction_out = encode_s(
                                immediate_s, rs2_prime, rs1_prime,
                                3'b011, 7'b0100111);
                        end
                        3'b110: begin // C.SW
                            immediate_s = {5'b0, c[5], c[12:10],
                                           c[6], 2'b00};
                            instruction_out = encode_s(
                                immediate_s, rs2_prime, rs1_prime,
                                3'b010, 7'b0100011);
                        end
                        3'b111: begin // C.FSW (RV32F)
                            immediate_s = {5'b0, c[5], c[12:10],
                                           c[6], 2'b00};
                            instruction_out = encode_s(
                                immediate_s, rs2_prime, rs1_prime,
                                3'b010, 7'b0100111);
                        end
                    endcase
                end

                2'b01: begin
                    case (c[15:13])
                        3'b000: begin // C.ADDI / C.NOP / HINT
                            immediate_i = {{6{c[12]}}, c[12], c[6:2]};
                            instruction_out = encode_i(
                                immediate_i, rs1, 3'b000, rd, 7'b0010011);
                        end
                        3'b001: begin // C.JAL (RV32)
                            immediate_j = {{9{c[12]}}, c[12], c[8],
                                           c[10:9], c[6], c[7], c[2],
                                           c[11], c[5:3], 1'b0};
                            instruction_out = encode_j(immediate_j, 5'd1);
                        end
                        3'b010: begin // C.LI
                            immediate_i = {{6{c[12]}}, c[12], c[6:2]};
                            instruction_out = encode_i(
                                immediate_i, 5'd0, 3'b000, rd, 7'b0010011);
                        end
                        3'b011: begin
                            if (rd == 5'd2) begin // C.ADDI16SP
                                immediate_i = {{2{c[12]}}, c[12], c[4:3],
                                               c[5], c[2], c[6], 4'b0000};
                                if (immediate_i == 12'b0)
                                    illegal = 1'b1;
                                else
                                    instruction_out = encode_i(
                                        immediate_i, 5'd2, 3'b000,
                                        5'd2, 7'b0010011);
                            end else begin // C.LUI / HINT
                                immediate_u = {{14{c[12]}}, c[12], c[6:2]};
                                if ((rd == 5'd0) || (immediate_u == 20'b0)) begin
                                    instruction_out = 32'h0000_0013;
                                end else begin
                                    instruction_out = {immediate_u, rd, 7'b0110111};
                                end
                            end
                        end
                        3'b100: begin
                            case (c[11:10])
                                2'b00: begin // C.SRLI
                                    if (c[12])
                                        illegal = 1'b1;
                                    else begin
                                        immediate_i = {7'b0, c[6:2]};
                                        instruction_out = encode_i(
                                            immediate_i, rs1_prime, 3'b101,
                                            rs1_prime, 7'b0010011);
                                    end
                                end
                                2'b01: begin // C.SRAI
                                    if (c[12])
                                        illegal = 1'b1;
                                    else begin
                                        immediate_i = {7'b0100000, c[6:2]};
                                        instruction_out = encode_i(
                                            immediate_i, rs1_prime, 3'b101,
                                            rs1_prime, 7'b0010011);
                                    end
                                end
                                2'b10: begin // C.ANDI
                                    immediate_i = {{6{c[12]}}, c[12], c[6:2]};
                                    instruction_out = encode_i(
                                        immediate_i, rs1_prime, 3'b111,
                                        rs1_prime, 7'b0010011);
                                end
                                2'b11: begin // C.SUB/XOR/OR/AND
                                    if (c[12]) begin
                                        illegal = 1'b1;
                                    end else begin
                                        case (c[6:5])
                                            2'b00: instruction_out = encode_r(
                                                7'b0100000, rs2_prime, rs1_prime,
                                                3'b000, rs1_prime, 7'b0110011);
                                            2'b01: instruction_out = encode_r(
                                                7'b0000000, rs2_prime, rs1_prime,
                                                3'b100, rs1_prime, 7'b0110011);
                                            2'b10: instruction_out = encode_r(
                                                7'b0000000, rs2_prime, rs1_prime,
                                                3'b110, rs1_prime, 7'b0110011);
                                            2'b11: instruction_out = encode_r(
                                                7'b0000000, rs2_prime, rs1_prime,
                                                3'b111, rs1_prime, 7'b0110011);
                                        endcase
                                    end
                                end
                            endcase
                        end
                        3'b101: begin // C.J
                            immediate_j = {{9{c[12]}}, c[12], c[8],
                                           c[10:9], c[6], c[7], c[2],
                                           c[11], c[5:3], 1'b0};
                            instruction_out = encode_j(immediate_j, 5'd0);
                        end
                        3'b110, 3'b111: begin // C.BEQZ / C.BNEZ
                            immediate_b = {{4{c[12]}}, c[12], c[6:5],
                                           c[2], c[11:10], c[4:3], 1'b0};
                            instruction_out = encode_b(
                                immediate_b, 5'd0, rs1_prime,
                                (c[15:13] == 3'b110) ? 3'b000 : 3'b001);
                        end
                    endcase
                end

                2'b10: begin
                    case (c[15:13])
                        3'b000: begin // C.SLLI / HINT
                            if (c[12])
                                illegal = 1'b1;
                            else begin
                                immediate_i = {7'b0, c[6:2]};
                                instruction_out = encode_i(
                                    immediate_i, rs1, 3'b001, rd, 7'b0010011);
                            end
                        end
                        3'b001: begin // C.FLDSP
                            immediate_i = {3'b0, c[12], c[6:5],
                                           c[4:2], 3'b000};
                            instruction_out = encode_i(
                                immediate_i, 5'd2, 3'b011, rd, 7'b0000111);
                        end
                        3'b010: begin // C.LWSP
                            immediate_i = {4'b0, c[3:2], c[12],
                                           c[6:4], 2'b00};
                            if (rd == 5'd0)
                                illegal = 1'b1;
                            else
                                instruction_out = encode_i(
                                    immediate_i, 5'd2, 3'b010,
                                    rd, 7'b0000011);
                        end
                        3'b011: begin // C.FLWSP
                            immediate_i = {4'b0, c[3:2], c[12],
                                           c[6:4], 2'b00};
                            instruction_out = encode_i(
                                immediate_i, 5'd2, 3'b010, rd, 7'b0000111);
                        end
                        3'b100: begin
                            if (!c[12]) begin
                                if (rs2 == 5'd0) begin // C.JR
                                    if (rs1 == 5'd0)
                                        illegal = 1'b1;
                                    else
                                        instruction_out = encode_i(
                                            12'b0, rs1, 3'b000,
                                            5'd0, 7'b1100111);
                                end else begin // C.MV / HINT
                                    instruction_out = encode_r(
                                        7'b0, rs2, 5'd0, 3'b000,
                                        rd, 7'b0110011);
                                end
                            end else if (rs2 == 5'd0) begin
                                if (rs1 == 5'd0) begin // C.EBREAK
                                    instruction_out = 32'h0010_0073;
                                end else begin // C.JALR
                                    instruction_out = encode_i(
                                        12'b0, rs1, 3'b000,
                                        5'd1, 7'b1100111);
                                end
                            end else begin // C.ADD / HINT
                                instruction_out = encode_r(
                                    7'b0, rs2, rs1, 3'b000,
                                    rd, 7'b0110011);
                            end
                        end
                        3'b101: begin // C.FSDSP
                            immediate_s = {3'b0, c[12:10], c[9:7], 3'b000};
                            instruction_out = encode_s(
                                immediate_s, rs2, 5'd2,
                                3'b011, 7'b0100111);
                        end
                        3'b110: begin // C.SWSP
                            immediate_s = {4'b0, c[8:7], c[12:9], 2'b00};
                            instruction_out = encode_s(
                                immediate_s, rs2, 5'd2,
                                3'b010, 7'b0100011);
                        end
                        3'b111: begin // C.FSWSP
                            immediate_s = {4'b0, c[8:7], c[12:9], 2'b00};
                            instruction_out = encode_s(
                                immediate_s, rs2, 5'd2,
                                3'b010, 7'b0100111);
                        end
                    endcase
                end
            endcase
        end

        if (illegal)
            instruction_out = 32'b0;
    end

endmodule
