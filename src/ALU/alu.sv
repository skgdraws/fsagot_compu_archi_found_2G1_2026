// ALU entera de 32 bits para las operaciones RV32I y RV32M.
// alu_control es un codigo interno del procesador, no el opcode RISC-V.
// Operaciones RV32I:
// 00 ADD, 01 SUB, 02 SLL, 03 SLT, 04 SLTU,
// 05 XOR, 06 SRL, 07 SRA, 08 OR, 09 AND.
// Operaciones RV32M:
// 0A MUL, 0B MULH, 0C MULHSU, 0D MULHU,
// 0E DIV, 0F DIVU, 10 REM, 11 REMU.
// 12 PASS_B: entrega el segundo operando (por ejemplo, para LUI).
//
// RV32GC tambien requiere decodificacion de instrucciones C y unidades
// independientes para punto flotante (F/D), CSR y fence.i.
module alu (
    input  logic [31:0] a,
    input  logic [31:0] b,
    input  logic [4:0]  alu_control,
    output logic [31:0] result,
    output logic        zero
);

    logic signed [32:0] multiplicand_a;
    logic signed [32:0] multiplicand_b;
    logic signed [65:0] product;

    always_comb begin
        // Extender a 33 bits permite compartir el multiplicador entre MULH*.
        multiplicand_a = (alu_control == 5'h0B || alu_control == 5'h0C)
                       ? $signed({a[31], a}) : $signed({1'b0, a});
        multiplicand_b = (alu_control == 5'h0B)
                       ? $signed({b[31], b}) : $signed({1'b0, b});
        product = multiplicand_a * multiplicand_b;

        result = 32'b0;

        case (alu_control)
            5'h00: result = a + b;
            5'h01: result = a - b;
            5'h02: result = a << b[4:0];
            5'h03: result = {31'b0, ($signed(a) < $signed(b))};
            5'h04: result = {31'b0, (a < b)};
            5'h05: result = a ^ b;
            5'h06: result = a >> b[4:0];
            5'h07: result = $signed(a) >>> b[4:0];
            5'h08: result = a | b;
            5'h09: result = a & b;
            5'h0A: result = product[31:0];
            5'h0B: result = product[63:32];
            5'h0C: result = product[63:32];
            5'h0D: result = product[63:32];
            5'h0E: begin
                // RISC-V define DIV por cero y el desbordamiento signed.
                if (b == 32'b0)
                    result = 32'hFFFF_FFFF;
                else if ((a == 32'h8000_0000) && (b == 32'hFFFF_FFFF))
                    result = 32'h8000_0000;
                else
                    result = $signed(a) / $signed(b);
            end
            5'h0F: begin
                if (b == 32'b0)
                    result = 32'hFFFF_FFFF;
                else
                    result = a / b;
            end
            5'h10: begin
                if (b == 32'b0)
                    result = a;
                else if ((a == 32'h8000_0000) && (b == 32'hFFFF_FFFF))
                    result = 32'b0;
                else
                    result = $signed(a) % $signed(b);
            end
            5'h11: begin
                if (b == 32'b0)
                    result = a;
                else
                    result = a % b;
            end
            5'h12: result = b;
            default: result = 32'b0;
        endcase
    end

    // Util para detectar resultado cero, por ejemplo tras una resta BEQ/BNE.
    assign zero = (result == 32'b0);

endmodule
