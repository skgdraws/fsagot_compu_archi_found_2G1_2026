module tb_rv32_csr_file;

    logic clk = 1'b0;
    logic reset;
    logic [31:0] instruction;
    logic [31:0] source_value;
    logic [63:0] retired_count;
    logic [4:0] fp_flags;
    logic fp_flags_write_enable;
    logic write_enable;
    logic trap_enter;
    logic [31:0] trap_pc, trap_cause, trap_value;
    logic machine_return;
    logic [31:0] read_value;
    logic [31:0] trap_vector, exception_pc;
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
        fp_flags = 5'b0;
        fp_flags_write_enable = 1'b0;
        write_enable = 1'b0;
        trap_enter = 1'b0;
        trap_pc = 32'b0;
        trap_cause = 32'b0;
        trap_value = 32'b0;
        machine_return = 1'b0;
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

        // CSRRC and CSRRWI preserve the read-before-write behavior.
        source_value = 32'h78;
        csr_instruction(12'h340, 5'd2, 3'b011, 5'd7);
        if (!write_requested || read_value != 32'h1234_5678)
            $fatal(1, "CSRRC no leyo el valor previo");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        source_value = 32'b0;
        csr_instruction(12'h340, 5'd27, 3'b101, 5'd8);
        if (!write_requested || read_value != 32'h1234_5600)
            $fatal(1, "CSRRWI no implemento zimm");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        csr_instruction(12'h340, 5'd0, 3'b010, 5'd9);
        if (read_value != 32'd27 || write_requested)
            $fatal(1, "CSRRWI no escribio el valor inmediato");

        source_value = 32'h1237;
        csr_instruction(12'h305, 5'd1, 3'b001, 5'd10);
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        csr_instruction(12'h305, 5'd0, 3'b010, 5'd10);
        if (read_value != 32'h1234)
            $fatal(1, "mtvec no limpio direccion/alineacion/reserved mode");
        source_value = 32'h0103;
        csr_instruction(12'h341, 5'd1, 3'b001, 5'd10);
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        csr_instruction(12'h341, 5'd0, 3'b010, 5'd10);
        if (read_value != 32'h0102)
            $fatal(1, "mepc no aplico alineacion compatible con C");

        // CSRRSI frm, zimm=3.
        csr_instruction(12'h002, 5'd3, 3'b110, 5'd0);
        if (!address_valid || !write_requested || read_value != 0)
            $fatal(1, "Error preparando CSRRSI frm");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        if (frm != 3'd3)
            $fatal(1, "frm no recibio el valor escrito");
        csr_instruction(12'h002, 5'd1, 3'b111, 5'd0);
        if (!write_requested || read_value != 32'd3)
            $fatal(1, "CSRRCI no preparo el enmascaramiento de frm");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        if (frm != 3'd2)
            $fatal(1, "CSRRCI no limpio los bits solicitados");
        fp_flags = 5'b01001;
        fp_flags_write_enable = 1'b1;
        @(posedge clk);
        #1 fp_flags_write_enable = 1'b0;
        csr_instruction(12'h001, 5'd0, 3'b010, 5'd1);
        if (read_value[4:0] != 5'b01001)
            $fatal(1, "fflags no acumulo NV/DZ");
        fp_flags = 5'b00100;
        fp_flags_write_enable = 1'b1;
        @(posedge clk);
        #1 fp_flags_write_enable = 1'b0;
        if (dut.fcsr[4:0] != 5'b01101)
            $fatal(1, "fflags no mantuvo el OR sticky");
        csr_instruction(12'h001, 5'd8, 3'b111, 5'd0);
        if (!write_requested || read_value[4:0] != 5'b01101)
            $fatal(1, "CSRRCI no preparo la limpieza de fflags");
        write_enable = 1'b1;
        @(posedge clk);
        #1 write_enable = 1'b0;
        if (dut.fcsr[4:0] != 5'b00101)
            $fatal(1, "CSRRCI no limpio DZ en fflags");

        // MISA y cycle son validos de solo lectura; CSR desconocido es ilegal.
        csr_instruction(12'h301, 5'd1, 3'b001, 5'd2);
        if (!address_valid || write_requested || !write_illegal ||
            read_value != 32'h4000_112D)
            $fatal(1, "Error de MISA/read-only");
        source_value = 32'd1;
        csr_instruction(12'h301, 5'd1, 3'b010, 5'd2);
        if (!address_valid || write_requested || !write_illegal)
            $fatal(1, "CSRRS intento modificar un CSR de solo lectura");
        csr_instruction(12'hB02, 5'd0, 3'b010, 5'd2);
        if (!address_valid || write_requested || read_value != retired_count[31:0])
            $fatal(1, "minstret no es legible y de solo lectura");
        csr_instruction(12'h777, 5'd0, 3'b010, 5'd1);
        if (address_valid || write_requested || write_illegal)
            $fatal(1, "Se acepto una direccion CSR no implementada");

        trap_pc = 32'h123;
        trap_cause = 32'd11;
        trap_value = 32'h0BAD_C0DE;
        trap_enter = 1'b1;
        @(posedge clk);
        #1 trap_enter = 1'b0;
        csr_instruction(12'h341, 5'd0, 3'b010, 5'd1);
        if (exception_pc != 32'h122 || dut.mcause != 32'd11 ||
            dut.mtval != 32'h0BAD_C0DE || trap_vector != dut.mtvec ||
            dut.mstatus[7] != dut.mstatus[3] ||
            dut.mstatus[3] != 1'b0 || dut.mstatus[12:11] != 2'b11)
            $fatal(1, "Entrada de trap de maquina no guardo estado");
        machine_return = 1'b1;
        @(posedge clk);
        #1 machine_return = 1'b0;
        if (dut.mstatus[3] != 1'b0 || dut.mstatus[7] != 1'b1 ||
            dut.mstatus[12:11] != 2'b00)
            $fatal(1, "MRET no restauro el estado de interrupciones");

        $display("Pruebas del banco CSR pasaron.");
        $finish;
    end

endmodule
