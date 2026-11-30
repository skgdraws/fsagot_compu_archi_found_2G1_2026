module tb_alu;

    logic [31:0] a;
    logic [31:0] b;
    logic [4:0] alu_control;
    logic [31:0] result;
    logic zero;

    alu dut (
        .a(a),
        .b(b),
        .alu_control(alu_control),
        .result(result),
        .zero(zero)
    );

    // Comprueba resultado y bandera zero para cada operacion.
    task automatic check_operation(
        input logic [4:0] control,
        input logic [31:0] operand_a,
        input logic [31:0] operand_b,
        input logic [31:0] expected
    );
        begin
            alu_control = control;
            a = operand_a;
            b = operand_b;
            #1;

            if (result !== expected || zero !== (expected == 32'b0)) begin
                $error(
                    "control=%h a=%h b=%h: esperado=%h zero=%b, obtenido=%h zero=%b",
                    control, operand_a, operand_b, expected,
                    (expected == 32'b0), result, zero
                );
                $fatal(1);
            end
        end
    endtask

    initial begin
        // Operaciones enteras RV32I.
        check_operation(5'h00, 32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0000);
        check_operation(5'h01, 32'h0000_0003, 32'h0000_0005, 32'hFFFF_FFFE);
        check_operation(5'h02, 32'h0000_0001, 32'h0000_0004, 32'h0000_0010);
        check_operation(5'h03, 32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0001);
        check_operation(5'h04, 32'hFFFF_FFFF, 32'h0000_0001, 32'h0000_0000);
        check_operation(5'h05, 32'hAAAA_5555, 32'hFFFF_0000, 32'h5555_5555);
        check_operation(5'h06, 32'h8000_0000, 32'h0000_0004, 32'h0800_0000);
        check_operation(5'h07, 32'hFFFF_FFF8, 32'h0000_0001, 32'hFFFF_FFFC);
        check_operation(5'h08, 32'hA5A5_5A5A, 32'h0000_FFFF, 32'hA5A5_FFFF);
        check_operation(5'h09, 32'hA5A5_5A5A, 32'hFFFF_0000, 32'hA5A5_0000);

        // Operaciones de multiplicacion RV32M.
        check_operation(5'h0A, 32'hFFFF_FFFF, 32'h0000_0002, 32'hFFFF_FFFE);
        check_operation(5'h0B, 32'hFFFF_FFFE, 32'h0000_0003, 32'hFFFF_FFFF);
        check_operation(5'h0C, 32'hFFFF_FFFE, 32'h0000_0003, 32'hFFFF_FFFF);
        check_operation(5'h0B, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'h0000_0000);
        check_operation(5'h0C, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'hFFFF_FFFF);
        check_operation(5'h0D, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'hFFFF_FFFE);

        // Division y resto signed/unsigned, incluidos casos limite RISC-V.
        check_operation(5'h0E, 32'hFFFF_FFF9, 32'h0000_0002, 32'hFFFF_FFFD);
        check_operation(5'h0F, 32'hFFFF_FFFF, 32'h0000_0002, 32'h7FFF_FFFF);
        check_operation(5'h10, 32'hFFFF_FFF9, 32'h0000_0002, 32'hFFFF_FFFF);
        check_operation(5'h11, 32'hFFFF_FFFF, 32'h0000_0002, 32'h0000_0001);
        check_operation(5'h0E, 32'h1234_5678, 32'h0000_0000, 32'hFFFF_FFFF);
        check_operation(5'h0F, 32'h1234_5678, 32'h0000_0000, 32'hFFFF_FFFF);
        check_operation(5'h10, 32'h1234_5678, 32'h0000_0000, 32'h1234_5678);
        check_operation(5'h11, 32'h1234_5678, 32'h0000_0000, 32'h1234_5678);
        check_operation(5'h0E, 32'h8000_0000, 32'hFFFF_FFFF, 32'h8000_0000);
        check_operation(5'h10, 32'h8000_0000, 32'hFFFF_FFFF, 32'h0000_0000);

        // Paso de inmediato usado, por ejemplo, por LUI.
        check_operation(5'h12, 32'h0000_0000, 32'h1234_5000, 32'h1234_5000);

        // Un codigo interno no utilizado devuelve cero.
        check_operation(5'h1F, 32'hFFFF_FFFF, 32'hFFFF_FFFF, 32'h0000_0000);

        $display("Todas las pruebas RV32I/RV32M de la ALU pasaron.");
        $finish;
    end

endmodule
