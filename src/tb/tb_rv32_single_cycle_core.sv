module tb_rv32_single_cycle_core;

    logic clk = 1'b0;
    logic reset;
    logic halted, trap;
    logic [31:0] trap_pc, pc_debug;
    logic [63:0] retired_count;

    logic illegal_halted, illegal_trap;
    logic [31:0] illegal_trap_pc, illegal_pc;
    logic [63:0] illegal_retired;
    logic misaligned_halted, misaligned_trap;
    logic [31:0] misaligned_trap_pc, misaligned_pc;
    logic [63:0] misaligned_retired;
    logic jump_halted, jump_trap;
    logic [31:0] jump_trap_pc, jump_pc;
    logic [63:0] jump_retired;

    always #5 clk = ~clk;

    rv32_single_cycle_core #(
        .IMEM_BYTES(256),
        .DMEM_BYTES(256),
        .IMEM_INIT_FILE("src/multiciclo/rv32_core_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) dut (
        .clk(clk),
        .reset(reset),
        .halted(halted),
        .trap(trap),
        .trap_pc(trap_pc),
        .pc_debug(pc_debug),
        .retired_count(retired_count)
    );

    rv32_single_cycle_core #(
        .IMEM_BYTES(32),
        .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/uniciclo/illegal_instruction.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) illegal_core (
        .clk(clk),
        .reset(reset),
        .halted(illegal_halted),
        .trap(illegal_trap),
        .trap_pc(illegal_trap_pc),
        .pc_debug(illegal_pc),
        .retired_count(illegal_retired)
    );

    rv32_single_cycle_core #(
        .IMEM_BYTES(32),
        .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/uniciclo/misaligned_load.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) misaligned_core (
        .clk(clk),
        .reset(reset),
        .halted(misaligned_halted),
        .trap(misaligned_trap),
        .trap_pc(misaligned_trap_pc),
        .pc_debug(misaligned_pc),
        .retired_count(misaligned_retired)
    );

    rv32_single_cycle_core #(
        .IMEM_BYTES(32),
        .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/uniciclo/jump_instructions.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) jump_core (
        .clk(clk),
        .reset(reset),
        .halted(jump_halted),
        .trap(jump_trap),
        .trap_pc(jump_trap_pc),
        .pc_debug(jump_pc),
        .retired_count(jump_retired)
    );

    initial begin
        reset = 1'b1;
        repeat (2) @(posedge clk);
        #1 reset = 1'b0;

        wait (halted && illegal_halted && misaligned_halted && jump_halted);
        #1;

        if (!trap || trap_pc != 32'd110)
            $fatal(1, "Nucleo principal: se esperaba EBREAK en PC 110, pc=%h",
                   trap_pc);
        if (dut.integer_registers.registers[1] !== 32'd5 ||
            dut.integer_registers.registers[2] !== 32'd7 ||
            dut.integer_registers.registers[4] !== 32'd5 ||
            dut.integer_registers.registers[5] !== 32'd0 ||
            dut.integer_registers.registers[6] !== 32'd7 ||
            dut.integer_registers.registers[7] !== 32'd12 ||
            dut.integer_registers.registers[8] !== 32'd5 ||
            dut.integer_registers.registers[9] !== 32'd35 ||
            dut.integer_registers.registers[10] !== 32'd12 ||
            dut.integer_registers.registers[12] !== 32'd12 ||
            dut.integer_registers.registers[13] !== 32'd1 ||
            dut.integer_registers.registers[14] !== 32'd8)
            $fatal(1, "Resultados enteros, branch o CSR incorrectos");

        if (dut.floating_registers.registers[1] !==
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
            $fatal(1, "Resultados F/D o loads/stores FP incorrectos");

        if (dut.csr_registers.mscratch !== 32'd12 ||
            dut.csr_registers.fcsr[4:0] !== 5'b01000)
            $fatal(1, "CSR mscratch/fflags no se actualizaron correctamente");

        if (dut.memory.data_memory[0] !== 8'd12 ||
            dut.memory.data_memory[4] !== 8'h00 ||
            dut.memory.data_memory[5] !== 8'h00 ||
            dut.memory.data_memory[6] !== 8'h40 ||
            dut.memory.data_memory[7] !== 8'h41 ||
            dut.memory.data_memory[14] !== 8'h28 ||
            dut.memory.data_memory[15] !== 8'h40)
            $fatal(1, "Escrituras de datos o FP no llegaron a memoria");

        if (!illegal_trap || illegal_trap_pc != 32'd0 ||
            illegal_retired != 64'd0)
            $fatal(1, "La instruccion reservada no produjo trap preciso");
        if (!misaligned_trap || misaligned_trap_pc != 32'd4 ||
            misaligned_retired != 64'd1 ||
            misaligned_core.integer_registers.registers[2] !== 32'd0)
            $fatal(1, "La carga desalineada no produjo trap preciso");
        if (!jump_trap || jump_trap_pc != 32'd24 ||
            jump_core.integer_registers.registers[1] !== 32'd4 ||
            jump_core.integer_registers.registers[2] !== 32'd0 ||
            jump_core.integer_registers.registers[3] !== 32'd20 ||
            jump_core.integer_registers.registers[4] !== 32'd7 ||
            jump_core.integer_registers.registers[5] !== 32'd16)
            $fatal(1, "JAL/JALR no actualizaron PC, link y registros correctamente");

        $display("Pruebas del nucleo uniciclo RV32I/M/C/A/F/D/CSR/JAL pasaron.");
        $finish;
    end

    initial begin
        #5000;
        $fatal(1, "Timeout del nucleo uniciclo");
    end

endmodule
