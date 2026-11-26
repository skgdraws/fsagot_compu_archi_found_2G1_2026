module tb_rv32_atomic_alu;

    logic [4:0] funct5;
    logic [31:0] memory_value, source_value, result;
    logic supported;

    rv32_atomic_alu dut (.*);

    task automatic check_amo(
        input logic [4:0] operation,
        input logic [31:0] initial_value,
        input logic [31:0] operand,
        input logic [31:0] expected
    );
        begin
            funct5 = operation;
            memory_value = initial_value;
            source_value = operand;
            #1;
            if (!supported || result !== expected)
                $fatal(1, "AMO funct5=%b esperado=%h obtenido=%h",
                       operation, expected, result);
        end
    endtask

    initial begin
        check_amo(5'b00000, 32'd7, 32'd5, 32'd12);
        check_amo(5'b00001, 32'd7, 32'd5, 32'd5);
        check_amo(5'b00100, 32'hFF00, 32'h0FF0, 32'hF0F0);
        check_amo(5'b01100, 32'hFF00, 32'h0FF0, 32'h0F00);
        check_amo(5'b01000, 32'hFF00, 32'h0FF0, 32'hFFF0);
        check_amo(5'b10000, 32'hFFFF_FFFF, 32'd1, 32'hFFFF_FFFF);
        check_amo(5'b10100, 32'hFFFF_FFFF, 32'd1, 32'd1);
        check_amo(5'b11000, 32'hFFFF_FFFF, 32'd1, 32'd1);
        check_amo(5'b11100, 32'hFFFF_FFFF, 32'd1, 32'hFFFF_FFFF);

        funct5 = 5'b00101;
        memory_value = 32'd0;
        source_value = 32'd1;
        #1;
        if (supported)
            $fatal(1, "Se acepto una operacion atomica reservada");

        $display("Pruebas del datapath atomico RV32A pasaron.");
        $finish;
    end

endmodule
