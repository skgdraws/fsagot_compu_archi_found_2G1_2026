// Minimal machine-mode and floating-point CSR bank for a single simulation hart.
// Synchronous machine traps and MRET are supported; interrupts and full
// privilege-specification behavior are outside this model.
module rv32_csr_file (
    input  logic        clk,
    input  logic        reset,
    input  logic [31:0] instruction,
    input  logic [31:0] source_value,
    input  logic [63:0] retired_count,
    input  logic [4:0]  fp_flags,
    input  logic        fp_flags_write_enable,
    input  logic        write_enable,
    input  logic        trap_enter,
    input  logic [31:0] trap_pc,
    input  logic [31:0] trap_cause,
    input  logic [31:0] trap_value,
    input  logic        machine_return,
    output logic [31:0] read_value,
    output logic [31:0] trap_vector,
    output logic [31:0] exception_pc,
    output logic        address_valid,
    output logic        write_requested,
    output logic        write_illegal,
    output logic [2:0]  frm
);

    logic [31:0] mstatus;
    logic [31:0] mie;
    logic [31:0] mtvec;
    logic [31:0] mscratch;
    logic [31:0] mepc;
    logic [31:0] mcause;
    logic [31:0] mtval;
    logic [31:0] fcsr;
    logic [63:0] mcycle;
    logic [31:0] write_value;
    logic [31:0] old_value;
    logic [31:0] csr_source;
    logic [11:0] csr_address;
    logic [2:0] csr_operation;
    logic csr_is_writable;

    assign csr_address = instruction[31:20];
    assign csr_operation = instruction[14:12];
    assign frm = fcsr[7:5];
    assign trap_vector = {mtvec[31:2], 2'b00};
    assign exception_pc = mepc;

    always_comb begin
        csr_source = (csr_operation[2])
                   ? {27'b0, instruction[19:15]} : source_value;
        old_value = 32'b0;
        address_valid = 1'b1;
        csr_is_writable = 1'b1;

        case (csr_address)
            12'h001: old_value = {27'b0, fcsr[4:0]}; // fflags
            12'h002: old_value = {29'b0, fcsr[7:5]}; // frm
            12'h003: old_value = fcsr;               // fcsr
            12'h300: old_value = mstatus;
            12'h301: begin
                old_value = 32'h4000_112D; // RV32, IMAFDC
                csr_is_writable = 1'b0;
            end
            12'h304: old_value = mie;
            12'h305: old_value = mtvec;
            12'h340: old_value = mscratch;
            12'h341: old_value = mepc;
            12'h342: old_value = mcause;
            12'h343: old_value = mtval;
            12'h344: begin
                old_value = 32'b0; // No interrupt sources are implemented.
                csr_is_writable = 1'b0;
            end
            12'hB00, 12'hC00: begin
                old_value = mcycle[31:0];
                csr_is_writable = 1'b0;
            end
            12'hB80, 12'hC80: begin
                old_value = mcycle[63:32];
                csr_is_writable = 1'b0;
            end
            12'hB02, 12'hC02: begin
                old_value = retired_count[31:0];
                csr_is_writable = 1'b0;
            end
            12'hB82, 12'hC82: begin
                old_value = retired_count[63:32];
                csr_is_writable = 1'b0;
            end
            12'hC01: begin
                old_value = mcycle[31:0]; // Simulation time aliases cycle.
                csr_is_writable = 1'b0;
            end
            12'hC81: begin
                old_value = mcycle[63:32];
                csr_is_writable = 1'b0;
            end
            default: address_valid = 1'b0;
        endcase

        write_requested = 1'b0;
        write_illegal = 1'b0;
        write_value = old_value;
        if (address_valid) begin
            case (csr_operation)
                3'b001, 3'b101: begin // CSRRW[I]
                    write_requested = 1'b1;
                    write_value = csr_source;
                end
                3'b010, 3'b110: begin // CSRRS[I]
                    write_requested = (csr_source != 32'b0);
                    write_value = old_value | csr_source;
                end
                3'b011, 3'b111: begin // CSRRC[I]
                    write_requested = (csr_source != 32'b0);
                    write_value = old_value & ~csr_source;
                end
                default: write_requested = 1'b0;
            endcase
            write_illegal = write_requested && !csr_is_writable;
            write_requested = write_requested && csr_is_writable;
        end
        read_value = old_value;
    end

    always_ff @(posedge clk) begin
        if (reset) begin
            mstatus <= 32'h0000_1800;
            mie <= 32'b0;
            mtvec <= 32'b0;
            mscratch <= 32'b0;
            mepc <= 32'b0;
            mcause <= 32'b0;
            mtval <= 32'b0;
            fcsr <= 32'b0;
            mcycle <= 64'b0;
        end else begin
            mcycle <= mcycle + 64'd1;
            if (trap_enter) begin
                mepc <= {trap_pc[31:1], 1'b0};
                mcause <= trap_cause;
                mtval <= trap_value;
                mstatus[7] <= mstatus[3];
                mstatus[3] <= 1'b0;
                mstatus[12:11] <= 2'b11;
            end else if (machine_return) begin
                mstatus[3] <= mstatus[7];
                mstatus[7] <= 1'b1;
                mstatus[12:11] <= 2'b00;
            end else if (write_enable && write_requested) begin
                case (csr_address)
                    12'h001: fcsr[4:0] <= write_value[4:0];
                    12'h002: fcsr[7:5] <= write_value[2:0];
                    12'h003: fcsr[7:0] <= write_value[7:0];
                    12'h300: mstatus <= write_value;
                    12'h304: mie <= write_value;
                    12'h305: mtvec <= {write_value[31:2],
                                       (write_value[1:0] <= 2'b01)
                                       ? write_value[1:0] : 2'b00};
                    12'h340: mscratch <= write_value;
                    12'h341: mepc <= {write_value[31:1], 1'b0};
                    12'h342: mcause <= write_value;
                    12'h343: mtval <= write_value;
                    default: begin end
                endcase
            end
            if (fp_flags_write_enable)
                fcsr[4:0] <= fcsr[4:0] | fp_flags;
        end
    end

endmodule
