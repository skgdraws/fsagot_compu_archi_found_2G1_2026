// RV32 single-cycle core. Each instruction completes on one rising edge.
// The combinational datapath is intended for simulation/FPGA-sized memories.
module rv32_single_cycle_core #(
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
    output logic [63:0] retired_count
);

    localparam logic [2:0] WB_ALU = 3'd0;
    localparam logic [2:0] WB_LOAD = 3'd1;
    localparam logic [2:0] WB_LINK = 3'd2;
    localparam logic [2:0] WB_CSR = 3'd3;
    localparam logic [2:0] WB_FP_INTEGER = 3'd4;

    logic [31:0] pc;
    logic [31:0] instruction_word;
    logic [31:0] instruction;
    logic [2:0] instruction_length;
    logic instruction_illegal;
    logic decode_valid;
    logic [2:0] instruction_class;
    logic [4:0] rd, rs1, rs2, rs3, alu_control;
    logic [31:0] immediate;
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;
    logic writes_integer_rd, writes_fp_rd, reads_memory, writes_memory;

    logic alu_uses_immediate, alu_uses_pc;
    logic is_branch, is_jal, is_jalr;
    logic is_load, is_store, is_fp_load, is_fp_store;
    logic is_atomic, is_csr, is_fence, is_fp_operation;
    logic [31:0] integer_source_a, integer_source_b;
    logic [31:0] alu_a, alu_b, alu_result;
    logic alu_zero;
    logic branch_taken;
    logic [31:0] next_pc, branch_target, effective_address;
    logic [31:0] writeback_data;
    logic [2:0] writeback_select;
    logic integer_write_enable, fp_write_enable;
    logic [63:0] fp_source_a, fp_source_b, fp_source_c;
    logic [63:0] fp_writeback_data, fp_result;
    logic [31:0] fp_model_integer_result;
    logic [4:0] fp_exception_flags;
    logic fp_model_writes_fp, fp_model_writes_integer, fp_model_valid;

    logic [31:0] csr_read_value;
    logic csr_address_valid, csr_write_requested, csr_write_illegal;
    logic csr_write_enable;
    logic [2:0] csr_frm;

    logic [31:0] amo_result;
    logic amo_supported;
    logic reservation_valid;
    logic [31:0] reservation_address;
    logic atomic_sc_success;
    logic atomic_lr, atomic_sc, atomic_amo;

    logic [31:0] data_read_address;
    logic [63:0] data_read;
    logic data_write_enable;
    logic [7:0] data_write_strobe;
    logic [63:0] data_write;

    logic [31:0] formatted_load;
    logic [3:0] access_bytes;
    logic misaligned_access;
    logic csr_illegal;
    logic fp_illegal;
    logic instruction_trap;
    logic ebreak_instruction;
    logic ecall_instruction;
    logic [31:0] fp_memory_result;

    assign pc_debug = pc;
    assign next_pc = pc + instruction_length;
    assign effective_address = integer_source_a + immediate;
    assign atomic_lr = is_atomic && (instruction[31:27] == 5'b00010);
    assign atomic_sc = is_atomic && (instruction[31:27] == 5'b00011);
    assign atomic_amo = is_atomic && !atomic_lr && !atomic_sc;
    assign atomic_sc_success = reservation_valid &&
                               (reservation_address == integer_source_a);
    assign csr_illegal = is_csr &&
        (!csr_address_valid || csr_write_illegal);
    assign fp_illegal = is_fp_operation && !fp_model_valid;
    assign ebreak_instruction = (instruction == 32'h0010_0073);
    assign ecall_instruction = (instruction == 32'h0000_0073);

    rv32_memory #(
        .IMEM_BYTES(IMEM_BYTES),
        .DMEM_BYTES(DMEM_BYTES),
        .IMEM_INIT_FILE(IMEM_INIT_FILE),
        .IMEM_INIT_FORMAT(IMEM_INIT_FORMAT)
    ) memory (
        .clk(clk),
        .instruction_address(pc),
        .instruction_data(instruction_word),
        .data_address(data_read_address),
        .data_read(data_read),
        .data_write_enable(data_write_enable),
        .data_write_strobe(data_write_strobe),
        .data_write(data_write)
    );

    rv32_instruction_decoder instruction_decoder (
        .fetched_instruction(instruction_word),
        .instruction(instruction),
        .instruction_length(instruction_length),
        .instruction_illegal(instruction_illegal),
        .decode_valid(decode_valid),
        .instruction_class(instruction_class),
        .rd(rd),
        .rs1(rs1),
        .rs2(rs2),
        .rs3(rs3),
        .immediate(immediate),
        .opcode(opcode),
        .funct3(funct3),
        .funct7(funct7),
        .alu_control(alu_control),
        .writes_integer_rd(writes_integer_rd),
        .writes_fp_rd(writes_fp_rd),
        .reads_memory(reads_memory),
        .writes_memory(writes_memory)
    );

    rv32_single_cycle_control control_unit (
        .opcode(opcode),
        .funct3(funct3),
        .instruction_class(instruction_class),
        .alu_uses_immediate(alu_uses_immediate),
        .alu_uses_pc(alu_uses_pc),
        .is_branch(is_branch),
        .is_jal(is_jal),
        .is_jalr(is_jalr),
        .is_load(is_load),
        .is_store(is_store),
        .is_fp_load(is_fp_load),
        .is_fp_store(is_fp_store),
        .is_atomic(is_atomic),
        .is_csr(is_csr),
        .is_fence(is_fence),
        .is_fp_operation(is_fp_operation)
    );

    rv32_register_file integer_registers (
        .clk(clk),
        .reset(reset),
        .rs1_addr(rs1),
        .rs2_addr(rs2),
        .rs1_data(integer_source_a),
        .rs2_data(integer_source_b),
        .rd_write_enable(integer_write_enable),
        .rd_addr(rd),
        .rd_data(writeback_data)
    );

    rv32_fp_register_file floating_registers (
        .clk(clk),
        .reset(reset),
        .rs1_addr(rs1),
        .rs2_addr(rs2),
        .rs3_addr(rs3),
        .rs1_data(fp_source_a),
        .rs2_data(fp_source_b),
        .rs3_data(fp_source_c),
        .rd_write_enable(fp_write_enable),
        .rd_addr(rd),
        .rd_data(fp_writeback_data)
    );

    rv32_fp_unit_model floating_point_unit (
        .instruction(instruction),
        .source_a(fp_source_a),
        .source_b(fp_source_b),
        .source_c(fp_source_c),
        .integer_source_a(integer_source_a),
        .frm(csr_frm),
        .result(fp_result),
        .integer_result(fp_model_integer_result),
        .exception_flags(fp_exception_flags),
        .writes_fp(fp_model_writes_fp),
        .writes_integer(fp_model_writes_integer),
        .valid(fp_model_valid)
    );

    rv32_csr_file csr_registers (
        .clk(clk),
        .reset(reset),
        .instruction(instruction),
        .source_value(integer_source_a),
        .retired_count(retired_count),
        .fp_flags(fp_exception_flags),
        .fp_flags_write_enable(is_fp_operation && fp_model_valid &&
                               !instruction_trap),
        .write_enable(csr_write_enable),
        .trap_enter(1'b0),
        .trap_pc(32'b0),
        .trap_cause(32'b0),
        .trap_value(32'b0),
        .machine_return(1'b0),
        .read_value(csr_read_value),
        .trap_vector(),
        .exception_pc(),
        .address_valid(csr_address_valid),
        .write_requested(csr_write_requested),
        .write_illegal(csr_write_illegal),
        .frm(csr_frm)
    );

    rv32_atomic_alu atomic_unit (
        .funct5(instruction[31:27]),
        .memory_value(data_read[31:0]),
        .source_value(integer_source_b),
        .result(amo_result),
        .supported(amo_supported)
    );

    alu integer_alu (
        .a(alu_a),
        .b(alu_b),
        .alu_control(alu_control),
        .result(alu_result),
        .zero(alu_zero)
    );

    always_comb begin
        alu_a = alu_uses_pc ? pc : integer_source_a;
        alu_b = alu_uses_immediate ? immediate : integer_source_b;

        branch_taken = 1'b0;
        case (funct3)
            3'b000: branch_taken = (integer_source_a == integer_source_b);
            3'b001: branch_taken = (integer_source_a != integer_source_b);
            3'b100: branch_taken =
                ($signed(integer_source_a) < $signed(integer_source_b));
            3'b101: branch_taken =
                ($signed(integer_source_a) >= $signed(integer_source_b));
            3'b110: branch_taken = (integer_source_a < integer_source_b);
            3'b111: branch_taken = (integer_source_a >= integer_source_b);
            default: branch_taken = 1'b0;
        endcase

        branch_target = pc + immediate;
        if (is_jalr)
            branch_target = (integer_source_a + immediate) & 32'hFFFF_FFFE;

        access_bytes = 4'd1;
        case (funct3)
            3'b001, 3'b101: access_bytes = 4'd2;
            3'b010: access_bytes = 4'd4;
            3'b011: access_bytes = 4'd8;
            default: access_bytes = 4'd1;
        endcase
        misaligned_access = 1'b0;
        if (is_load || is_store || is_fp_load || is_fp_store) begin
            case (access_bytes)
                4'd2: misaligned_access = effective_address[0];
                4'd4: misaligned_access = |effective_address[1:0];
                4'd8: misaligned_access = |effective_address[2:0];
                default: misaligned_access = 1'b0;
            endcase
        end else if (is_atomic) begin
            misaligned_access = |integer_source_a[1:0];
        end

        data_read_address = (is_atomic)
                          ? integer_source_a : effective_address;
        data_write_enable = 1'b0;
        data_write_strobe = 8'b0;
        data_write = 64'b0;

        if (!reset && !halted && decode_valid && !instruction_illegal &&
            !csr_illegal && !fp_illegal && !misaligned_access &&
            !ebreak_instruction && !ecall_instruction) begin
            if (is_store || is_fp_store) begin
                data_write_enable = 1'b1;
                data_write = is_fp_store ? fp_source_b
                                         : {32'b0, integer_source_b};
                case (funct3)
                    3'b000: data_write_strobe = 8'b0000_0001;
                    3'b001: data_write_strobe = 8'b0000_0011;
                    3'b010: data_write_strobe = 8'b0000_1111;
                    3'b011: data_write_strobe = 8'b1111_1111;
                    default: data_write_strobe = 8'b0;
                endcase
            end else if (is_atomic && atomic_amo) begin
                data_write_enable = 1'b1;
                data_write_strobe = 8'b0000_1111;
                data_write = {32'b0, amo_result};
            end else if (atomic_sc && atomic_sc_success) begin
                data_write_enable = 1'b1;
                data_write_strobe = 8'b0000_1111;
                data_write = {32'b0, integer_source_b};
            end
        end

        formatted_load = 32'b0;
        case (funct3)
            3'b000: formatted_load = {{24{data_read[7]}}, data_read[7:0]};
            3'b001: formatted_load = {{16{data_read[15]}}, data_read[15:0]};
            3'b010: formatted_load = data_read[31:0];
            3'b100: formatted_load = {24'b0, data_read[7:0]};
            3'b101: formatted_load = {16'b0, data_read[15:0]};
            default: formatted_load = 32'b0;
        endcase
        fp_memory_result = data_read[31:0];

        instruction_trap = instruction_illegal || !decode_valid ||
                           csr_illegal || fp_illegal || misaligned_access;
        if (is_atomic && atomic_amo && !amo_supported)
            instruction_trap = 1'b1;

        integer_write_enable = !reset && !halted && !instruction_trap &&
                               !ebreak_instruction && !ecall_instruction &&
                               writes_integer_rd;
        fp_write_enable = !reset && !halted && !instruction_trap &&
                          writes_fp_rd &&
                          (is_fp_load || (is_fp_operation &&
                                          fp_model_writes_fp));
        csr_write_enable = !reset && !halted && !instruction_trap && is_csr &&
                           csr_write_requested;

        writeback_select = WB_ALU;
        if (is_load)
            writeback_select = WB_LOAD;
        else if (is_jal || is_jalr)
            writeback_select = WB_LINK;
        else if (is_csr)
            writeback_select = WB_CSR;
        else if (instruction_class == 3'd5)
            writeback_select = WB_LOAD;
        else if (is_fp_operation && fp_model_writes_integer)
            writeback_select = WB_FP_INTEGER;

        writeback_data = alu_result;
        case (writeback_select)
            WB_LOAD: begin
                if (is_atomic) begin
                    if (atomic_sc)
                        writeback_data = atomic_sc_success ? 32'd0 : 32'd1;
                    else
                        writeback_data = data_read[31:0];
                end else begin
                    writeback_data = formatted_load;
                end
            end
            WB_LINK: writeback_data = next_pc;
            WB_CSR: writeback_data = csr_read_value;
            WB_FP_INTEGER: writeback_data = fp_model_integer_result;
            default: writeback_data = alu_result;
        endcase

        fp_writeback_data = fp_model_writes_fp ? fp_result : 64'b0;
        if (is_fp_load) begin
            if (funct3 == 3'b010)
                fp_writeback_data = {32'hFFFF_FFFF, fp_memory_result};
            else
                fp_writeback_data = data_read;
        end
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            pc <= RESET_PC;
            halted <= 1'b0;
            trap <= 1'b0;
            trap_pc <= 32'b0;
            retired_count <= 64'b0;
            reservation_valid <= 1'b0;
            reservation_address <= 32'b0;
        end else if (!halted) begin
            if (instruction_trap || ebreak_instruction || ecall_instruction) begin
                halted <= 1'b1;
                trap <= 1'b1;
                trap_pc <= pc;
            end else begin
                retired_count <= retired_count + 64'd1;
                if (is_jal || is_jalr || (is_branch && branch_taken))
                    pc <= branch_target;
                else
                    pc <= next_pc;

                if (atomic_lr) begin
                    reservation_valid <= 1'b1;
                    reservation_address <= integer_source_a;
                end else if (is_store || is_fp_store || is_atomic) begin
                    reservation_valid <= 1'b0;
                end
            end
        end
    end

endmodule
