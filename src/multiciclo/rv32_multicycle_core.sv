// Nucleo multiciclo RV32I/M/C, A parcial, CSR parcial y modelo FP de simulacion.
module rv32_multicycle_core #(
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

    typedef enum logic [3:0] {
        FETCH,
        DECODE,
        EXECUTE,
        MEMORY_READ,
        MEMORY_WRITE,
        WRITEBACK,
        FP_WRITEBACK,
        ATOMIC_READ,
        ATOMIC_WRITE,
        CSR_WRITE
    } state_t;

    state_t state;
    logic [31:0] pc;
    logic [31:0] instruction_pc;
    logic [31:0] instruction_register;
    logic [31:0] raw_instruction_register;
    logic [2:0] instruction_length_register;
    logic [2:0] decoded_instruction_length;
    logic [31:0] next_pc;
    logic [31:0] operand_a;
    logic [31:0] operand_b;
    logic [31:0] effective_address;
    logic [31:0] writeback_data;
    logic [63:0] fp_writeback_data;
    logic [31:0] load_result;
    logic [31:0] atomic_write_value;
    logic [31:0] amo_result;
    logic amo_supported;
    logic reservation_valid;
    logic [31:0] reservation_address;

    logic [31:0] instruction_word;
    logic [31:0] decoded_instruction;
    logic instruction_illegal;
    logic decode_valid;
    logic [2:0] instruction_class;
    logic [4:0] rd, rs1, rs2, rs3, alu_control;
    logic [31:0] immediate;
    logic [6:0] opcode, funct7;
    logic [2:0] funct3;
    logic writes_integer_rd, writes_fp_rd, reads_memory, writes_memory;

    logic [31:0] register_data_a, register_data_b;
    logic [63:0] fp_register_data_a, fp_register_data_b, fp_register_data_c;
    logic [63:0] fp_operand_a, fp_operand_b, fp_operand_c;
    logic [63:0] fp_result;
    logic [31:0] fp_integer_result;
    logic [4:0] fp_exception_flags;
    logic fp_model_writes_fp, fp_model_writes_integer, fp_model_valid;
    logic [31:0] csr_read_value;
    logic [31:0] csr_trap_vector, csr_exception_pc;
    logic csr_address_valid, csr_write_requested, csr_write_illegal;
    logic csr_write_enable;
    logic machine_return_enable;
    logic trap_enter;
    logic [31:0] trap_cause, trap_value;
    logic [2:0] csr_frm;
    logic [31:0] alu_a, alu_b, alu_result;
    logic alu_zero;
    logic [31:0] data_read_address;
    logic [63:0] data_read;
    logic data_write_enable;
    logic [7:0] data_write_strobe;
    logic [63:0] data_write;
    logic [31:0] formatted_load;
    logic [31:0] computed_effective_address, access_address;
    logic [32:0] access_end_address;
    logic [3:0] access_bytes;
    logic memory_access_fault;
    logic branch_taken;
    logic unsupported_instruction;
    logic misaligned_access;
    logic integer_write_enable;
    logic fp_write_enable;

    assign pc_debug = pc;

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
        .fetched_instruction(
            (state == FETCH) ? instruction_word : instruction_register
        ),
        .instruction(decoded_instruction),
        .instruction_length(decoded_instruction_length),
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

    rv32_register_file integer_registers (
        .clk(clk),
        .reset(reset),
        .rs1_addr(rs1),
        .rs2_addr(rs2),
        .rs1_data(register_data_a),
        .rs2_data(register_data_b),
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
        .rs1_data(fp_register_data_a),
        .rs2_data(fp_register_data_b),
        .rs3_data(fp_register_data_c),
        .rd_write_enable(fp_write_enable),
        .rd_addr(rd),
        .rd_data(fp_writeback_data)
    );

    rv32_fp_unit_model floating_point_unit (
        .instruction(decoded_instruction),
        .source_a(fp_operand_a),
        .source_b(fp_operand_b),
        .source_c(fp_operand_c),
        .integer_source_a(operand_a),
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
        .instruction(instruction_register),
        .source_value(operand_a),
        .retired_count(retired_count),
        .fp_flags(fp_exception_flags),
        .fp_flags_write_enable(
            (state == FP_WRITEBACK || state == WRITEBACK) &&
            (instruction_class == 3'd4)
        ),
        .write_enable(csr_write_enable),
        .trap_enter(trap_enter),
        .trap_pc(instruction_pc),
        .trap_cause(trap_cause),
        .trap_value(trap_value),
        .machine_return(machine_return_enable),
        .read_value(csr_read_value),
        .trap_vector(csr_trap_vector),
        .exception_pc(csr_exception_pc),
        .address_valid(csr_address_valid),
        .write_requested(csr_write_requested),
        .write_illegal(csr_write_illegal),
        .frm(csr_frm)
    );

    rv32_atomic_alu atomic_unit (
        .funct5(instruction_register[31:27]),
        .memory_value(data_read[31:0]),
        .source_value(operand_b),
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
        alu_a = operand_a;
        alu_b = operand_b;
        if ((opcode == 7'b0010011) ||
            (opcode == 7'b0000011) ||
            (opcode == 7'b0100011))
            alu_b = immediate;
        else if (opcode == 7'b0110111)
            alu_b = immediate;

        computed_effective_address = operand_a + immediate;
        access_address = effective_address;
        if (state == EXECUTE)
            access_address = (instruction_class == 3'd5)
                           ? operand_a : computed_effective_address;
        data_read_address = effective_address;
        data_write_strobe = 8'b0;
        data_write = (state == ATOMIC_WRITE)
                   ? {32'b0, atomic_write_value}
                   : (((instruction_class == 3'd4) &&
                       (opcode == 7'b0100111))
                      ? fp_operand_b : {32'b0, operand_b});
        if (instruction_class == 3'd5) begin
            data_write_strobe = 8'b0000_1111;
        end else if ((instruction_class == 3'd4) &&
                     (opcode == 7'b0100111)) begin
            data_write_strobe = (funct3 == 3'b010)
                              ? 8'b0000_1111 : 8'b1111_1111;
        end else begin
            case (funct3)
                3'b000: data_write_strobe = 8'b0000_0001;
                3'b001: data_write_strobe = 8'b0000_0011;
                3'b010: data_write_strobe = 8'b0000_1111;
                default: data_write_strobe = 8'b0;
            endcase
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

        branch_taken = 1'b0;
        case (funct3)
            3'b000: branch_taken = (operand_a == operand_b);
            3'b001: branch_taken = (operand_a != operand_b);
            3'b100: branch_taken = ($signed(operand_a) < $signed(operand_b));
            3'b101: branch_taken = ($signed(operand_a) >= $signed(operand_b));
            3'b110: branch_taken = (operand_a < operand_b);
            3'b111: branch_taken = (operand_a >= operand_b);
            default: branch_taken = 1'b0;
        endcase

        unsupported_instruction = 1'b0;

        access_bytes = 4'd1;
        case (funct3)
            3'b001, 3'b101: access_bytes = 4'd2;
            3'b010: access_bytes = 4'd4;
            3'b011: access_bytes = 4'd8;
            default: access_bytes = 4'd1;
        endcase
        misaligned_access = 1'b0;
        if ((opcode == 7'b0000011) || (opcode == 7'b0100011) ||
            (opcode == 7'b0000111) || (opcode == 7'b0100111)) begin
            case (access_bytes)
                4'd2: misaligned_access = access_address[0];
                4'd4: misaligned_access = |access_address[1:0];
                4'd8: misaligned_access = |access_address[2:0];
                default: misaligned_access = 1'b0;
            endcase
        end else if (instruction_class == 3'd5) begin
            misaligned_access = |access_address[1:0];
            access_bytes = 4'd4;
        end

        access_end_address = {1'b0, access_address} + access_bytes;
        memory_access_fault = (access_end_address > DMEM_BYTES);

        trap_enter = 1'b0;
        trap_cause = 32'b0;
        trap_value = 32'b0;
        case (state)
            DECODE: begin
                if (instruction_illegal || !decode_valid ||
                    unsupported_instruction ||
                    ((opcode == 7'b1110011) &&
                     (instruction_register[14:12] != 3'b000) &&
                     !csr_address_valid)) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd2;
                    trap_value = raw_instruction_register;
                end
            end
            EXECUTE: begin
                if ((opcode == 7'b1110011) &&
                    (instruction_register == 32'h0000_0073)) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd11;
                end else if ((opcode == 7'b1110011) &&
                             (instruction_register[14:12] != 3'b000) &&
                             csr_write_illegal) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd2;
                    trap_value = raw_instruction_register;
                end else if ((instruction_class == 3'd4) &&
                             (opcode != 7'b0000111) &&
                             (opcode != 7'b0100111) &&
                             !fp_model_valid) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd2;
                    trap_value = raw_instruction_register;
                end else if ((opcode == 7'b0000011) ||
                             (opcode == 7'b0100011) ||
                             (opcode == 7'b0000111) ||
                             (opcode == 7'b0100111) ||
                             (instruction_class == 3'd5)) begin
                    if (misaligned_access) begin
                        trap_enter = 1'b1;
                        trap_cause = ((opcode == 7'b0000011) ||
                                      (opcode == 7'b0000111))
                                   ? 32'd4 : 32'd6;
                        trap_value = access_address;
                    end else if (memory_access_fault) begin
                        trap_enter = 1'b1;
                        trap_cause = ((opcode == 7'b0000011) ||
                                      (opcode == 7'b0000111) ||
                                      ((instruction_class == 3'd5) &&
                                       (instruction_register[31:27] ==
                                        5'b00010)))
                                   ? 32'd5 : 32'd7;
                        trap_value = access_address;
                    end
                end
            end
            MEMORY_READ: begin
                if (memory_access_fault) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd5;
                    trap_value = effective_address;
                end
            end
            MEMORY_WRITE: begin
                if (memory_access_fault) begin
                    trap_enter = 1'b1;
                    trap_cause = 32'd7;
                    trap_value = effective_address;
                end
            end
            ATOMIC_READ: begin
                if (memory_access_fault) begin
                    trap_enter = 1'b1;
                    trap_cause = (instruction_register[31:27] == 5'b00010)
                               ? 32'd5 : 32'd7;
                    trap_value = effective_address;
                end
            end
            default: begin end
        endcase

        data_write_enable = ((state == MEMORY_WRITE) ||
                             (state == ATOMIC_WRITE)) && writes_memory &&
                            !trap_enter;
        csr_write_enable = (state == CSR_WRITE);
        machine_return_enable = (state == EXECUTE) &&
                                (instruction_register == 32'h3020_0073);
        integer_write_enable = ((state == WRITEBACK) ||
                                (state == ATOMIC_WRITE) ||
                                (state == CSR_WRITE)) &&
                               writes_integer_rd;
        fp_write_enable = (state == FP_WRITEBACK) && writes_fp_rd;
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            state <= FETCH;
            pc <= RESET_PC;
            instruction_pc <= RESET_PC;
            instruction_register <= 32'b0;
            raw_instruction_register <= 32'b0;
            instruction_length_register <= 3'd4;
            next_pc <= RESET_PC;
            operand_a <= 32'b0;
            operand_b <= 32'b0;
            effective_address <= 32'b0;
            writeback_data <= 32'b0;
            fp_writeback_data <= 64'b0;
            load_result <= 32'b0;
            fp_operand_a <= 64'b0;
            fp_operand_b <= 64'b0;
            fp_operand_c <= 64'b0;
            atomic_write_value <= 32'b0;
            reservation_valid <= 1'b0;
            reservation_address <= 32'b0;
            halted <= 1'b0;
            trap <= 1'b0;
            trap_pc <= 32'b0;
            retired_count <= 64'b0;
        end else if (!halted) begin
            if (trap_enter) begin
                trap <= 1'b1;
                trap_pc <= instruction_pc;
                pc <= csr_trap_vector;
                state <= FETCH;
                reservation_valid <= 1'b0;
            end else begin
            case (state)
                FETCH: begin
                    instruction_register <= decoded_instruction;
                    raw_instruction_register <=
                        (decoded_instruction_length == 3'd2)
                        ? {16'b0, instruction_word[15:0]} : instruction_word;
                    instruction_pc <= pc;
                    instruction_length_register <= decoded_instruction_length;
                    state <= DECODE;
                end

                DECODE: begin
                    if (instruction_register == 32'h0010_0073) begin
                        trap <= 1'b1;
                        trap_pc <= instruction_pc;
                        halted <= 1'b1;
                    end else begin
                        operand_a <= register_data_a;
                        operand_b <= register_data_b;
                        fp_operand_a <= fp_register_data_a;
                        fp_operand_b <= fp_register_data_b;
                        fp_operand_c <= fp_register_data_c;
                        next_pc <= instruction_pc + instruction_length_register;
                        state <= EXECUTE;
                    end
                end

                EXECUTE: begin
                    if (instruction_register == 32'h3020_0073) begin
                        pc <= csr_exception_pc;
                        state <= FETCH;
                        retired_count <= retired_count + 64'd1;
                        reservation_valid <= 1'b0;
                    end else if ((instruction_class == 3'd4) &&
                        (opcode == 7'b0000111)) begin
                        effective_address <= operand_a + immediate;
                        state <= MEMORY_READ;
                    end else if ((instruction_class == 3'd4) &&
                                 (opcode == 7'b0100111)) begin
                        effective_address <= operand_a + immediate;
                        state <= MEMORY_WRITE;
                    end else if ((opcode == 7'b1110011) &&
                                 (instruction_register[14:12] != 3'b000)) begin
                        writeback_data <= csr_read_value;
                        state <= csr_write_requested
                               ? CSR_WRITE : WRITEBACK;
                    end else if (instruction_class == 3'd5) begin
                        if (misaligned_access) begin
                            trap <= 1'b1;
                            trap_pc <= instruction_pc;
                            halted <= 1'b1;
                        end else begin
                            effective_address <= operand_a;
                            state <= ATOMIC_READ;
                        end
                    end else if (instruction_class == 3'd4) begin
                        if (!fp_model_valid) begin
                            trap <= 1'b1;
                            trap_pc <= instruction_pc;
                            halted <= 1'b1;
                        end else if (fp_model_writes_integer) begin
                            writeback_data <= fp_integer_result;
                            state <= WRITEBACK;
                        end else if (fp_model_writes_fp) begin
                            fp_writeback_data <= fp_result;
                            state <= FP_WRITEBACK;
                        end else begin
                            trap <= 1'b1;
                            trap_pc <= instruction_pc;
                            halted <= 1'b1;
                        end
                    end else if (opcode == 7'b0000011) begin
                        effective_address <= operand_a + immediate;
                        state <= MEMORY_READ;
                    end else if (opcode == 7'b0100011) begin
                        effective_address <= operand_a + immediate;
                        state <= MEMORY_WRITE;
                    end else if ((opcode == 7'b1100011) && branch_taken) begin
                        next_pc <= instruction_pc + immediate;
                        state <= FETCH;
                        pc <= instruction_pc + immediate;
                        retired_count <= retired_count + 64'd1;
                    end else if ((opcode == 7'b1100011) ||
                                 (opcode == 7'b0001111)) begin
                        pc <= next_pc;
                        state <= FETCH;
                        retired_count <= retired_count + 64'd1;
                    end else if (opcode == 7'b1101111) begin
                        writeback_data <= next_pc;
                        next_pc <= instruction_pc + immediate;
                        pc <= instruction_pc + immediate;
                        state <= writes_integer_rd ? WRITEBACK : FETCH;
                        if (!writes_integer_rd)
                            retired_count <= retired_count + 64'd1;
                    end else if (opcode == 7'b1100111) begin
                        writeback_data <= next_pc;
                        next_pc <= (operand_a + immediate) & 32'hFFFF_FFFE;
                        pc <= (operand_a + immediate) & 32'hFFFF_FFFE;
                        state <= writes_integer_rd ? WRITEBACK : FETCH;
                        if (!writes_integer_rd)
                            retired_count <= retired_count + 64'd1;
                    end else begin
                        if (misaligned_access) begin
                            trap <= 1'b1;
                            trap_pc <= instruction_pc;
                            halted <= 1'b1;
                        end else if (opcode == 7'b0010111) begin
                            writeback_data <= instruction_pc + immediate;
                            state <= WRITEBACK;
                        end else if (opcode == 7'b0110111) begin
                            writeback_data <= immediate;
                            state <= WRITEBACK;
                        end else begin
                            writeback_data <= alu_result;
                            state <= writes_integer_rd ? WRITEBACK : FETCH;
                            if (!writes_integer_rd) begin
                                pc <= next_pc;
                                retired_count <= retired_count + 64'd1;
                            end
                        end
                    end
                end

                MEMORY_READ: begin
                    if (misaligned_access) begin
                        trap <= 1'b1;
                        trap_pc <= instruction_pc;
                        halted <= 1'b1;
                    end else begin
                        if ((instruction_class == 3'd4) &&
                            (funct3 == 3'b010)) begin
                            fp_writeback_data <= {32'hFFFF_FFFF,
                                                  data_read[31:0]};
                            state <= FP_WRITEBACK;
                        end else if ((instruction_class == 3'd4) &&
                                     (funct3 == 3'b011)) begin
                            fp_writeback_data <= data_read;
                            state <= FP_WRITEBACK;
                        end else begin
                            load_result <= formatted_load;
                            writeback_data <= formatted_load;
                            state <= WRITEBACK;
                        end
                    end
                end

                MEMORY_WRITE: begin
                    if (misaligned_access) begin
                        trap <= 1'b1;
                        trap_pc <= instruction_pc;
                        halted <= 1'b1;
                    end else begin
                        reservation_valid <= 1'b0;
                        pc <= next_pc;
                        state <= FETCH;
                        retired_count <= retired_count + 64'd1;
                    end
                end

                ATOMIC_READ: begin
                    if (instruction_register[31:27] == 5'b00010) begin
                        reservation_valid <= 1'b1;
                        reservation_address <= effective_address;
                        writeback_data <= data_read[31:0];
                        state <= WRITEBACK;
                    end else if (instruction_register[31:27] == 5'b00011) begin
                        writeback_data <=
                            (reservation_valid &&
                             (reservation_address == effective_address))
                            ? 32'd0 : 32'd1;
                        if (reservation_valid &&
                            (reservation_address == effective_address)) begin
                            atomic_write_value <= operand_b;
                            state <= ATOMIC_WRITE;
                        end else begin
                            reservation_valid <= 1'b0;
                            state <= WRITEBACK;
                        end
                    end else if (!amo_supported) begin
                        trap <= 1'b1;
                        trap_pc <= instruction_pc;
                        halted <= 1'b1;
                    end else begin
                        writeback_data <= data_read[31:0];
                        atomic_write_value <= amo_result;
                        state <= ATOMIC_WRITE;
                    end
                end

                ATOMIC_WRITE: begin
                    reservation_valid <= 1'b0;
                    pc <= next_pc;
                    state <= FETCH;
                    retired_count <= retired_count + 64'd1;
                end

                CSR_WRITE: begin
                    pc <= next_pc;
                    state <= FETCH;
                    retired_count <= retired_count + 64'd1;
                end

                WRITEBACK: begin
                    pc <= next_pc;
                    state <= FETCH;
                    retired_count <= retired_count + 64'd1;
                end

                FP_WRITEBACK: begin
                    pc <= next_pc;
                    state <= FETCH;
                    retired_count <= retired_count + 64'd1;
                end

                default: begin
                    trap <= 1'b1;
                    trap_pc <= instruction_pc;
                    halted <= 1'b1;
                end
            endcase
            end
        end
    end

endmodule
