`timescale 1ns/1ps

module tb_rv32_pipelined_cores;

    logic clk = 1'b0;
    logic reset;

    always #5 clk = ~clk;

    // -------------------------------------------------------------------------
    // 1. PRUEBA DE RIESGOS (hazards_test.hex): STALLS vs FORWARDING
    // -------------------------------------------------------------------------
    logic        h_stall_halted, h_stall_trap;
    logic [31:0] h_stall_trap_pc, h_stall_pc;
    logic [63:0] h_stall_retired;

    logic        h_fwd_halted, h_fwd_trap;
    logic [31:0] h_fwd_trap_pc, h_fwd_pc;
    logic [63:0] h_fwd_retired;

    integer cycles_stall, cycles_fwd;

    rv32_pipeline_stall_core #(
        .IMEM_INIT_FILE("src/tb/hazards_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) haz_stall (
        .clk(clk), .reset(reset),
        .halted(h_stall_halted), .trap(h_stall_trap), .trap_pc(h_stall_trap_pc),
        .pc_debug(h_stall_pc), .retired_count(h_stall_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    rv32_pipeline_fwd_core #(
        .IMEM_INIT_FILE("src/tb/hazards_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) haz_fwd (
        .clk(clk), .reset(reset),
        .halted(h_fwd_halted), .trap(h_fwd_trap), .trap_pc(h_fwd_trap_pc),
        .pc_debug(h_fwd_pc), .retired_count(h_fwd_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .forward_a_out(), .forward_b_out(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    // -------------------------------------------------------------------------
    // 2. SUITE COMPLETA RV32GC (rv32_core_test.hex)
    // -------------------------------------------------------------------------
    logic        full_stall_halted, full_stall_trap;
    logic [31:0] full_stall_trap_pc, full_stall_pc;
    logic [63:0] full_stall_retired;

    logic        full_fwd_halted, full_fwd_trap;
    logic [31:0] full_fwd_trap_pc, full_fwd_pc;
    logic [63:0] full_fwd_retired;

    integer full_cycles_stall, full_cycles_fwd;

    rv32_pipeline_stall_core #(
        .IMEM_BYTES(256),
        .DMEM_BYTES(256),
        .IMEM_INIT_FILE("src/tb/rv32_core_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) core_stall (
        .clk(clk), .reset(reset),
        .halted(full_stall_halted), .trap(full_stall_trap), .trap_pc(full_stall_trap_pc),
        .pc_debug(full_stall_pc), .retired_count(full_stall_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    rv32_pipeline_fwd_core #(
        .IMEM_BYTES(256),
        .DMEM_BYTES(256),
        .IMEM_INIT_FILE("src/tb/rv32_core_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) core_fwd (
        .clk(clk), .reset(reset),
        .halted(full_fwd_halted), .trap(full_fwd_trap), .trap_pc(full_fwd_trap_pc),
        .pc_debug(full_fwd_pc), .retired_count(full_fwd_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .forward_a_out(), .forward_b_out(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    // -------------------------------------------------------------------------
    // 3. TRAPS PRECISOS Y SALTOS (illegal, misaligned, jump)
    // -------------------------------------------------------------------------
    logic ill_halted, ill_trap;
    logic [31:0] ill_trap_pc, ill_pc;
    logic [63:0] ill_retired;

    logic mis_halted, mis_trap;
    logic [31:0] mis_trap_pc, mis_pc;
    logic [63:0] mis_retired;

    logic jmp_halted, jmp_trap;
    logic [31:0] jmp_trap_pc, jmp_pc;
    logic [63:0] jmp_retired;

    rv32_pipeline_fwd_core #(
        .IMEM_BYTES(32), .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/tb/illegal_instruction.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) illegal_core (
        .clk(clk), .reset(reset),
        .halted(ill_halted), .trap(ill_trap), .trap_pc(ill_trap_pc),
        .pc_debug(ill_pc), .retired_count(ill_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .forward_a_out(), .forward_b_out(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    rv32_pipeline_fwd_core #(
        .IMEM_BYTES(32), .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/tb/misaligned_load.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) misaligned_core (
        .clk(clk), .reset(reset),
        .halted(mis_halted), .trap(mis_trap), .trap_pc(mis_trap_pc),
        .pc_debug(mis_pc), .retired_count(mis_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .forward_a_out(), .forward_b_out(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    rv32_pipeline_fwd_core #(
        .IMEM_BYTES(32), .DMEM_BYTES(32),
        .IMEM_INIT_FILE("src/tb/jump_instructions.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) jump_core (
        .clk(clk), .reset(reset),
        .halted(jmp_halted), .trap(jmp_trap), .trap_pc(jmp_trap_pc),
        .pc_debug(jmp_pc), .retired_count(jmp_retired),
        .if_pc_out(), .id_pc_out(), .ex_pc_out(), .mem_pc_out(), .wb_pc_out(),
        .if_instr_out(), .id_instr_out(), .ex_instr_out(), .mem_instr_out(), .wb_instr_out(),
        .stage_valid_out(), .stall_active(), .flush_active(),
        .forward_a_out(), .forward_b_out(),
        .active_imem(), .active_decoder(), .active_regfile(),
        .active_alu(), .active_fpu(), .active_dmem()
    );

    // Contadores de ciclos
    always_ff @(posedge clk) begin
        if (reset) begin
            cycles_stall      <= 0;
            cycles_fwd        <= 0;
            full_cycles_stall <= 0;
            full_cycles_fwd   <= 0;
        end else begin
            if (!h_stall_halted)    cycles_stall      <= cycles_stall + 1;
            if (!h_fwd_halted)      cycles_fwd        <= cycles_fwd + 1;
            if (!full_stall_halted) full_cycles_stall <= full_cycles_stall + 1;
            if (!full_fwd_halted)   full_cycles_fwd   <= full_cycles_fwd + 1;
        end
    end

    initial begin
        reset = 1'b1;
        repeat (3) @(posedge clk);
        #1 reset = 1'b0;

        wait (h_stall_halted && h_fwd_halted &&
              full_stall_halted && full_fwd_halted &&
              ill_halted && mis_halted && jmp_halted);
        #1;

        // Verificacion 1: Prueba de Riesgos
        if (haz_stall.integer_registers.registers[5] !== 32'd26 ||
            haz_fwd.integer_registers.registers[5]   !== 32'd26 ||
            cycles_fwd >= cycles_stall)
            $fatal(1, "Fallo en prueba de riesgos (hazards_test.hex)");

        // Verificacion 2: Suite RV32GC en Core Stalls y Core Forwarding
        if (!full_stall_trap || full_stall_trap_pc != 32'd110 ||
            !full_fwd_trap   || full_fwd_trap_pc   != 32'd110)
            $fatal(1, "RV32GC: se esperaba EBREAK en PC 110 (stall=%0d, fwd=%0d)",
                   full_stall_trap_pc, full_fwd_trap_pc);
        $display("DEBUG core_fwd int regs: x1=%0d x2=%0d x4=%0d x5=%0d x6=%0d x7=%0d x8=%0d x9=%0d x10=%0d x12=%0d x13=%0d x14=%0d",
                 core_fwd.integer_registers.registers[1], core_fwd.integer_registers.registers[2],
                 core_fwd.integer_registers.registers[4], core_fwd.integer_registers.registers[5],
                 core_fwd.integer_registers.registers[6], core_fwd.integer_registers.registers[7],
                 core_fwd.integer_registers.registers[8], core_fwd.integer_registers.registers[9],
                 core_fwd.integer_registers.registers[10], core_fwd.integer_registers.registers[12],
                 core_fwd.integer_registers.registers[13], core_fwd.integer_registers.registers[14]);
        
        if (core_fwd.integer_registers.registers[1]  !== 32'd5  ||
            core_fwd.integer_registers.registers[2]  !== 32'd7  ||
            core_fwd.integer_registers.registers[4]  !== 32'd5  ||
            core_fwd.integer_registers.registers[5]  !== 32'd0  ||
            core_fwd.integer_registers.registers[6]  !== 32'd7  ||
            core_fwd.integer_registers.registers[7]  !== 32'd12 ||
            core_fwd.integer_registers.registers[8]  !== 32'd5  ||
            core_fwd.integer_registers.registers[9]  !== 32'd35 ||
            core_fwd.integer_registers.registers[10] !== 32'd12 ||
            core_fwd.integer_registers.registers[12] !== 32'd12 ||
            core_fwd.integer_registers.registers[13] !== 32'd1  ||
            core_fwd.integer_registers.registers[14] !== 32'd8)
            $fatal(1, "RV32GC: registros enteros incorrectos en core_fwd");

        if (core_stall.integer_registers.registers[10] !== 32'd12 ||
            core_stall.integer_registers.registers[14] !== 32'd8)
            $fatal(1, "RV32GC: registros enteros incorrectos en core_stall");

        if (core_fwd.floating_registers.registers[3] !== {32'hFFFF_FFFF, 32'h4140_0000} ||
            core_fwd.floating_registers.registers[7] !== 64'h4028_0000_0000_0000 ||
            core_fwd.floating_registers.registers[9] !== {32'hFFFF_FFFF, 32'h7F80_0000})
            $fatal(1, "RV32GC: registros punto flotante F/D incorrectos");

        if (core_fwd.memory.data_memory[0]  !== 8'd12 ||
            core_fwd.memory.data_memory[7]  !== 8'h41 ||
            core_fwd.memory.data_memory[15] !== 8'h40)
            $fatal(1, "RV32GC: escrituras a memoria incorrectas");

        // Verificacion 3: Traps precisos y saltos
        $display("DEBUG misaligned: trap=%b trap_pc=%0d retired=%0d", mis_trap, mis_trap_pc, mis_retired);
        if (!ill_trap || ill_trap_pc != 32'd0 || ill_retired != 64'd0)
            $fatal(1, "Trap ilegal incorrecto");
        if (!mis_trap || mis_trap_pc != 32'd4 || mis_retired != 64'd1)
            $fatal(1, "Trap desalineado incorrecto");
        if (!jmp_trap || jmp_trap_pc != 32'd24 ||
            jump_core.integer_registers.registers[1] !== 32'd4 ||
            jump_core.integer_registers.registers[3] !== 32'd20 ||
            jump_core.integer_registers.registers[5] !== 32'd16)
            $fatal(1, "Saltos JAL/JALR incorrectos");

        $display("=========================================================");
        $display(" SUITE COMPLETA RV32GC + HAZARDS + TRAPS: PASS!");
        $display("---------------------------------------------------------");
        $display(" Hazards Test  -> Stalls: %0d ciclos | Forwarding: %0d ciclos", cycles_stall, cycles_fwd);
        $display(" RV32GC Test   -> Stalls: %0d ciclos | Forwarding: %0d ciclos", full_cycles_stall, full_cycles_fwd);
        $display("=========================================================");
        $finish;
    end

    initial begin
        #10000;
        $fatal(1, "Timeout en pruebas de procesadores segmentados");
    end

endmodule