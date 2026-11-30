module tb_rv32_multicycle_trap;

    logic clk = 1'b0;
    logic reset = 1'b1;
    logic halted, trap;
    logic [31:0] trap_pc, pc_debug;
    logic [63:0] retired_count;

    always #5 clk = ~clk;

    rv32_multicycle_core #(
        .IMEM_BYTES(256),
        .DMEM_BYTES(256),
        .RESET_PC(32'b0)
    ) dut (.*);

    task automatic write_instruction(
        input integer address,
        input logic [31:0] instruction
    );
        begin
            dut.memory.instruction_memory[address] = instruction[7:0];
            dut.memory.instruction_memory[address + 1] = instruction[15:8];
            dut.memory.instruction_memory[address + 2] = instruction[23:16];
            dut.memory.instruction_memory[address + 3] = instruction[31:24];
        end
    endtask

    task automatic start_test;
        begin
            reset = 1'b1;
            repeat (2) @(posedge clk);
            #1;
            reset = 1'b0;
            fork
                begin
                    wait (halted);
                end
                begin
                    repeat (100) @(posedge clk);
                    $fatal(1, "Timeout: pc=%h state=%0d ir=%h mtvec=%h cause=%h",
                           pc_debug, dut.state, dut.instruction_register,
                           dut.csr_registers.mtvec, dut.csr_registers.mcause);
                end
            join_any
            disable fork;
            #1;
        end
    endtask

    initial begin
        #1;

        // ECALL handler checks trap state, advances mepc, then returns.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'h0080_0113);   // addi x2,x0,8
        write_instruction(12, 32'h3001_1073);  // csrrw x0,mstatus,x2
        write_instruction(16, 32'h0000_0073);  // ecall
        write_instruction(20, 32'h02A0_0313);  // addi x6,x0,42
        write_instruction(24, 32'h0010_0073);  // ebreak
        write_instruction(64, 32'h3420_2273);  // csrrs x4,mcause,x0
        write_instruction(68, 32'h3410_22F3);  // csrrs x5,mepc,x0
        write_instruction(72, 32'h3000_23F3);  // csrrs x7,mstatus,x0
        write_instruction(76, 32'h0140_0193);  // addi x3,x0,20
        write_instruction(80, 32'h3411_9073);  // csrrw x0,mepc,x3
        write_instruction(84, 32'h3020_0073);  // mret
        start_test();
        if (!trap || trap_pc != 32'd24 ||
            dut.integer_registers.registers[4] != 32'd11 ||
            dut.integer_registers.registers[5] != 32'd16 ||
            dut.integer_registers.registers[6] != 32'd42 ||
            dut.integer_registers.registers[7][7] != 1'b1 ||
            dut.integer_registers.registers[7][3] != 1'b0 ||
            dut.integer_registers.registers[7][12:11] != 2'b11 ||
            dut.csr_registers.mstatus[3] != 1'b1 ||
            dut.csr_registers.mstatus[7] != 1'b1 ||
            dut.csr_registers.mstatus[12:11] != 2'b00)
            $fatal(1, "ECALL/MRET no guardo/restauro el contexto esperado");

        // Illegal instruction traps with its encoding in mtval.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'hFFFF_FFFF);
        write_instruction(64, 32'h0010_0073);
        start_test();
        if (!trap || trap_pc != 32'd64 ||
            dut.csr_registers.mepc != 32'd8 ||
            dut.csr_registers.mcause != 32'd2 ||
            dut.csr_registers.mtval != 32'hFFFF_FFFF)
            $fatal(1, "Trap ilegal: trap=%b pc=%h mepc=%h cause=%h mtval=%h value=%h ir=%h",
                   trap, trap_pc, dut.csr_registers.mepc,
                   dut.csr_registers.mcause, dut.csr_registers.mtval,
                   dut.trap_value, dut.instruction_register);

        // Misaligned word load reports cause 4 and its effective address.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'h0010_2083);   // lw x1,1(x0)
        write_instruction(64, 32'h0010_0073);
        start_test();
        if (!trap || trap_pc != 32'd64 ||
            dut.csr_registers.mepc != 32'd8 ||
            dut.csr_registers.mcause != 32'd4 ||
            dut.csr_registers.mtval != 32'd1)
            $fatal(1, "Trap por carga desalineada incorrecto");

        // Misaligned store must not update any in-range bytes.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'h02A0_0093);   // addi x1,x0,42
        write_instruction(12, 32'h0E10_2EA3);  // sw x1,253(x0)
        write_instruction(64, 32'h0010_0073);
        start_test();
        if (!trap || trap_pc != 32'd64 ||
            dut.csr_registers.mepc != 32'd12 ||
            dut.csr_registers.mcause != 32'd6 ||
            dut.csr_registers.mtval != 32'd253 ||
            dut.memory.data_memory[253] != 8'b0 ||
            dut.memory.data_memory[254] != 8'b0 ||
            dut.memory.data_memory[255] != 8'b0)
            $fatal(1, "Store desalineado no preservo la memoria");

        // An out-of-range word load reports a load access fault.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'h1000_2083);   // lw x1,256(x0)
        write_instruction(64, 32'h0010_0073);
        start_test();
        if (!trap || trap_pc != 32'd64 ||
            dut.csr_registers.mepc != 32'd8 ||
            dut.csr_registers.mcause != 32'd5 ||
            dut.csr_registers.mtval != 32'd256)
            $fatal(1, "Carga fuera de rango no produjo access fault");

        // An aligned word store at the first invalid address faults.
        write_instruction(0, 32'h0400_0093);   // addi x1,x0,64
        write_instruction(4, 32'h3050_9073);   // csrrw x0,mtvec,x1
        write_instruction(8, 32'h02A0_0093);   // addi x1,x0,42
        write_instruction(12, 32'h1010_2023);  // sw x1,256(x0)
        write_instruction(64, 32'h0010_0073);
        start_test();
        if (!trap || trap_pc != 32'd64 ||
            dut.csr_registers.mepc != 32'd12 ||
            dut.csr_registers.mcause != 32'd7 ||
            dut.csr_registers.mtval != 32'd256 ||
            dut.memory.data_memory[254] != 8'b0 ||
            dut.memory.data_memory[255] != 8'b0)
            $fatal(1, "Store fuera de rango: trap=%b pc=%h mepc=%h cause=%h mtval=%h data=%h%h",
                   trap, trap_pc, dut.csr_registers.mepc,
                   dut.csr_registers.mcause, dut.csr_registers.mtval,
                   dut.memory.data_memory[255], dut.memory.data_memory[254]);

        $display("Pruebas de traps y MRET multiciclo pasaron.");
        $finish;
    end

endmodule
