// Atomic word-operation datapath for one local memory/hart.
// LR/SC reservation tracking remains in the core; this module selects AMO data.
module rv32_atomic_alu (
    input  logic [4:0]  funct5,
    input  logic [31:0] memory_value,
    input  logic [31:0] source_value,
    output logic [31:0] result,
    output logic        supported
);

    always_comb begin
        supported = 1'b1;
        case (funct5)
            5'b00000: result = memory_value + source_value; // AMOADD.W
            5'b00001: result = source_value;               // AMOSWAP.W
            5'b00100: result = memory_value ^ source_value; // AMOXOR.W
            5'b01100: result = memory_value & source_value; // AMOAND.W
            5'b01000: result = memory_value | source_value; // AMOOR.W
            5'b10000: result =
                ($signed(memory_value) < $signed(source_value))
                ? memory_value : source_value;              // AMOMIN.W
            5'b10100: result =
                ($signed(memory_value) > $signed(source_value))
                ? memory_value : source_value;              // AMOMAX.W
            5'b11000: result =
                (memory_value < source_value) ? memory_value : source_value;
            5'b11100: result =
                (memory_value > source_value) ? memory_value : source_value;
            default: begin
                result = 32'b0;
                supported = 1'b0;
            end
        endcase
    end

endmodule
