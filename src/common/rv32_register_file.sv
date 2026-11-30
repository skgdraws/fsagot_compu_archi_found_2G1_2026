// Banco de registros enteros RV32I: dos puertos de lectura y uno de escritura.
module rv32_register_file (
    input  logic        clk,
    input  logic        reset,
    input  logic [4:0]  rs1_addr,
    input  logic [4:0]  rs2_addr,
    output logic [31:0] rs1_data,
    output logic [31:0] rs2_data,
    input  logic        rd_write_enable,
    input  logic [4:0]  rd_addr,
    input  logic [31:0] rd_data
);

    logic [31:0] registers [1:31];
    integer index;

    always_ff @(posedge clk) begin
        if (reset) begin
            for (index = 1; index < 32; index = index + 1)
                registers[index] <= 32'b0;
        end else if (rd_write_enable && (rd_addr != 5'd0)) begin
            registers[rd_addr] <= rd_data;
        end
    end

    // x0 esta cableado a cero, incluso cuando se intenta escribir en el.
    always_comb begin
        rs1_data = (rs1_addr == 5'd0) ? 32'b0 : registers[rs1_addr];
        rs2_data = (rs2_addr == 5'd0) ? 32'b0 : registers[rs2_addr];
    end

endmodule
