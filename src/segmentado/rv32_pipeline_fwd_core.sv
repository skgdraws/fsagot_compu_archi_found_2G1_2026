module rv32_pipeline_fwd_core #(
    parameter integer IMEM_BYTES = 65536,
    parameter integer DMEM_BYTES = 65536,
    parameter IMEM_INIT_FILE = "",
    parameter IMEM_INIT_FORMAT = "HEX",
    parameter logic [31:0] RESET_PC = 32'b0
) (
    input  logic        clk,
    input  logic        reset,
    output logic        halted,
    output logic        trap,
    output logic [31:0] trap_pc,
    output logic [31:0] pc_debug,
    output logic [63:0] retired_count,

    // Salidas de observabilidad para la GUI
    output logic [31:0] if_pc_out,
    output logic [31:0] id_pc_out,
    output logic [31:0] ex_pc_out,
    output logic [31:0] mem_pc_out,
    output logic [31:0] wb_pc_out,
    output logic [31:0] if_instr_out,
    output logic [31:0] id_instr_out,
    output logic [31:0] ex_instr_out,
    output logic [31:0] mem_instr_out,
    output logic [31:0] wb_instr_out,
    output logic [4:0]  stage_valid_out,
    output logic        stall_active,
    output logic        flush_active,
    output logic [1:0]  forward_a_out,
    output logic [1:0]  forward_b_out,
    output logic        active_imem,
    output logic        active_decoder,
    output logic        active_regfile,
    output logic        active_alu,
    output logic        active_fpu,
    output logic        active_dmem
);

    typedef struct packed {
        logic        valid;
        logic [31:0] pc;
        logic [31:0] next_pc;
        logic [31:0] raw_instr;
        logic [31:0] decoded_instr;
        logic [2:0]  instr_len;
        logic        illegal;
    } if_id_reg_t;

    typedef struct packed {
        logic        valid;
        logic [31:0] pc;
        logic [31:0] next_pc;
        logic [31:0] instr;
        logic [2:0]  instr_class;
        logic [6:0]  opcode;
        logic [2:0]  funct3;
        logic [6:0]  funct7;
        logic [4:0]  rd;
        logic [4:0]  rs1;
        logic [4:0]  rs2;
        logic [4:0]  rs3;
        logic [4:0]  alu_control;
        logic [31:0] immediate;
        logic [31:0] reg_a;
        logic [31:0] reg_b;
        logic [63:0] fp_reg_a;
        logic [63:0] fp_reg_b;
        logic [63:0] fp_reg_c;
        logic        writes_int_rd;
        logic        writes_fp_rd;
        logic        reads_mem;
        logic        writes_mem;
        logic        illegal;
    } id_ex_reg_t;

    typedef struct packed {
        logic        valid;
        logic [31:0] pc;
        logic [31:0] instr;
        logic [2:0]  instr_class;
        logic [6:0]  opcode;
        logic [2:0]  funct3;
        logic [4:0]  funct5;
        logic [4:0]  rd;
        logic [31:0] alu_result;
        logic [31:0] write_data;
        logic [63:0] fp_result;
        logic [4:0]  fp_flags;
        logic        writes_int_rd;
        logic        writes_fp_rd;
        logic        reads_mem;
        logic        writes_mem;
    } ex_mem_reg_t;

    typedef struct packed {
        logic        valid;
        logic [31:0] pc;
        logic [31:0] instr;
        logic [2:0]  instr_class;
        logic [4:0]  rd;
        logic [31:0] wb_data;
        logic [63:0] fp_wb_data;
        logic [4:0]  fp_flags;
        logic        writes_int_rd;
        logic        writes_fp_rd;
    } mem_wb_reg_t;

    if_id_reg_t  if_id;
    id_ex_reg_t  id_ex;
    ex_mem_reg_t ex_mem;
    mem_wb_reg_t mem_wb;

    // Señales de Fetch y Pre-decodificacion
    logic [31:0] pc;
    logic [31:0] instruction_word;
    logic [31:0] if_decoded_instruction;
    logic [2:0]  if_decoded_length;
    logic        if_instruction_illegal;
    logic        if_decode_valid;

    // Señales de etapa ID
    logic [31:0] id_decoded_instruction;
    logic [2:0]  id_decoded_length;
    logic        id_instruction_illegal;
    logic        id_decode_valid;
    logic [2:0]  id_instruction_class;
    logic [4:0]  id_rd, id_rs1, id_rs2, id_rs3, id_alu_control;
    logic [31:0] id_immediate;
    logic [6:0]  id_opcode, id_funct7;
    logic [2:0]  id_funct3;
    logic        id_writes_int_rd, id_writes_fp_rd, id_reads_mem, id_writes_mem;

    // Bancos de registros y bypass ID/WB
    logic [31:0] register_data_a, register_data_b;
    logic [31:0] id_reg_a_bypassed, id_reg_b_bypassed;
    logic [63:0] fp_register_data_a, fp_register_data_b, fp_register_data_c;
    logic [63:0] id_fp_reg_a_bypassed, id_fp_reg_b_bypassed, id_fp_reg_c_bypassed;

    // Unidades de ejecucion en EX y operandos adelantados
    logic [1:0]  forward_a, forward_b;
    logic [1:0]  fp_forward_a, fp_forward_b, fp_forward_c;
    logic [31:0] fwd_reg_a, fwd_reg_b;
    logic [63:0] fwd_fp_reg_a, fwd_fp_reg_b, fwd_fp_reg_c;
    logic [31:0] alu_a, alu_b, alu_result;
    logic        alu_zero;
    logic [63:0] fp_result;
    logic [31:0] fp_integer_result;
    logic [4:0]  fp_exception_flags;
    logic        fp_model_writes_fp, fp_model_writes_integer, fp_model_valid;
    logic [31:0] csr_read_value, csr_trap_vector, csr_exception_pc;
    logic        csr_address_valid, csr_write_requested, csr_write_illegal;
    logic [2:0]  csr_frm;

    // Unidad Atomica (en etapa MEM) y reserva LR/SC
    logic [31:0] amo_result;
    logic        amo_supported;
    logic        reservation_valid;
    logic [31:0] reservation_address;

    // Memoria de datos en MEM
    logic [63:0] data_read;
    logic        data_write_enable;
    logic [7:0]  data_write_strobe;
    logic [63:0] data_write;
    logic [31:0] formatted_load;

    // Deteccion de desalineacion en EX
    logic [3:0]  ex_access_bytes;
    logic        ex_misaligned_access;
    logic        ex_is_mem_op;

    // Control de riesgos
    logic        load_use_stall;
    logic        csr_fp_hazard;
    logic        ex_branch_taken;
    logic        ex_jump_taken;
    logic [31:0] ex_target_pc;
    logic        pipeline_flush;
    logic        ex_csr_illegal, ex_fp_illegal, ex_ecall;
    logic        ex_is_ebreak, ebreak_wait, ex_trap_now;

    assign pc_debug = pc;

    // -------------------------------------------------------------------------
    // Instancias de modulos compartidos (src/common y src/ALU)
    // -------------------------------------------------------------------------
    rv32_memory #(
        .IMEM_BYTES(IMEM_BYTES),
        .DMEM_BYTES(DMEM_BYTES),
        .IMEM_INIT_FILE(IMEM_INIT_FILE),
        .IMEM_INIT_FORMAT(IMEM_INIT_FORMAT)
    ) memory (
        .clk(clk),
        .instruction_address(pc),
        .instruction_data(instruction_word),
        .data_address(ex_mem.alu_result),
        .data_read(data_read),
        .data_write_enable(data_write_enable),
        .data_write_strobe(data_write_strobe),
        .data_write(data_write)
    );

    rv32_instruction_decoder if_predecoder (
        .fetched_instruction(instruction_word),
        .instruction(if_decoded_instruction),
        .instruction_length(if_decoded_length),
        .instruction_illegal(if_instruction_illegal),
        .decode_valid(if_decode_valid),
        .instruction_class(),
        .rd(), .rs1(), .rs2(), .rs3(), .immediate(),
        .opcode(), .funct3(), .funct7(), .alu_control(),
        .writes_integer_rd(), .writes_fp_rd(), .reads_memory(), .writes_memory()
    );

    rv32_instruction_decoder id_decoder (
        .fetched_instruction(if_id.raw_instr),
        .instruction(id_decoded_instruction),
        .instruction_length(id_decoded_length),
        .instruction_illegal(id_instruction_illegal),
        .decode_valid(id_decode_valid),
        .instruction_class(id_instruction_class),
        .rd(id_rd),
        .rs1(id_rs1),
        .rs2(id_rs2),
        .rs3(id_rs3),
        .immediate(id_immediate),
        .opcode(id_opcode),
        .funct3(id_funct3),
        .funct7(id_funct7),
        .alu_control(id_alu_control),
        .writes_integer_rd(id_writes_int_rd),
        .writes_fp_rd(id_writes_fp_rd),
        .reads_memory(id_reads_mem),
        .writes_memory(id_writes_mem)
    );

    rv32_register_file integer_registers (
        .clk(clk),
        .reset(reset),
        .rs1_addr(id_rs1),
        .rs2_addr(id_rs2),
        .rs1_data(register_data_a),
        .rs2_data(register_data_b),
        .rd_write_enable(mem_wb.valid && mem_wb.writes_int_rd && !halted),
        .rd_addr(mem_wb.rd),
        .rd_data(mem_wb.wb_data)
    );

    rv32_fp_register_file floating_registers (
        .clk(clk),
        .reset(reset),
        .rs1_addr(id_rs1),
        .rs2_addr(id_rs2),
        .rs3_addr(id_rs3),
        .rs1_data(fp_register_data_a),
        .rs2_data(fp_register_data_b),
        .rs3_data(fp_register_data_c),
        .rd_write_enable(mem_wb.valid && mem_wb.writes_fp_rd && !halted),
        .rd_addr(mem_wb.rd),
        .rd_data(mem_wb.fp_wb_data)
    );

    alu integer_alu (
        .a(alu_a),
        .b(alu_b),
        .alu_control(id_ex.alu_control),
        .result(alu_result),
        .zero(alu_zero)
    );

    rv32_fp_unit_model floating_point_unit (
        .instruction(id_ex.instr),
        .source_a(fwd_fp_reg_a),
        .source_b(fwd_fp_reg_b),
        .source_c(fwd_fp_reg_c),
        .integer_source_a(fwd_reg_a),
        .frm(csr_frm),
        .result(fp_result),
        .integer_result(fp_integer_result),
        .exception_flags(fp_exception_flags),
        .writes_fp(fp_model_writes_fp),
        .writes_integer(fp_model_writes_integer),
        .valid(fp_model_valid)
    );

    rv32_csr_file csr_registers (
        .clk(clk),
        .reset(reset),
        .instruction(id_ex.instr),
        .source_value(fwd_reg_a),
        .retired_count(retired_count),
        .fp_flags(mem_wb.fp_flags),
        .fp_flags_write_enable(mem_wb.valid && (mem_wb.instr_class == 3'd4)),
        .write_enable(id_ex.valid && !halted && !ex_is_ebreak && (id_ex.opcode == 7'b1110011) && (id_ex.funct3 != 3'b000) && csr_write_requested),
        .trap_enter(1'b0),
        .trap_pc(id_ex.pc),
        .trap_cause(32'b0),
        .trap_value(32'b0),
        .machine_return(id_ex.valid && !halted && !ex_is_ebreak && (id_ex.instr == 32'h3020_0073)),
        .read_value(csr_read_value),
        .trap_vector(csr_trap_vector),
        .exception_pc(csr_exception_pc),
        .address_valid(csr_address_valid),
        .write_requested(csr_write_requested),
        .write_illegal(csr_write_illegal),
        .frm(csr_frm)
    );

    rv32_atomic_alu atomic_unit (
        .funct5(ex_mem.funct5),
        .memory_value(data_read[31:0]),
        .source_value(ex_mem.write_data),
        .result(amo_result),
        .supported(amo_supported)
    );

    // -------------------------------------------------------------------------
    // Unidad de Deteccion de Riesgos Load-Use y CSR-FP
    // -------------------------------------------------------------------------
    logic id_uses_rs1, id_uses_rs2, id_uses_fp_rs1, id_uses_fp_rs2, id_uses_fp_rs3;
    logic id_fp_reads_int_rs1;
    logic ex_produces_late_result;

    always_comb begin
        id_fp_reads_int_rs1 = (id_opcode == 7'b1010011) &&
                              ((id_funct7 == 7'b1101000) || (id_funct7 == 7'b1101001) || // FCVT.S/D.W[U]
                               (id_funct7 == 7'b1111000) || (id_funct7 == 7'b1111001));  // FMV.W/D.X

        id_uses_fp_rs1 = (id_instruction_class == 3'd4) &&
                         (id_opcode != 7'b0000111) && (id_opcode != 7'b0100111) &&
                         !id_fp_reads_int_rs1;

        id_uses_fp_rs2 = (id_instruction_class == 3'd4) &&
                         ((id_opcode == 7'b0100111) || // FSW/FSD
                          (id_opcode == 7'b1000011) || (id_opcode == 7'b1000111) ||
                          (id_opcode == 7'b1001011) || (id_opcode == 7'b1001111) ||
                          ((id_opcode == 7'b1010011) &&
                           ((id_funct7[6:1] == 6'b000000) || // FADD
                            (id_funct7[6:1] == 6'b000010) || // FSUB
                            (id_funct7[6:1] == 6'b000100) || // FMUL
                            (id_funct7[6:1] == 6'b000110) || // FDIV
                            (id_funct7[6:1] == 6'b001000) || // FSGNJ*
                            (id_funct7[6:1] == 6'b001010) || // FMIN/FMAX
                            (id_funct7[6:1] == 6'b101000)))); // FLE/FLT/FEQ

        id_uses_fp_rs3 = (id_instruction_class == 3'd4) &&
                         ((id_opcode == 7'b1000011) || (id_opcode == 7'b1000111) ||
                          (id_opcode == 7'b1001011) || (id_opcode == 7'b1001111));

        id_uses_rs1 = !id_uses_fp_rs1 &&
                      (id_opcode != 7'b0110111) && // LUI
                      (id_opcode != 7'b0010111) && // AUIPC
                      (id_opcode != 7'b1101111) && // JAL
                      (id_opcode != 7'b0001111) && // FENCE / FENCE.I
                      !((id_opcode == 7'b1110011) && ((id_funct3 == 3'b000) || id_funct3[2])); // ECALL/EBREAK/MRET/CSRR*I

        id_uses_rs2 = !id_uses_fp_rs2 &&
                      ((id_opcode == 7'b0110011) || // R-type
                       (id_opcode == 7'b0100011) || // Store
                       (id_opcode == 7'b1100011) || // Branch
                       (id_instruction_class == 3'd5)); // Atomic

        ex_produces_late_result = id_ex.reads_mem || (id_ex.instr_class == 3'd5);

        csr_fp_hazard = if_id.valid && (id_opcode == 7'b1110011) && (id_funct3 != 3'b000) &&
                        ((id_ex.valid && (id_ex.instr_class == 3'd4)) ||
                         (ex_mem.valid && (ex_mem.instr_class == 3'd4)) ||
                         (mem_wb.valid && (mem_wb.instr_class == 3'd4)));

        load_use_stall = (if_id.valid && id_ex.valid && ex_produces_late_result && (
            (id_ex.writes_int_rd && (id_ex.rd != 5'd0) &&
             ((id_uses_rs1 && (id_ex.rd == id_rs1)) || (id_uses_rs2 && (id_ex.rd == id_rs2)))) ||
            (id_ex.writes_fp_rd &&
             ((id_uses_fp_rs1 && (id_ex.rd == id_rs1)) ||
              (id_uses_fp_rs2 && (id_ex.rd == id_rs2)) ||
              (id_uses_fp_rs3 && (id_ex.rd == id_rs3))))
        )) || csr_fp_hazard;

        // Bypass interno WB -> ID
        id_reg_a_bypassed = (mem_wb.valid && mem_wb.writes_int_rd && (mem_wb.rd != 5'd0) && (mem_wb.rd == id_rs1))
                          ? mem_wb.wb_data : register_data_a;
        id_reg_b_bypassed = (mem_wb.valid && mem_wb.writes_int_rd && (mem_wb.rd != 5'd0) && (mem_wb.rd == id_rs2))
                          ? mem_wb.wb_data : register_data_b;

        id_fp_reg_a_bypassed = (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_rs1))
                             ? mem_wb.fp_wb_data : fp_register_data_a;
        id_fp_reg_b_bypassed = (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_rs2))
                             ? mem_wb.fp_wb_data : fp_register_data_b;
        id_fp_reg_c_bypassed = (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_rs3))
                             ? mem_wb.fp_wb_data : fp_register_data_c;
    end

    // -------------------------------------------------------------------------
    // Unidad de Adelantamiento (Forwarding Unit)
    // -------------------------------------------------------------------------
    always_comb begin
        forward_a = 2'b00;
        if (ex_mem.valid && ex_mem.writes_int_rd && (ex_mem.rd != 5'd0) && (ex_mem.rd == id_ex.rs1))
            forward_a = 2'b10;
        else if (mem_wb.valid && mem_wb.writes_int_rd && (mem_wb.rd != 5'd0) && (mem_wb.rd == id_ex.rs1))
            forward_a = 2'b01;

        forward_b = 2'b00;
        if (ex_mem.valid && ex_mem.writes_int_rd && (ex_mem.rd != 5'd0) && (ex_mem.rd == id_ex.rs2))
            forward_b = 2'b10;
        else if (mem_wb.valid && mem_wb.writes_int_rd && (mem_wb.rd != 5'd0) && (mem_wb.rd == id_ex.rs2))
            forward_b = 2'b01;

        case (forward_a)
            2'b10:   fwd_reg_a = ex_mem.alu_result;
            2'b01:   fwd_reg_a = mem_wb.wb_data;
            default: fwd_reg_a = id_ex.reg_a;
        endcase

        case (forward_b)
            2'b10:   fwd_reg_b = ex_mem.alu_result;
            2'b01:   fwd_reg_b = mem_wb.wb_data;
            default: fwd_reg_b = id_ex.reg_b;
        endcase

        fp_forward_a = 2'b00;
        if (ex_mem.valid && ex_mem.writes_fp_rd && (ex_mem.rd == id_ex.rs1))
            fp_forward_a = 2'b10;
        else if (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_ex.rs1))
            fp_forward_a = 2'b01;

        fp_forward_b = 2'b00;
        if (ex_mem.valid && ex_mem.writes_fp_rd && (ex_mem.rd == id_ex.rs2))
            fp_forward_b = 2'b10;
        else if (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_ex.rs2))
            fp_forward_b = 2'b01;

        fp_forward_c = 2'b00;
        if (ex_mem.valid && ex_mem.writes_fp_rd && (ex_mem.rd == id_ex.rs3))
            fp_forward_c = 2'b10;
        else if (mem_wb.valid && mem_wb.writes_fp_rd && (mem_wb.rd == id_ex.rs3))
            fp_forward_c = 2'b01;

        case (fp_forward_a)
            2'b10:   fwd_fp_reg_a = ex_mem.fp_result;
            2'b01:   fwd_fp_reg_a = mem_wb.fp_wb_data;
            default: fwd_fp_reg_a = id_ex.fp_reg_a;
        endcase

        case (fp_forward_b)
            2'b10:   fwd_fp_reg_b = ex_mem.fp_result;
            2'b01:   fwd_fp_reg_b = mem_wb.fp_wb_data;
            default: fwd_fp_reg_b = id_ex.fp_reg_b;
        endcase

        case (fp_forward_c)
            2'b10:   fwd_fp_reg_c = ex_mem.fp_result;
            2'b01:   fwd_fp_reg_c = mem_wb.fp_wb_data;
            default: fwd_fp_reg_c = id_ex.fp_reg_c;
        endcase
    end

    // -------------------------------------------------------------------------
    // Logica combinacional de EX y MEM
    // -------------------------------------------------------------------------
    logic [2:0] ex_funct3, mem_funct3;
    assign ex_funct3  = id_ex.funct3;
    assign mem_funct3 = ex_mem.funct3;

    always_comb begin
        alu_a = (id_ex.opcode == 7'b0010111) ? id_ex.pc : fwd_reg_a;
        alu_b = fwd_reg_b;
        if ((id_ex.opcode == 7'b0010011) ||
            (id_ex.opcode == 7'b0000011) ||
            (id_ex.opcode == 7'b0100011) ||
            (id_ex.opcode == 7'b0000111) ||
            (id_ex.opcode == 7'b0100111) ||
            (id_ex.opcode == 7'b0110111) ||
            (id_ex.opcode == 7'b0010111))
            alu_b = id_ex.immediate;

        // Verificacion de alineacion en EX
        ex_is_mem_op = (id_ex.opcode == 7'b0000011) || (id_ex.opcode == 7'b0100011) ||
                       (id_ex.opcode == 7'b0000111) || (id_ex.opcode == 7'b0100111);
        ex_access_bytes = 4'd1;
        case (ex_funct3)
            3'b001, 3'b101: ex_access_bytes = 4'd2;
            3'b010: ex_access_bytes = 4'd4;
            3'b011: ex_access_bytes = 4'd8;
            default: ex_access_bytes = 4'd1;
        endcase

        ex_misaligned_access = 1'b0;
        if (ex_is_mem_op) begin
            case (ex_access_bytes)
                4'd2: ex_misaligned_access = alu_result[0];
                4'd4: ex_misaligned_access = |alu_result[1:0];
                4'd8: ex_misaligned_access = |alu_result[2:0];
                default: ex_misaligned_access = 1'b0;
            endcase
        end else if (id_ex.instr_class == 3'd5) begin
            ex_misaligned_access = |fwd_reg_a[1:0];
        end

        ex_branch_taken = 1'b0;
        if (id_ex.valid && !id_ex.illegal && (id_ex.opcode == 7'b1100011)) begin
            case (ex_funct3)
                3'b000: ex_branch_taken = (fwd_reg_a == fwd_reg_b);
                3'b001: ex_branch_taken = (fwd_reg_a != fwd_reg_b);
                3'b100: ex_branch_taken = ($signed(fwd_reg_a) < $signed(fwd_reg_b));
                3'b101: ex_branch_taken = ($signed(fwd_reg_a) >= $signed(fwd_reg_b));
                3'b110: ex_branch_taken = (fwd_reg_a < fwd_reg_b);
                3'b111: ex_branch_taken = (fwd_reg_a >= fwd_reg_b);
                default: ex_branch_taken = 1'b0;
            endcase
        end

        ex_jump_taken = id_ex.valid && !id_ex.illegal && (
            (id_ex.opcode == 7'b1101111) ||
            (id_ex.opcode == 7'b1100111) ||
            (id_ex.instr == 32'h3020_0073)
        );

        ex_target_pc = id_ex.pc + id_ex.immediate;
        if (id_ex.opcode == 7'b1100111)
            ex_target_pc = (fwd_reg_a + id_ex.immediate) & 32'hFFFF_FFFE;
        else if (id_ex.instr == 32'h3020_0073)
            ex_target_pc = csr_exception_pc;

        pipeline_flush = ex_branch_taken || ex_jump_taken;

        ex_csr_illegal = (id_ex.opcode == 7'b1110011) && (ex_funct3 != 3'b000) &&
                         (!csr_address_valid || csr_write_illegal);
        ex_fp_illegal  = (id_ex.instr_class == 3'd4) && !id_ex.reads_mem && !id_ex.writes_mem && !fp_model_valid;
        ex_ecall       = (id_ex.instr == 32'h0000_0073);

        ex_is_ebreak = id_ex.valid && (id_ex.illegal || ex_misaligned_access ||
                                       ex_csr_illegal || ex_fp_illegal || ex_ecall ||
                                       (id_ex.instr == 32'h0010_0073));
        ebreak_wait  = ex_is_ebreak && (ex_mem.valid || mem_wb.valid);
        ex_trap_now  = ex_is_ebreak && !ebreak_wait;

        // Control de Memoria en etapa MEM (incluye escrituras atomicas AMO y SC.W)
        data_write_enable = 1'b0;
        data_write_strobe = 8'b0;
        data_write = {32'b0, ex_mem.write_data};

        if (ex_mem.valid && !halted) begin
            if (ex_mem.instr_class == 3'd5) begin
                if (ex_mem.funct5 == 5'b00011) begin
                    data_write_enable = reservation_valid && (reservation_address == ex_mem.alu_result);
                    data_write_strobe = 8'b0000_1111;
                    data_write        = {32'b0, ex_mem.write_data};
                end else if (ex_mem.funct5 != 5'b00010) begin
                    data_write_enable = amo_supported;
                    data_write_strobe = 8'b0000_1111;
                    data_write        = {32'b0, amo_result};
                end
            end else if (ex_mem.writes_mem) begin
                data_write_enable = 1'b1;
                if ((ex_mem.instr_class == 3'd4) && (ex_mem.opcode == 7'b0100111)) begin
                    data_write = ex_mem.fp_result;
                    data_write_strobe = (mem_funct3 == 3'b010) ? 8'b0000_1111 : 8'b1111_1111;
                end else begin
                    case (mem_funct3)
                        3'b000: data_write_strobe = 8'b0000_0001;
                        3'b001: data_write_strobe = 8'b0000_0011;
                        3'b010: data_write_strobe = 8'b0000_1111;
                        default: data_write_strobe = 8'b0;
                    endcase
                end
            end
        end

        formatted_load = 32'b0;
        case (mem_funct3)
            3'b000: formatted_load = {{24{data_read[7]}}, data_read[7:0]};
            3'b001: formatted_load = {{16{data_read[15]}}, data_read[15:0]};
            3'b010: formatted_load = data_read[31:0];
            3'b100: formatted_load = {24'b0, data_read[7:0]};
            3'b101: formatted_load = {16'b0, data_read[15:0]};
            default: formatted_load = 32'b0;
        endcase
    end

    // -------------------------------------------------------------------------
    // Actualizacion sincrona de registros del Pipeline
    // -------------------------------------------------------------------------
    always_ff @(posedge clk) begin
        if (reset) begin
            pc                  <= RESET_PC;
            if_id               <= '0;
            id_ex               <= '0;
            ex_mem              <= '0;
            mem_wb              <= '0;
            reservation_valid   <= 1'b0;
            reservation_address <= 32'b0;
            halted              <= 1'b0;
            trap                <= 1'b0;
            trap_pc             <= 32'b0;
            retired_count       <= 64'b0;
        end else if (!halted) begin
            // WB
            if (mem_wb.valid) begin
                retired_count <= retired_count + 64'd1;
            end

            // MEM -> MEM/WB
            mem_wb.valid         <= ex_mem.valid;
            mem_wb.pc            <= ex_mem.pc;
            mem_wb.instr         <= ex_mem.instr;
            mem_wb.instr_class   <= ex_mem.instr_class;
            mem_wb.rd            <= ex_mem.rd;
            mem_wb.fp_flags      <= ex_mem.fp_flags;
            mem_wb.writes_int_rd <= ex_mem.writes_int_rd;
            mem_wb.writes_fp_rd  <= ex_mem.writes_fp_rd;

            if (ex_mem.valid && (ex_mem.instr_class == 3'd5)) begin
                if (ex_mem.funct5 == 5'b00010) begin
                    reservation_valid   <= 1'b1;
                    reservation_address <= ex_mem.alu_result;
                    mem_wb.wb_data      <= data_read[31:0];
                end else if (ex_mem.funct5 == 5'b00011) begin
                    mem_wb.wb_data      <= (reservation_valid && (reservation_address == ex_mem.alu_result)) ? 32'd0 : 32'd1;
                    reservation_valid   <= 1'b0;
                end else begin
                    mem_wb.wb_data      <= data_read[31:0];
                    reservation_valid   <= 1'b0;
                end
                mem_wb.fp_wb_data <= ex_mem.fp_result;
            end else if (ex_mem.reads_mem) begin
                mem_wb.wb_data <= formatted_load;
                if ((ex_mem.instr_class == 3'd4) && (mem_funct3 == 3'b010))
                    mem_wb.fp_wb_data <= {32'hFFFF_FFFF, data_read[31:0]};
                else
                    mem_wb.fp_wb_data <= data_read;
            end else begin
                mem_wb.wb_data    <= ex_mem.alu_result;
                mem_wb.fp_wb_data <= ex_mem.fp_result;
                if (ex_mem.valid && ex_mem.writes_mem)
                    reservation_valid <= 1'b0;
            end

            // EX -> EX/MEM
            if (ex_trap_now) begin
                halted  <= 1'b1;
                trap    <= 1'b1;
                trap_pc <= id_ex.pc;
                ex_mem  <= '0;
            end else if (ebreak_wait) begin
                ex_mem  <= '0;
            end else begin
                ex_mem.valid         <= id_ex.valid;
                ex_mem.pc            <= id_ex.pc;
                ex_mem.instr         <= id_ex.instr;
                ex_mem.instr_class   <= id_ex.instr_class;
                ex_mem.opcode        <= id_ex.opcode;
                ex_mem.funct3        <= id_ex.funct3;
                ex_mem.funct5        <= id_ex.funct7[6:2];
                ex_mem.rd            <= id_ex.rd;
                ex_mem.write_data    <= fwd_reg_b;
                ex_mem.fp_flags      <= fp_exception_flags;
                ex_mem.writes_int_rd <= id_ex.writes_int_rd;
                ex_mem.writes_fp_rd  <= id_ex.writes_fp_rd;
                ex_mem.reads_mem     <= id_ex.reads_mem;
                ex_mem.writes_mem    <= id_ex.writes_mem;

                if (id_ex.instr_class == 3'd5)
                    ex_mem.alu_result <= fwd_reg_a;
                else if ((id_ex.opcode == 7'b1101111) || (id_ex.opcode == 7'b1100111))
                    ex_mem.alu_result <= id_ex.next_pc;
                else if (id_ex.opcode == 7'b0110111)
                    ex_mem.alu_result <= id_ex.immediate;
                else if ((id_ex.opcode == 7'b1110011) && (ex_funct3 != 3'b000))
                    ex_mem.alu_result <= csr_read_value;
                else if ((id_ex.instr_class == 3'd4) && fp_model_writes_integer)
                    ex_mem.alu_result <= fp_integer_result;
                else
                    ex_mem.alu_result <= alu_result;

                if ((id_ex.instr_class == 3'd4) && (id_ex.opcode == 7'b0100111))
                    ex_mem.fp_result <= fwd_fp_reg_b;
                else
                    ex_mem.fp_result <= fp_result;
            end

            // ID -> ID/EX
            if (ex_trap_now) begin
                id_ex <= '0;
            end else if (ebreak_wait) begin
                // Conserva los operandos adelantados mientras drenan MEM y WB
                id_ex.reg_a    <= fwd_reg_a;
                id_ex.reg_b    <= fwd_reg_b;
                id_ex.fp_reg_a <= fwd_fp_reg_a;
                id_ex.fp_reg_b <= fwd_fp_reg_b;
                id_ex.fp_reg_c <= fwd_fp_reg_c;
            end else if (pipeline_flush || load_use_stall) begin
                id_ex <= '0;
            end else begin
                id_ex.valid         <= if_id.valid;
                id_ex.pc            <= if_id.pc;
                id_ex.next_pc       <= if_id.next_pc;
                id_ex.instr         <= id_decoded_instruction;
                id_ex.instr_class   <= id_instruction_class;
                id_ex.opcode        <= id_opcode;
                id_ex.funct3        <= id_funct3;
                id_ex.funct7        <= id_funct7;
                id_ex.rd            <= id_rd;
                id_ex.rs1           <= id_rs1;
                id_ex.rs2           <= id_rs2;
                id_ex.rs3           <= id_rs3;
                id_ex.alu_control   <= id_alu_control;
                id_ex.immediate     <= id_immediate;
                id_ex.reg_a         <= id_reg_a_bypassed;
                id_ex.reg_b         <= id_reg_b_bypassed;
                id_ex.fp_reg_a      <= id_fp_reg_a_bypassed;
                id_ex.fp_reg_b      <= id_fp_reg_b_bypassed;
                id_ex.fp_reg_c      <= id_fp_reg_c_bypassed;
                id_ex.writes_int_rd <= id_writes_int_rd;
                id_ex.writes_fp_rd  <= id_writes_fp_rd;
                id_ex.reads_mem     <= id_reads_mem;
                id_ex.writes_mem    <= id_writes_mem;
                id_ex.illegal       <= id_instruction_illegal || !id_decode_valid;
            end

            // IF -> IF/ID y PC
            if (ex_trap_now) begin
                if_id <= '0;
            end else if (ebreak_wait) begin
                pc    <= pc;
                if_id <= if_id;
            end else if (pipeline_flush) begin
                if_id <= '0;
                pc    <= ex_target_pc;
            end else if (load_use_stall) begin
                pc    <= pc;
                if_id <= if_id;
            end else begin
                if_id.valid         <= 1'b1;
                if_id.pc            <= pc;
                if_id.next_pc       <= pc + {29'b0, if_decoded_length};
                if_id.raw_instr     <= (if_decoded_length == 3'd2) ? {16'b0, instruction_word[15:0]} : instruction_word;
                if_id.decoded_instr <= if_decoded_instruction;
                if_id.instr_len     <= if_decoded_length;
                if_id.illegal       <= if_instruction_illegal;
                pc                  <= pc + {29'b0, if_decoded_length};
            end
        end
    end

    // -------------------------------------------------------------------------
    // Salidas de observabilidad
    // -------------------------------------------------------------------------
    assign if_pc_out       = pc;
    assign id_pc_out       = if_id.pc;
    assign ex_pc_out       = id_ex.pc;
    assign mem_pc_out      = ex_mem.pc;
    assign wb_pc_out       = mem_wb.pc;

    assign if_instr_out    = if_decoded_instruction;
    assign id_instr_out    = id_decoded_instruction;
    assign ex_instr_out    = id_ex.instr;
    assign mem_instr_out   = ex_mem.instr;
    assign wb_instr_out    = mem_wb.instr;

    assign stage_valid_out = {mem_wb.valid, ex_mem.valid, id_ex.valid, if_id.valid, !halted};
    assign stall_active    = load_use_stall || ebreak_wait;
    assign flush_active    = pipeline_flush;
    assign forward_a_out   = forward_a;
    assign forward_b_out   = forward_b;

    assign active_imem     = !halted && !load_use_stall && !ebreak_wait;
    assign active_decoder  = if_id.valid;
    assign active_regfile  = if_id.valid || (mem_wb.valid && (mem_wb.writes_int_rd || mem_wb.writes_fp_rd));
    assign active_alu      = id_ex.valid && (id_ex.instr_class != 3'd4);
    assign active_fpu      = id_ex.valid && (id_ex.instr_class == 3'd4);
    assign active_dmem     = ex_mem.valid && (ex_mem.reads_mem || ex_mem.writes_mem || (ex_mem.instr_class == 3'd5));

endmodule