module tb_rv32_csr_file;

    logic clk = 1'b0;
    logic reset;
    logic [31:0] instruction;
    logic [31:0] source_value;
    logic [63:0] retired_count;
    logic write_enable;
    logic [31:0] read_value;
    logic address_valid;
    logic write_requested;
    logic write_illegal;
    logic [2:0] frm;

    always #5 clk = ~clk;

    rv32_csr_file dut (.*);

    task automatic csr_instruction(
        input logic [11:0] address,
        input logic [4:0] source_register,
        input logic [2:0] operation,
        input logic [4:0] destination
    );
        instruction = {address, source_register, operation, destination, 7'b1110011};
        #1;
    endtask

    initial begin
        reset = 1'b1;
        instruction = 32'b0;
        source_value = 32'b0;
        retired_count = 64'd12;
        write_enable = 1'b0;
        repeat (2) @(posedge clk);
        #1 reset = 1'b0;

        // CSRRW mscratch, x1, reads old value then commits the new one.
        source_value = 32'h1234_5678;
        csr_instruction(12'h340, 5'd1, 3'b001, 5'd5);
        if (!address_valid || !write_requested || read_value != 32'b0)
            $fatal(1, "Error de lectura/validacion CSR mscratch");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        source_value = 32'b0; // x0 is supplied as zero by the integer bank.
        csr_instruction(12'h340, 5'd0, 3'b010, 5'd6);
        if (read_value != 32'h1234_5678 || write_requested)
            $fatal(1, "Error leyendo mscratch o CSRRS con x0");

        // CSRRSI frm, zimm=3.
        csr_instruction(12'h002, 5'd3, 3'b110, 5'd0);
        if (!address_valid || !write_requested || read_value != 0)
            $fatal(1, "Error preparando CSRRSI frm");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        if (frm != 3'd3)
            $fatal(1, "frm no recibio el valor escrito");

        // MISA y cycle son validos de solo lectura; CSR desconocido es ilegal.
        csr_instruction(12'h301, 5'd1, 3'b001, 5'd2);
        if (!address_valid || write_requested || !write_illegal ||
            read_value != 32'h4000_112D)
            $fatal(1, "Error de MISA/read-only");
        source_value = 32'd1;
        csr_instruction(12'h301, 5'd1, 3'b010, 5'd2);
        if (!address_valid || write_requested || !write_illegal)
            $fatal(1, "CSRRS intento modificar un CSR de solo lectura");
        csr_instruction(12'h777, 5'd0, 3'b010, 5'd1);
        if (address_valid || write_requested || write_illegal)
            $fatal(1, "Se acepto una direccion CSR no implementada");

        $display("Pruebas del banco CSR pasaron.");
        $finish;
    end

endmodule
