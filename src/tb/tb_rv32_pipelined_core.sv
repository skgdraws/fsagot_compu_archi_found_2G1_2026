`timescale 1ns/1ps

module tb_rv32_pipelined_cores;

    logic clk;
    logic reset;

    // Señales del Core 1: Segmentado solo con Stalls
    logic        stall_halted, stall_trap;
    logic [31:0] stall_trap_pc, stall_pc_debug;
    logic [63:0] stall_retired;
    logic [31:0] s_if_pc, s_id_pc, s_ex_pc, s_mem_pc, s_wb_pc;
    logic [31:0] s_if_in, s_id_in, s_ex_in, s_mem_in, s_wb_in;
    logic [4:0]  s_valid;
    logic        s_stall_act, s_flush_act;
    logic        s_imem, s_dec, s_reg, s_alu, s_fpu, s_dmem;

    // Señales del Core 2: Segmentado con Forwarding
    logic        fwd_halted, fwd_trap;
    logic [31:0] fwd_trap_pc, fwd_pc_debug;
    logic [63:0] fwd_retired;
    logic [31:0] f_if_pc, f_id_pc, f_ex_pc, f_mem_pc, f_wb_pc;
    logic [31:0] f_if_in, f_id_in, f_ex_in, f_mem_in, f_wb_in;
    logic [4:0]  f_valid;
    logic        f_stall_act, f_flush_act;
    logic [1:0]  f_fwd_a, f_fwd_b;
    logic        f_imem, f_dec, f_reg, f_alu, f_fpu, f_dmem;

    integer cycles_stall;
    integer cycles_fwd;
    integer total_cycles;

    // Instancia 1: Procesador Segmentado con Stalls
    rv32_pipeline_stall_core #(
        .IMEM_INIT_FILE("src/tb/hazards_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) dut_stall (
        .clk(clk),
        .reset(reset),
        .halted(stall_halted),
        .trap(stall_trap),
        .trap_pc(stall_trap_pc),
        .pc_debug(stall_pc_debug),
        .retired_count(stall_retired),
        .if_pc_out(s_if_pc), .id_pc_out(s_id_pc), .ex_pc_out(s_ex_pc), .mem_pc_out(s_mem_pc), .wb_pc_out(s_wb_pc),
        .if_instr_out(s_if_in), .id_instr_out(s_id_in), .ex_instr_out(s_ex_in), .mem_instr_out(s_mem_in), .wb_instr_out(s_wb_in),
        .stage_valid_out(s_valid),
        .stall_active(s_stall_act),
        .flush_active(s_flush_act),
        .active_imem(s_imem), .active_decoder(s_dec), .active_regfile(s_reg),
        .active_alu(s_alu), .active_fpu(s_fpu), .active_dmem(s_dmem)
    );

    // Instancia 2: Procesador Segmentado con Forwarding
    rv32_pipeline_fwd_core #(
        .IMEM_INIT_FILE("src/tb/hazards_test.hex"),
        .IMEM_INIT_FORMAT("HEX")
    ) dut_fwd (
        .clk(clk),
        .reset(reset),
        .halted(fwd_halted),
        .trap(fwd_trap),
        .trap_pc(fwd_trap_pc),
        .pc_debug(fwd_pc_debug),
        .retired_count(fwd_retired),
        .if_pc_out(f_if_pc), .id_pc_out(f_id_pc), .ex_pc_out(f_ex_pc), .mem_pc_out(f_mem_pc), .wb_pc_out(f_wb_pc),
        .if_instr_out(f_if_in), .id_instr_out(f_id_in), .ex_instr_out(f_ex_in), .mem_instr_out(f_mem_in), .wb_instr_out(f_wb_in),
        .stage_valid_out(f_valid),
        .stall_active(f_stall_act),
        .flush_active(f_flush_act),
        .forward_a_out(f_fwd_a),
        .forward_b_out(f_fwd_b),
        .active_imem(f_imem), .active_decoder(f_dec), .active_regfile(f_reg),
        .active_alu(f_alu), .active_fpu(f_fpu), .active_dmem(f_dmem)
    );

    // Reloj de 10 ns
    initial begin
        clk = 1'b0;
        forever #5 clk = ~clk;
    end

    // Contadores de ciclos independientes hasta que cada core llegue a EBREAK
    always_ff @(posedge clk) begin
        if (reset) begin
            cycles_stall <= 0;
            cycles_fwd   <= 0;
        end else begin
            if (!stall_halted) cycles_stall <= cycles_stall + 1;
            if (!fwd_halted)   cycles_fwd   <= cycles_fwd + 1;
        end
    end

    initial begin
        reset = 1'b1;
        total_cycles = 0;
        repeat (3) @(posedge clk);
        reset = 1'b0;

        while (!(stall_halted && fwd_halted) && (total_cycles < 200)) begin
            @(posedge clk);
            total_cycles = total_cycles + 1;
        end

        if (!(stall_halted && fwd_halted)) begin
            $display("ERROR: Timeout esperando que ambos procesadores terminen.");
            $finish;
        end

        $display("=========================================================");
        $display(" COMPARACION PIPELINE: STALLS vs FORWARDING");
        $display("=========================================================");
        $display("Core STALLS     -> Ciclos: %0d | Instrucciones retiradas: %0d", cycles_stall, stall_retired);
        $display("Core FORWARDING -> Ciclos: %0d | Instrucciones retiradas: %0d", cycles_fwd, fwd_retired);
        $display("Ahorro de ciclos con Forwarding: %0d ciclos", cycles_stall - cycles_fwd);
        $display("---------------------------------------------------------");
        $display("Registros finales (x1..x6):");
        $display("  STALLS     : x1=%0d, x2=%0d, x3=%0d, x4=%0d, x5=%0d, x6=%0d",
                 dut_stall.integer_registers.registers[1],
                 dut_stall.integer_registers.registers[2],
                 dut_stall.integer_registers.registers[3],
                 dut_stall.integer_registers.registers[4],
                 dut_stall.integer_registers.registers[5],
                 dut_stall.integer_registers.registers[6]);
        $display("  FORWARDING : x1=%0d, x2=%0d, x3=%0d, x4=%0d, x5=%0d, x6=%0d",
                 dut_fwd.integer_registers.registers[1],
                 dut_fwd.integer_registers.registers[2],
                 dut_fwd.integer_registers.registers[3],
                 dut_fwd.integer_registers.registers[4],
                 dut_fwd.integer_registers.registers[5],
                 dut_fwd.integer_registers.registers[6]);
        $display("=========================================================");

        // Verificacion automatica de resultados
        if (dut_stall.integer_registers.registers[5] !== 32'd26 ||
            dut_fwd.integer_registers.registers[5]   !== 32'd26 ||
            dut_fwd.integer_registers.registers[6]   !== 32'd0) begin
            $display("FALLO: Los valores de registros no coinciden con lo esperado (x5=26, x6=0).");
            $finish;
        end

        if (cycles_fwd >= cycles_stall) begin
            $display("FALLO: El procesador con forwarding deberia tomar menos ciclos que el de stalls.");
            $finish;
        end

        $display("PASS: Ambos procesadores segmentados funcionan correctamente!");
        $finish;
    end

endmodule