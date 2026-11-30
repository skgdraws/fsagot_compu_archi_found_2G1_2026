module tb_rv32_multicycle_core #(
    parameter IMEM_INIT_FILE = "src/multiciclo/rv32_core_test.hex"
);

    logic clk = 1'b0;
    logic reset;
    logic halted, trap;
    logic [31:0] trap_pc, pc_debug;
    logic [63:0] retired_count;

    always #5 clk = ~clk;

    rv32_multicycle_core #(
        .IMEM_BYTES(256),
        .DMEM_BYTES(256),
        .IMEM_INIT_FILE(IMEM_INIT_FILE),
        .IMEM_INIT_FORMAT("HEX")
    ) dut (.*);

    initial begin
        reset = 1'b1;
        repeat (2) @(posedge clk);
        #1 reset = 1'b0;

        wait (halted);
        #1;

        if (!trap || trap_pc != 32'd110)
            $fatal(1, "Se esperaba EBREAK en PC 110; trap=%b trap_pc=%h",
                   trap, trap_pc);
        if (dut.integer_registers.registers[1] !== 32'd5 ||
            dut.integer_registers.registers[2] !== 32'd7 ||
            dut.integer_registers.registers[3] !== 32'd0 ||
            dut.integer_registers.registers[4] !== 32'd5)
            $fatal(1, "Resultado incorrecto en aritmetica/load-store/LR.W");
        if (dut.integer_registers.registers[5] !== 32'd0)
            $fatal(1, "El branch no salto la instruccion esperada");
        if (dut.integer_registers.registers[8] !== 32'd5)
            $fatal(1, "C.LI/C.ADDI no se ejecutaron correctamente");
        if (dut.integer_registers.registers[9] !== 32'd35)
            $fatal(1, "MUL no se ejecuto correctamente");
        if (dut.integer_registers.registers[4] !== 32'd5 ||
            dut.integer_registers.registers[5] !== 32'd0 ||
            dut.integer_registers.registers[6] !== 32'd7 ||
            dut.integer_registers.registers[7] !== 32'd12 ||
            dut.integer_registers.registers[13] !== 32'd1)
            $fatal(1, "LR.W/SC.W/AMOADD.W no se ejecutaron correctamente");
        if (dut.integer_registers.registers[10] !== 32'd12 ||
            dut.integer_registers.registers[11] !== 32'd0 ||
            dut.integer_registers.registers[12] !== 32'd12 ||
            dut.integer_registers.registers[14] !== 32'd8 ||
            dut.floating_registers.registers[1] !==
                {32'hFFFF_FFFF, 32'h40A0_0000} ||
            dut.floating_registers.registers[2] !==
                {32'hFFFF_FFFF, 32'h40E0_0000} ||
            dut.floating_registers.registers[3] !==
                {32'hFFFF_FFFF, 32'h4140_0000} ||
            dut.floating_registers.registers[4] !==
                {32'hFFFF_FFFF, 32'h4140_0000} ||
            dut.floating_registers.registers[7] !==
                64'h4028_0000_0000_0000 ||
            dut.floating_registers.registers[8] !==
                64'h4028_0000_0000_0000 ||
            dut.floating_registers.registers[9] !==
                {32'hFFFF_FFFF, 32'h7F80_0000})
            $fatal(1, "FPU F/D aritmetica, conversion o load/store incorrectos");
        if (dut.csr_registers.mscratch !== 32'd12)
            $fatal(1, "CSRRW/CSRRS no actualizaron o leyeron mscratch");
        if (dut.csr_registers.fcsr[4:0] !== 5'b01000)
            $fatal(1, "FDIV.S no acumulo DZ en fflags");
        if (dut.memory.data_memory[0] !== 8'd12)
            $fatal(1, "El store no escribio el valor esperado en memoria");
        if (dut.memory.data_memory[4] !== 8'h00 ||
            dut.memory.data_memory[5] !== 8'h00 ||
            dut.memory.data_memory[6] !== 8'h40 ||
            dut.memory.data_memory[7] !== 8'h41 ||
            dut.memory.data_memory[14] !== 8'h28 ||
            dut.memory.data_memory[15] !== 8'h40)
            $fatal(1, "FSW/FSD no almacenaron los bits esperados");

        $display("Pruebas del nucleo multiciclo RV32I/M/A/C/CSR y modelo F pasaron.");
        $finish;
    end

    initial begin
        #5000;
        $fatal(1, "Timeout del nucleo multiciclo");
    end

endmodule
