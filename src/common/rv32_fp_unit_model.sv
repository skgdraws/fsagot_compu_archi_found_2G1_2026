// Modelo de simulacion de operaciones RV32F/D sobre host real/shortreal.
// No es sintetizable ni bit-exacto IEEE-754: la aritmetica y el redondeo
// dependen del simulador. Los flags NV y DZ se modelan para casos comunes.
module rv32_fp_unit_model (
    input  logic [31:0] instruction,
    input  logic [63:0] source_a,
    input  logic [63:0] source_b,
    input  logic [63:0] source_c,
    input  logic [31:0] integer_source_a,
    input  logic [2:0]  frm,
    output logic [63:0] result,
    output logic [31:0] integer_result,
    output logic [4:0]  exception_flags,
    output logic        writes_fp,
    output logic        writes_integer,
    output logic        valid
);

    shortreal a_single, b_single, c_single, result_single;
    real a_double, b_double, c_double, result_double;
    real converted_value;
    logic single_format;
    logic [6:0] operation;
    logic [2:0] round_mode;
    logic [31:0] a_single_bits, b_single_bits, c_single_bits;
    logic [31:0] rounded_word;
    logic conversion_unsigned;

    function automatic real round_to_real(
        input real value,
        input logic [2:0] mode
    );
        real magnitude;
        real integral_part;
        real fraction;
        real rounded_magnitude;
        real sign_value;
        begin
            magnitude = (value < 0.0) ? -value : value;
            integral_part = $floor(magnitude);
            fraction = magnitude - integral_part;
            sign_value = (value < 0.0) ? -1.0 : 1.0;
            case (mode)
                3'b001: rounded_magnitude = integral_part; // RTZ
                3'b010: rounded_magnitude = (value < 0.0 &&
                                             fraction != 0.0)
                                            ? integral_part + 1.0
                                            : integral_part; // RDN
                3'b011: rounded_magnitude = (value > 0.0 &&
                                             fraction != 0.0)
                                            ? integral_part + 1.0
                                            : integral_part; // RUP
                3'b100: rounded_magnitude = (fraction >= 0.5)
                                            ? integral_part + 1.0
                                            : integral_part; // RMM
                default: begin // RNE
                    if (fraction > 0.5)
                        rounded_magnitude = integral_part + 1.0;
                    else if (fraction < 0.5)
                        rounded_magnitude = integral_part;
                    else if ((integral_part -
                              (2.0 * $floor(integral_part / 2.0))) != 0.0)
                        rounded_magnitude = integral_part + 1.0;
                    else
                        rounded_magnitude = integral_part;
                end
            endcase
            round_to_real = sign_value * rounded_magnitude;
        end
    endfunction

    function automatic logic [31:0] convert_to_word(
        input real value,
        input logic is_unsigned,
        input logic [2:0] mode,
        input logic value_is_nan
    );
        real rounded;
        integer low_part;
        begin
            if (value_is_nan) begin
                convert_to_word = is_unsigned ? 32'hFFFF_FFFF
                                              : 32'h7FFF_FFFF;
            end else if (value >= 4294967296.0) begin
                convert_to_word = is_unsigned ? 32'hFFFF_FFFF
                                              : 32'h7FFF_FFFF;
            end else if (value <= -4294967296.0) begin
                convert_to_word = is_unsigned ? 32'b0 : 32'h8000_0000;
            end else begin
                rounded = round_to_real(value, mode);
                if (is_unsigned) begin
                if (rounded < 0.0)
                    convert_to_word = 32'b0;
                else if (rounded >= 4294967296.0)
                    convert_to_word = 32'hFFFF_FFFF;
                else if (rounded >= 2147483648.0) begin
                    low_part = $rtoi(rounded - 2147483648.0);
                    convert_to_word = {1'b1, low_part[30:0]};
                end else begin
                    low_part = $rtoi(rounded);
                    convert_to_word = low_part;
                end
                end else if (rounded >= 2147483648.0) begin
                    convert_to_word = 32'h7FFF_FFFF;
                end else if (rounded < -2147483648.0) begin
                    convert_to_word = 32'h8000_0000;
                end else begin
                    low_part = $rtoi(rounded);
                    convert_to_word = low_part;
                end
            end
        end
    endfunction

    function automatic logic conversion_is_invalid(
        input real value,
        input logic is_unsigned,
        input logic [2:0] mode,
        input logic value_is_nan
    );
        real rounded;
        begin
            if (value_is_nan)
                conversion_is_invalid = 1'b1;
            else if ((value >= 4294967296.0) ||
                     (value <= -4294967296.0))
                conversion_is_invalid = 1'b1;
            else begin
                rounded = round_to_real(value, mode);
                if (is_unsigned)
                    conversion_is_invalid = (rounded < 0.0) ||
                                            (rounded >= 4294967296.0);
                else
                    conversion_is_invalid = (rounded >= 2147483648.0) ||
                                            (rounded < -2147483648.0);
            end
        end
    endfunction

    function automatic logic is_nan_single(input logic [31:0] bits);
        is_nan_single = (bits[30:23] == 8'hFF) && (bits[22:0] != 0);
    endfunction

    function automatic logic is_signaling_nan_single(input logic [31:0] bits);
        is_signaling_nan_single = is_nan_single(bits) && !bits[22];
    endfunction

    function automatic logic is_infinite_single(input logic [31:0] bits);
        is_infinite_single = (bits[30:23] == 8'hFF) &&
                             (bits[22:0] == 0);
    endfunction

    function automatic logic is_nan_double(input logic [63:0] bits);
        is_nan_double = (bits[62:52] == 11'h7FF) && (bits[51:0] != 0);
    endfunction

    function automatic logic is_signaling_nan_double(input logic [63:0] bits);
        is_signaling_nan_double = is_nan_double(bits) && !bits[51];
    endfunction

    function automatic logic is_infinite_double(input logic [63:0] bits);
        is_infinite_double = (bits[62:52] == 11'h7FF) &&
                             (bits[51:0] == 0);
    endfunction

    function automatic logic [31:0] minmax_single_bits(
        input logic [31:0] left_bits,
        input logic [31:0] right_bits,
        input logic choose_max
    );
        shortreal left_value, right_value;
        begin
            left_value = $bitstoshortreal(left_bits);
            right_value = $bitstoshortreal(right_bits);
            if (is_nan_single(left_bits) && is_nan_single(right_bits))
                minmax_single_bits = 32'h7FC0_0000;
            else if (is_nan_single(left_bits))
                minmax_single_bits = right_bits;
            else if (is_nan_single(right_bits))
                minmax_single_bits = left_bits;
            else if ((left_bits[30:0] == 0) && (right_bits[30:0] == 0))
                minmax_single_bits = {choose_max
                    ? (left_bits[31] & right_bits[31])
                    : (left_bits[31] | right_bits[31]), 31'b0};
            else if ((choose_max && (left_value > right_value)) ||
                     (!choose_max && (left_value < right_value)))
                minmax_single_bits = left_bits;
            else
                minmax_single_bits = right_bits;
        end
    endfunction

    function automatic logic [63:0] minmax_double_bits(
        input logic [63:0] left_bits,
        input logic [63:0] right_bits,
        input logic choose_max
    );
        real left_value, right_value;
        begin
            left_value = $bitstoreal(left_bits);
            right_value = $bitstoreal(right_bits);
            if (is_nan_double(left_bits) && is_nan_double(right_bits))
                minmax_double_bits = 64'h7FF8_0000_0000_0000;
            else if (is_nan_double(left_bits))
                minmax_double_bits = right_bits;
            else if (is_nan_double(right_bits))
                minmax_double_bits = left_bits;
            else if ((left_bits[62:0] == 0) && (right_bits[62:0] == 0))
                minmax_double_bits = {choose_max
                    ? (left_bits[63] & right_bits[63])
                    : (left_bits[63] | right_bits[63]), 63'b0};
            else if ((choose_max && (left_value > right_value)) ||
                     (!choose_max && (left_value < right_value)))
                minmax_double_bits = left_bits;
            else
                minmax_double_bits = right_bits;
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
        exception_flags = 5'b0;
        valid = 1'b0;
        single_format = 1'b0;
        converted_value = 0.0;
        a_single_bits = (source_a[63:32] == 32'hFFFF_FFFF)
                      ? source_a[31:0] : 32'h7FC0_0000;
        b_single_bits = (source_b[63:32] == 32'hFFFF_FFFF)
                      ? source_b[31:0] : 32'h7FC0_0000;
        c_single_bits = (source_c[63:32] == 32'hFFFF_FFFF)
                      ? source_c[31:0] : 32'h7FC0_0000;
        a_single = $bitstoshortreal(a_single_bits);
        b_single = $bitstoshortreal(b_single_bits);
        c_single = $bitstoshortreal(c_single_bits);
        result_single = 0.0;
        a_double = $bitstoreal(source_a);
        b_double = $bitstoreal(source_b);
        c_double = $bitstoreal(source_c);
        result_double = 0.0;
        rounded_word = 32'b0;
        conversion_unsigned = 1'b0;

        if ((instruction[6:0] == 7'b1000011) ||
            (instruction[6:0] == 7'b1000111) ||
            (instruction[6:0] == 7'b1001011) ||
            (instruction[6:0] == 7'b1001111)) begin
            single_format = (instruction[26:25] == 2'b00);
            if ((instruction[26:25] == 2'b00) ||
                (instruction[26:25] == 2'b01)) begin
                valid = (round_mode <= 3'b100);
                if (single_format)
                    exception_flags[4] = is_signaling_nan_single(a_single_bits) ||
                                         is_signaling_nan_single(b_single_bits) ||
                                         is_signaling_nan_single(c_single_bits);
                else
                    exception_flags[4] = is_signaling_nan_double(source_a) ||
                                         is_signaling_nan_double(source_b) ||
                                         is_signaling_nan_double(source_c);
                if (single_format &&
                    ((is_infinite_single(a_single_bits) &&
                      (b_single_bits[30:0] == 0)) ||
                     (is_infinite_single(b_single_bits) &&
                      (a_single_bits[30:0] == 0))))
                    exception_flags[4] = 1'b1;
                if (!single_format &&
                    ((is_infinite_double(source_a) &&
                      (source_b[62:0] == 0)) ||
                     (is_infinite_double(source_b) &&
                      (source_a[62:0] == 0))))
                    exception_flags[4] = 1'b1;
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
                    if ((operation == 7'b0000000) ||
                        (operation == 7'b0000001) ||
                        (operation == 7'b0000100) ||
                        (operation == 7'b0000101) ||
                        (operation == 7'b0001000) ||
                        (operation == 7'b0001001) ||
                        (operation == 7'b0001100) ||
                        (operation == 7'b0001101) ||
                        (operation == 7'b0101100) ||
                        (operation == 7'b0101101))
                        valid = (round_mode <= 3'b100);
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
                            if (is_signaling_nan_single(a_single_bits) ||
                                is_signaling_nan_single(b_single_bits) ||
                                ((instruction[14:12] != 3'b010) &&
                                 (is_nan_single(a_single_bits) ||
                                  is_nan_single(b_single_bits))))
                                exception_flags[4] = 1'b1;
                            case (instruction[14:12])
                                3'b000: integer_result =
                                    !is_nan_single(a_single_bits) &&
                                    !is_nan_single(b_single_bits) &&
                                    (a_single <= b_single);
                                3'b001: integer_result =
                                    !is_nan_single(a_single_bits) &&
                                    !is_nan_single(b_single_bits) &&
                                    (a_single < b_single);
                                3'b010: integer_result =
                                    !is_nan_single(a_single_bits) &&
                                    !is_nan_single(b_single_bits) &&
                                    (a_single == b_single);
                                default: integer_result = 32'b0;
                            endcase
                        end else begin
                            if (is_signaling_nan_double(source_a) ||
                                is_signaling_nan_double(source_b) ||
                                ((instruction[14:12] != 3'b010) &&
                                 (is_nan_double(source_a) ||
                                  is_nan_double(source_b))))
                                exception_flags[4] = 1'b1;
                            case (instruction[14:12])
                                3'b000: integer_result =
                                    !is_nan_double(source_a) &&
                                    !is_nan_double(source_b) &&
                                    (a_double <= b_double);
                                3'b001: integer_result =
                                    !is_nan_double(source_a) &&
                                    !is_nan_double(source_b) &&
                                    (a_double < b_double);
                                3'b010: integer_result =
                                    !is_nan_double(source_a) &&
                                    !is_nan_double(source_b) &&
                                    (a_double == b_double);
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
                                    {b_single_bits[31], a_single_bits[30:0]}};
                                3'b001: result = {32'hFFFF_FFFF,
                                    {~b_single_bits[31], a_single_bits[30:0]}};
                                3'b010: result = {32'hFFFF_FFFF,
                                    {a_single_bits[31] ^ b_single_bits[31],
                                     a_single_bits[30:0]}};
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
                        if ((operation == 7'b0010100) &&
                            (is_signaling_nan_single(a_single_bits) ||
                             is_signaling_nan_single(b_single_bits)))
                            exception_flags[4] = 1'b1;
                        if ((operation == 7'b0000000) &&
                            is_infinite_single(a_single_bits) &&
                            is_infinite_single(b_single_bits) &&
                            (a_single_bits[31] != b_single_bits[31]))
                            exception_flags[4] = 1'b1;
                        if ((operation == 7'b0000100) &&
                            is_infinite_single(a_single_bits) &&
                            is_infinite_single(b_single_bits) &&
                            (a_single_bits[31] == b_single_bits[31]))
                            exception_flags[4] = 1'b1;
                        if ((operation == 7'b0001000) &&
                            ((is_infinite_single(a_single_bits) &&
                              (b_single_bits[30:0] == 0)) ||
                             (is_infinite_single(b_single_bits) &&
                              (a_single_bits[30:0] == 0))))
                            exception_flags[4] = 1'b1;
                        if ((operation == 7'b0001100) &&
                            ((is_infinite_single(a_single_bits) &&
                              is_infinite_single(b_single_bits)) ||
                             ((a_single_bits[30:0] == 0) &&
                              (b_single_bits[30:0] == 0))))
                            exception_flags[4] = 1'b1;
                        if (((operation == 7'b0000000) ||
                             (operation == 7'b0000100) ||
                             (operation == 7'b0001000) ||
                             (operation == 7'b0001100) ||
                             (operation == 7'b0101100)) &&
                            (is_signaling_nan_single(a_single_bits) ||
                             is_signaling_nan_single(b_single_bits)))
                            exception_flags[4] = 1'b1;
                        case (operation)
                            7'b0000000: result_single = a_single + b_single;
                            7'b0000100: result_single = a_single - b_single;
                            7'b0001000: result_single = a_single * b_single;
                            7'b0001100: begin
                                if ($isunknown({a_single_bits, b_single_bits})) begin
                                    result_single =
                                        $bitstoshortreal(32'h7FC0_0000);
                                end else if (is_nan_single(a_single_bits) ||
                                             is_nan_single(b_single_bits)) begin
                                    exception_flags[4] =
                                        is_signaling_nan_single(a_single_bits) ||
                                        is_signaling_nan_single(b_single_bits);
                                    result_single =
                                        $bitstoshortreal(32'h7FC0_0000);
                                end else if ((b_single_bits[30:0] === 0) &&
                                    (a_single_bits[30:0] !== 0) &&
                                    !is_nan_single(a_single_bits)) begin
                                    if (a_single_bits[30:23] != 8'hFF)
                                        exception_flags[3] = 1'b1;
                                    result_single = $bitstoshortreal({
                                        a_single_bits[31], 8'hFF, 23'b0});
                                end else if ((b_single_bits[30:0] === 0) &&
                                             (a_single_bits[30:0] === 0)) begin
                                    exception_flags[4] = 1'b1;
                                    result_single = $bitstoshortreal(32'h7FC0_0000);
                                end else if (is_infinite_single(a_single_bits) &&
                                             is_infinite_single(b_single_bits)) begin
                                    exception_flags[4] = 1'b1;
                                    result_single = $bitstoshortreal(32'h7FC0_0000);
                                end else begin
                                    result_single = a_single / b_single;
                                end
                            end
                            7'b0101100: begin
                                result_single = $sqrt(a_single);
                                if (a_single < 0.0 &&
                                    !is_nan_single(a_single_bits))
                                    exception_flags[4] = 1'b1;
                            end
                            7'b0010100: begin
                                result = {32'hFFFF_FFFF,
                                    minmax_single_bits(a_single_bits,
                                        b_single_bits,
                                        instruction[14:12] == 3'b001)};
                            end
                            default: begin
                                valid = 1'b0;
                                writes_fp = 1'b0;
                            end
                        endcase
                        if (writes_fp && (operation != 7'b0010100))
                            result = {32'hFFFF_FFFF,
                                      $shortrealtobits(result_single)};
                    end else if (valid) begin
                        writes_fp = 1'b1;
                        if ((operation == 7'b0010101) &&
                            (is_signaling_nan_double(source_a) ||
                             is_signaling_nan_double(source_b)))
                            exception_flags[4] = 1'b1;
                            if ((operation == 7'b0000001) &&
                            is_infinite_double(source_a) &&
                            is_infinite_double(source_b) &&
                            (source_a[63] != source_b[63]))
                            exception_flags[4] = 1'b1;
                            if ((operation == 7'b0000101) &&
                            is_infinite_double(source_a) &&
                            is_infinite_double(source_b) &&
                            (source_a[63] == source_b[63]))
                            exception_flags[4] = 1'b1;
                            if ((operation == 7'b0001001) &&
                            ((is_infinite_double(source_a) &&
                              (source_b[62:0] == 0)) ||
                             (is_infinite_double(source_b) &&
                              (source_a[62:0] == 0))))
                            exception_flags[4] = 1'b1;
                            if ((operation == 7'b0001101) &&
                            ((is_infinite_double(source_a) &&
                              is_infinite_double(source_b)) ||
                             ((source_a[62:0] == 0) &&
                              (source_b[62:0] == 0))))
                            exception_flags[4] = 1'b1;
                            if (((operation == 7'b0000001) ||
                             (operation == 7'b0000101) ||
                             (operation == 7'b0001001) ||
                             (operation == 7'b0001101) ||
                             (operation == 7'b0101101)) &&
                            (is_signaling_nan_double(source_a) ||
                             is_signaling_nan_double(source_b)))
                            exception_flags[4] = 1'b1;
                        case (operation)
                            7'b0000001: result_double = a_double + b_double;
                            7'b0000101: result_double = a_double - b_double;
                            7'b0001001: result_double = a_double * b_double;
                            7'b0001101: begin
                                if ($isunknown({source_a, source_b})) begin
                                    result_double =
                                        $bitstoreal(64'h7FF8_0000_0000_0000);
                                end else if (is_nan_double(source_a) ||
                                             is_nan_double(source_b)) begin
                                    exception_flags[4] =
                                        is_signaling_nan_double(source_a) ||
                                        is_signaling_nan_double(source_b);
                                    result_double =
                                        $bitstoreal(64'h7FF8_0000_0000_0000);
                                end else if ((source_b[62:0] === 0) &&
                                    (source_a[62:0] !== 0) &&
                                    !is_nan_double(source_a)) begin
                                    if (source_a[62:52] != 11'h7FF)
                                        exception_flags[3] = 1'b1;
                                    result_double = $bitstoreal({
                                        source_a[63], 11'h7FF, 52'b0});
                                end else if ((source_b[62:0] === 0) &&
                                             (source_a[62:0] === 0)) begin
                                    exception_flags[4] = 1'b1;
                                    result_double =
                                        $bitstoreal(64'h7FF8_0000_0000_0000);
                                end else if (is_infinite_double(source_a) &&
                                             is_infinite_double(source_b)) begin
                                    exception_flags[4] = 1'b1;
                                    result_double =
                                        $bitstoreal(64'h7FF8_0000_0000_0000);
                                end else begin
                                    result_double = a_double / b_double;
                                end
                            end
                            7'b0101101: begin
                                result_double = $sqrt(a_double);
                                if (a_double < 0.0 &&
                                    !is_nan_double(source_a))
                                    exception_flags[4] = 1'b1;
                            end
                            7'b0010101: begin
                                result = minmax_double_bits(source_a,
                                    source_b, instruction[14:12] == 3'b001);
                            end
                            default: begin
                                valid = 1'b0;
                                writes_fp = 1'b0;
                            end
                        endcase
                        if (writes_fp && (operation != 7'b0010101))
                            result = $realtobits(result_double);
                    end
                end
                7'b1100000, 7'b1100001: begin // FCVT.W[U].S/D
                    single_format = !operation[0];
                    valid = (instruction[24:20] <= 5'd1) &&
                            (round_mode <= 3'b100);
                    writes_integer = valid;
                    if (valid) begin
                        if (single_format)
                            converted_value = a_single;
                        else
                            converted_value = a_double;
                        conversion_unsigned = instruction[20];
                        if (single_format) begin
                            exception_flags[4] = conversion_is_invalid(
                                converted_value, conversion_unsigned,
                                round_mode, is_nan_single(a_single_bits));
                            rounded_word = convert_to_word(converted_value,
                                conversion_unsigned, round_mode,
                                is_nan_single(a_single_bits));
                        end else begin
                            exception_flags[4] = conversion_is_invalid(
                                converted_value, conversion_unsigned,
                                round_mode, is_nan_double(source_a));
                            rounded_word = convert_to_word(converted_value,
                                conversion_unsigned, round_mode,
                                is_nan_double(source_a));
                        end
                        integer_result = rounded_word;
                    end
                end
                7'b1101000, 7'b1101001: begin // FCVT.S/D.W[U]
                    single_format = !operation[0];
                    valid = (instruction[24:20] <= 5'd1) &&
                            (round_mode <= 3'b100);
                    writes_fp = valid;
                    if (valid && single_format) begin
                        if (instruction[24:20] == 5'd0)
                            result_single = $itor($signed(integer_source_a));
                        else
                            result_single = integer_source_a[31]
                                ? ($itor(integer_source_a[30:0]) +
                                   2147483648.0)
                                : $itor(integer_source_a[30:0]);
                        result = {32'hFFFF_FFFF, $shortrealtobits(result_single)};
                    end else if (valid) begin
                        if (instruction[24:20] == 5'd0)
                            result_double = $itor($signed(integer_source_a));
                        else
                            result_double = integer_source_a[31]
                                ? ($itor(integer_source_a[30:0]) +
                                   2147483648.0)
                                : $itor(integer_source_a[30:0]);
                        result = $realtobits(result_double);
                    end
                end
                7'b0100000: begin // FCVT.S.D
                    valid = (instruction[24:20] == 5'd1) &&
                            (round_mode <= 3'b100);
                    writes_fp = valid;
                    if (valid) begin
                        result_single = a_double;
                        result = {32'hFFFF_FFFF, $shortrealtobits(result_single)};
                    end
                end
                7'b0100001: begin // FCVT.D.S
                    valid = (instruction[24:20] == 5'd0) &&
                            (round_mode <= 3'b100);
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
                            integer_result = classify_single(a_single_bits);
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
