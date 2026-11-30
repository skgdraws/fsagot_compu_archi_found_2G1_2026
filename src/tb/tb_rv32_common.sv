module tb_rv32_common #(
    parameter IMEM_HEX_FILE = "rv32_test.hex",
    parameter IMEM_BIN_FILE = "rv32_test.bin"
);

    logic clk = 1'b0;
    logic reset;
    logic [4:0] rs1_addr, rs2_addr, fp_rs1_addr, fp_rs2_addr, fp_rs3_addr;
    logic [31:0] rs1_data, rs2_data, rd_data;
    logic [4:0] rd_addr;
    logic rd_write_enable;
    logic [63:0] fp_rs1_data, fp_rs2_data, fp_rs3_data, fp_rd_data;
    logic fp_rd_write_enable;
    logic [4:0] fp_rd_addr;
    logic [31:0] instruction_address, instruction_hex, instruction_bin;
    logic [31:0] data_address;
    logic [63:0] data_read_hex, data_read_bin, data_write;
    logic data_write_enable;
    logic [7:0] data_write_strobe;

    always #5 clk = ~clk;

    rv32_register_file integer_registers (
        .clk(clk), .reset(reset),
        .rs1_addr(rs1_addr), .rs2_addr(rs2_addr),
        .rs1_data(rs1_data), .rs2_data(rs2_data),
        .rd_write_enable(rd_write_enable), .rd_addr(rd_addr), .rd_data(rd_data)
    );

    rv32_fp_register_file floating_registers (
        .clk(clk), .reset(reset),
        .rs1_addr(fp_rs1_addr), .rs2_addr(fp_rs2_addr), .rs3_addr(fp_rs3_addr),
        .rs1_data(fp_rs1_data), .rs2_data(fp_rs2_data), .rs3_data(fp_rs3_data),
        .rd_write_enable(fp_rd_write_enable), .rd_addr(fp_rd_addr), .rd_data(fp_rd_data)
    );

    rv32_memory #(
        .IMEM_BYTES(256), .DMEM_BYTES(256),
        .IMEM_INIT_FILE(IMEM_HEX_FILE), .IMEM_INIT_FORMAT("HEX")
    ) hex_memory (
        .clk(clk), .instruction_address(instruction_address),
        .instruction_data(instruction_hex), .data_address(data_address),
        .data_read(data_read_hex), .data_write_enable(data_write_enable),
        .data_write_strobe(data_write_strobe), .data_write(data_write)
    );

    rv32_memory #(
        .IMEM_BYTES(256), .DMEM_BYTES(256),
        .IMEM_INIT_FILE(IMEM_BIN_FILE), .IMEM_INIT_FORMAT("BIN")
    ) bin_memory (
        .clk(clk), .instruction_address(instruction_address),
        .instruction_data(instruction_bin), .data_address(data_address),
        .data_read(data_read_bin), .data_write_enable(data_write_enable),
        .data_write_strobe(data_write_strobe), .data_write(data_write)
    );

    initial begin
        reset = 1'b1;
        rd_write_enable = 1'b0;
        fp_rd_write_enable = 1'b0;
        rs1_addr = 5'd0;
        rs2_addr = 5'd0;
        fp_rs1_addr = 5'd0;
        fp_rs2_addr = 5'd0;
        fp_rs3_addr = 5'd0;
        rd_addr = 5'd0;
        fp_rd_addr = 5'd0;
        rd_data = 32'b0;
        fp_rd_data = 64'b0;
        instruction_address = 32'b0;
        data_address = 32'h10;
        data_write_enable = 1'b0;
        data_write_strobe = 8'b0;
        data_write = 64'b0;

        @(posedge clk);
        #1 reset = 1'b0;

        // Comprueba escritura/lectura y la inmutabilidad de x0.
        rd_write_enable = 1'b1;
        rd_addr = 5'd5;
        rd_data = 32'h1234_5678;
        @(posedge clk);
        #1;
        rs1_addr = 5'd5;
        #1;
        if (rs1_data !== 32'h1234_5678)
            $fatal(1, "Error de lectura/escritura del banco entero");
        rd_addr = 5'd0;
        rd_data = 32'hFFFF_FFFF;
        @(posedge clk);
        #1;
        rs1_addr = 5'd0;
        #1;
        if (rs1_data !== 32'b0)
            $fatal(1, "El registro x0 debe permanecer en cero");

        fp_rd_write_enable = 1'b1;
        fp_rd_addr = 5'd3;
        fp_rd_data = 64'h0123_4567_89AB_CDEF;
        @(posedge clk);
        #1;
        fp_rs2_addr = 5'd3;
        #1;
        if (fp_rs2_data !== 64'h0123_4567_89AB_CDEF)
            $fatal(1, "Error de lectura/escritura del banco FP");

        // Ambas imagenes deben generar los mismos bytes de instrucciones.
        instruction_address = 32'd0;
        #1;
        if (instruction_hex !== 32'h02A0_0513 ||
            instruction_bin !== 32'h02A0_0513)
            $fatal(1, "Error al cargar imagen HEX/BIN: HEX=%h BIN=%h",
                   instruction_hex, instruction_bin);
        instruction_address = 32'd2;
        #1;
        if (instruction_hex !== 32'h0001_02A0 ||
            instruction_bin !== 32'h0001_02A0)
            $fatal(1, "Error en fetch desalineado para instrucciones C");

        data_write = 64'h1122_3344_5566_7788;
        data_write_strobe = 8'hFF;
        data_write_enable = 1'b1;
        @(posedge clk);
        #1 data_write_enable = 1'b0;
        if (data_read_hex !== 64'h1122_3344_5566_7788 ||
            data_read_bin !== 64'h1122_3344_5566_7788)
            $fatal(1, "Error de escritura/lectura de memoria de datos");

        $display("Pruebas de registros y memorias BIN/HEX pasaron.");
        $finish;
    end

endmodule
