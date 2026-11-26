// Modelo de simulacion de operaciones RV32F/D sobre host real/shortreal.
// No es sintetizable ni constituye una referencia IEEE-754 bit-exacta:
// usa redondeo del host y no modela flags fflags ni rounding modes completos.
module rv32_fp_unit_model (
    input  logic [31:0] instruction,
    input  logic [63:0] source_a,
    input  logic [63:0] source_b,
    input  logic [63:0] source_c,
    input  logic [31:0] integer_source_a,
    input  logic [2:0]  frm,
    output logic [63:0] result,
    output logic [31:0] integer_result,
    output logic        writes_fp,
    output logic        writes_integer,
    output logic        valid
);

    shortreal a_single, b_single, c_single, result_single;
    real a_double, b_double, c_double, result_double;
    real converted_value;
    integer rounded_integer;
    logic single_format;
    logic [6:0] operation;
    logic [2:0] round_mode;
    logic [31:0] classification;

    function automatic integer round_to_integer(
        input real value,
        input logic [2:0] mode
    );
        real truncated;
        real fraction;
        real absolute_fraction;
        integer base;
        begin
            base = $rtoi(value);
            truncated = $itor(base);
            fraction = value - truncated;
            absolute_fraction = (fraction < 0.0) ? -fraction : fraction;
            case (mode)
                3'b001: round_to_integer = base;
                3'b010: round_to_integer =
                    (fraction < 0.0) ? (base - 1) : base;
                3'b011: round_to_integer =
                    (fraction > 0.0) ? (base + 1) : base;
                3'b100: round_to_integer =
                    (absolute_fraction >= 0.5)
                    ? (base + ((fraction < 0.0) ? -1 : 1)) : base;
                default: begin
                    if (absolute_fraction > 0.5)
                        round_to_integer = base + ((fraction < 0.0) ? -1 : 1);
                    else if (absolute_fraction < 0.5)
                        round_to_integer = base;
                    else if (base[0])
                        round_to_integer = base + ((fraction < 0.0) ? -1 : 1);
                    else
                        round_to_integer = base;
                end
            endcase
        end
    endfunction

    function automatic logic [31:0] classify_single(input logic [31:0] bits);
        logic sign;
        logic [7:0] exponent;
        logic [22:0] fraction;
        begin
            sign = bits[31];
            exponent = bits[30:23];
            fraction = bits[22:0];
            classify_single = 32'b0;
            if (exponent == 8'hFF) begin
                if (fraction == 0)
                    classify_single[sign ? 0 : 7] = 1'b1;
                else
                    classify_single[fraction[22] ? 9 : 8] = 1'b1;
            end else if (exponent == 0) begin
                classify_single[(fraction == 0)
                    ? (sign ? 3 : 4) : (sign ? 2 : 5)] = 1'b1;
            end else begin
                classify_single[sign ? 1 : 6] = 1'b1;
            end
        end
    endfunction

    function automatic logic [31:0] classify_double(input logic [63:0] bits);
        logic sign;
        logic [10:0] exponent;
        logic [51:0] fraction;
        begin
            sign = bits[63];
            exponent = bits[62:52];
            fraction = bits[51:0];
            classify_double = 32'b0;
            if (exponent == 11'h7FF) begin
                if (fraction == 0)
                    classify_double[sign ? 0 : 7] = 1'b1;
                else
                    classify_double[fraction[51] ? 9 : 8] = 1'b1;
            end else if (exponent == 0) begin
                classify_double[(fraction == 0)
                    ? (sign ? 3 : 4) : (sign ? 2 : 5)] = 1'b1;
            end else begin
                classify_double[sign ? 1 : 6] = 1'b1;
            end
        end
    endfunction

    always_comb begin
        operation = instruction[31:25];
        round_mode = (instruction[14:12] == 3'b111)
                   ? frm : instruction[14:12];
        result = 64'b0;
        integer_result = 32'b0;
        writes_fp = 1'b0;
        writes_integer = 1'b0;
        valid = 1'b0;
        single_format = 1'b0;
        classification = 32'b0;
        converted_value = 0.0;
        rounded_integer = 0;
        a_single = $bitstoshortreal(source_a[31:0]);
        b_single = $bitstoshortreal(source_b[31:0]);
        c_single = $bitstoshortreal(source_c[31:0]);
        result_single = 0.0;
        a_double = $bitstoreal(source_a);
        b_double = $bitstoreal(source_b);
        c_double = $bitstoreal(source_c);
        result_double = 0.0;

        if ((instruction[6:0] == 7'b1000011) ||
            (instruction[6:0] == 7'b1000111) ||
            (instruction[6:0] == 7'b1001011) ||
            (instruction[6:0] == 7'b1001111)) begin
            single_format = (instruction[26:25] == 2'b00);
            if ((instruction[26:25] == 2'b00) ||
                (instruction[26:25] == 2'b01)) begin
                valid = 1'b1;
                writes_fp = 1'b1;
                if (single_format) begin
                    case (instruction[6:0])
                        7'b1000011: result_single = a_single * b_single + c_single;
                        7'b1000111: result_single = a_single * b_single - c_single;
                        7'b1001011: result_single = -(a_single * b_single) + c_single;
                        7'b1001111: result_single = -(a_single * b_single) - c_single;
                        default: result_single = 0.0;
                    endcase
                    result = {32'hFFFF_FFFF, $shortrealtobits(result_single)};
                end else begin
                    case (instruction[6:0])
                        7'b1000011: result_double = a_double * b_double + c_double;
                        7'b1000111: result_double = a_double * b_double - c_double;
                        7'b1001011: result_double = -(a_double * b_double) + c_double;
                        7'b1001111: result_double = -(a_double * b_double) - c_double;
                        default: result_double = 0.0;
                    endcase
                    result = $realtobits(result_double);
                end
            end
        end else if (instruction[6:0] == 7'b1010011) begin
            case (operation)
                7'b0000000, 7'b0000001,
                7'b0000100, 7'b0000101,
                7'b0001000, 7'b0001001,
                7'b0001100, 7'b0001101,
                7'b0101100, 7'b0101101,
                7'b0010000, 7'b0010001,
                7'b0010100, 7'b0010101,
                7'b1010000, 7'b1010001: begin
                    single_format = !operation[0];
                    valid = 1'b1;
                    if ((operation == 7'b0101100 ||
                         operation == 7'b0101101) &&
                        (instruction[24:20] != 5'd0))
                        valid = 1'b0;
                    if ((operation == 7'b0010000 ||
                         operation == 7'b0010001) &&
                        instruction[14:12] > 3'b010)
                        valid = 1'b0;
                    if ((operation == 7'b0010100 ||
                         operation == 7'b0010101) &&
                        instruction[14:12] > 3'b001)
                        valid = 1'b0;
                    if ((operation == 7'b1010000 ||
                         operation == 7'b1010001) &&
                        instruction[14:12] > 3'b010)
                        valid = 1'b0;

                    if (valid && ((operation == 7'b1010000) ||
                                  (operation == 7'b1010001))) begin
                        writes_integer = 1'b1;
                        if (single_format) begin
                            case (instruction[14:12])
                                3'b000: integer_result = (a_single <= b_single);
                                3'b001: integer_result = (a_single < b_single);
                                3'b010: integer_result = (a_single == b_single);
                                default: integer_result = 32'b0;
                            endcase
                        end else begin
                            case (instruction[14:12])
                                3'b000: integer_result = (a_double <= b_double);
                                3'b001: integer_result = (a_double < b_double);
                                3'b010: integer_result = (a_double == b_double);
                                default: integer_result = 32'b0;
                            endcase
                        end
                    end else if (valid &&
                                 ((operation == 7'b0010000) ||
                                  (operation == 7'b0010001))) begin
                        writes_fp = 1'b1;
                        if (single_format) begin
                            case (instruction[14:12])
                                3'b000: result = {32'hFFFF_FFFF,
                                    {source_b[31], source_a[30:0]}};
                                3'b001: result = {32'hFFFF_FFFF,
                                    {~source_b[31], source_a[30:0]}};
                                3'b010: result = {32'hFFFF_FFFF,
                                    {source_a[31] ^ source_b[31], source_a[30:0]}};
                                default: begin valid = 1'b0; writes_fp = 1'b0; end
                            endcase
                        end else begin
                            case (instruction[14:12])
                                3'b000: result = {source_b[63], source_a[62:0]};
                                3'b001: result = {~source_b[63], source_a[62:0]};
                                3'b010: result = {source_a[63] ^ source_b[63],
                                                  source_a[62:0]};
                                default: begin valid = 1'b0; writes_fp = 1'b0; end
                            endcase
                        end
                    end else if (valid && single_format) begin
                        writes_fp = 1'b1;
                        case (operation)
                            7'b0000000: result_single = a_single + b_single;
                            7'b0000100: result_single = a_single - b_single;
                            7'b0001000: result_single = a_single * b_single;
                            7'b0001100: result_single = a_single / b_single;
                            7'b0101100: result_single = $sqrt(a_single);
                            7'b0010100: begin
                                if (instruction[14:12] == 3'b000)
                                    result_single = (a_single < b_single)
                                        ? a_single : b_single;
                                else
                                    result_single = (a_single > b_single)
                                        ? a_single : b_single;
                            end
                            default: begin
                                valid = 1'b0;
                                writes_fp = 1'b0;
                            end
                        endcase
                        if (writes_fp)
                            result = {32'hFFFF_FFFF,
                                      $shortrealtobits(result_single)};
                    end else if (valid) begin
                        writes_fp = 1'b1;
                        case (operation)
                            7'b0000001: result_double = a_double + b_double;
                            7'b0000101: result_double = a_double - b_double;
                            7'b0001001: result_double = a_double * b_double;
                            7'b0001101: result_double = a_double / b_double;
                            7'b0101101: result_double = $sqrt(a_double);
                            7'b0010101: begin
                                if (instruction[14:12] == 3'b000)
                                    result_double = (a_double < b_double)
                                        ? a_double : b_double;
                                else
                                    result_double = (a_double > b_double)
                                        ? a_double : b_double;
                            end
                            default: begin
                                valid = 1'b0;
                                writes_fp = 1'b0;
                            end
                        endcase
                        if (writes_fp)
                            result = $realtobits(result_double);
                    end
                end
                7'b1100000, 7'b1100001: begin // FCVT.W[U].S/D
                    single_format = !operation[0];
                    valid = (instruction[24:20] <= 5'd1);
                    writes_integer = valid;
                    if (valid) begin
                        if (single_format)
                            converted_value = a_single;
                        else
                            converted_value = a_double;
                        rounded_integer = round_to_integer(
                            converted_value, round_mode);
                        integer_result = rounded_integer;
                    end
                end
                7'b1101000, 7'b1101001: begin // FCVT.S/D.W[U]
                    single_format = !operation[0];
                    valid = (instruction[24:20] <= 5'd1);
                    writes_fp = valid;
                    if (valid && single_format) begin
                        if (instruction[24:20] == 5'd0)
                            result_single = $itor($signed(integer_source_a));
                        else
                            result_single = $itor($unsigned(integer_source_a));
                        result = {32'hFFFF_FFFF, $shortrealtobits(result_single)};
                    end else if (valid) begin
                        if (instruction[24:20] == 5'd0)
                            result_double = $itor($signed(integer_source_a));
                        else
                            result_double = $itor($unsigned(integer_source_a));
                        result = $realtobits(result_double);
                    end
                end
                7'b0100000: begin // FCVT.S.D
                    valid = (instruction[24:20] == 5'd1);
                    writes_fp = valid;
                    if (valid) begin
                        result_single = a_double;
                        result = {32'hFFFF_FFFF, $shortrealtobits(result_single)};
                    end
                end
                7'b0100001: begin // FCVT.D.S
                    valid = (instruction[24:20] == 5'd0);
                    writes_fp = valid;
                    if (valid) begin
                        result_double = a_single;
                        result = $realtobits(result_double);
                    end
                end
                7'b1110000, 7'b1110001: begin // FMV.X.W / FCLASS.S/D
                    single_format = !operation[0];
                    if ((instruction[24:20] == 5'd0) &&
                        (instruction[14:12] == 3'b000 ||
                         instruction[14:12] == 3'b001) &&
                        (single_format || instruction[14:12] == 3'b001)) begin
                        valid = 1'b1;
                        writes_integer = 1'b1;
                        if (instruction[14:12] == 3'b000)
                            integer_result = source_a[31:0];
                        else if (single_format)
                            integer_result = classify_single(source_a[31:0]);
                        else
                            integer_result = classify_double(source_a);
                    end
                end
                7'b1111000, 7'b1111001: begin // FMV.W.X / FMV.D.X
                    single_format = !operation[0];
                    valid = (instruction[24:20] == 5'd0) &&
                            (instruction[14:12] == 3'b000);
                    writes_fp = valid;
                    if (valid && single_format)
                        result = {32'hFFFF_FFFF, integer_source_a};
                    else if (valid)
                        result = {32'b0, integer_source_a};
                end
                default: valid = 1'b0;
            endcase
        end
    end

endmodule
