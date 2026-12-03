// Banco de 32 registros de punto flotante de 64 bits (f0-f31).
// Tres puertos de lectura permiten instrucciones fused multiply-add.
module rv32_fp_register_file (
    input  logic        clk,
    input  logic        reset,
    input  logic [4:0]  rs1_addr,
    input  logic [4:0]  rs2_addr,
    input  logic [4:0]  rs3_addr,
    output logic [63:0] rs1_data,
    output logic [63:0] rs2_data,
    output logic [63:0] rs3_data,
    input  logic        rd_write_enable,
    input  logic [4:0]  rd_addr,
    input  logic [63:0] rd_data
);

    logic [63:0] registers [0:31];
    integer index;

    always_ff @(posedge clk) begin
        if (reset) begin
            for (index = 0; index < 32; index = index + 1)
                registers[index] <= 64'b0;
        end else if (rd_write_enable) begin
            registers[rd_addr] <= rd_data;
        end
    end

    always_comb begin
        rs1_data = registers[rs1_addr];
        rs2_data = registers[rs2_addr];
        rs3_data = registers[rs3_addr];
    end

endmodule
