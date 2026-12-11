module matrix_multiplier_uart #(
    parameter integer CLOCK_HZ = 50_000_000,
    parameter integer BAUD_RATE = 115_200,
    parameter bit USE_DISTRIBUTED_MAC = 1'b0
) (
    input  logic clk, rst_n,
    input  logic uart_rx,
    output logic uart_tx
);
    localparam integer DATA_WIDTH = 16;
    localparam integer ACC_WIDTH = 2*DATA_WIDTH + 3;
    localparam integer DECIMAL_DIGITS = 11;
    localparam integer BINARY_COUNT_WIDTH = $clog2(ACC_WIDTH+1);
    localparam integer CLKS_PER_BIT = (CLOCK_HZ + BAUD_RATE / 2) / BAUD_RATE;
    localparam logic [7:0] CR = 8'h0d, LF = 8'h0a;
    localparam STARTUP_TEXT = {
        "Send matrix A, then matrix B. Both must be the same size (3, 5, or 7).", CR, LF,
        "Example matrix format [[1,2,3],[4,5,6],[7,8,9]]", CR, LF,
        "Use integers from -32768 to 32767. Press Enter after each matrix.", CR, LF
    };
    localparam integer STARTUP_LENGTH = $bits(STARTUP_TEXT) / 8;
    localparam integer STARTUP_INDEX_WIDTH = $clog2(STARTUP_LENGTH);

    logic [1:0] reset_sync;
    logic core_rst_n;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n)
            reset_sync <= '0;
        else
            reset_sync <= {reset_sync[0], 1'b1};
    end
    assign core_rst_n = reset_sync[1];

    logic [7:0] rx_data, tx_data;
    logic rx_valid, rx_error, tx_valid, tx_ready;
    uart_8n1 #(.CLKS_PER_BIT(CLKS_PER_BIT)) serial_port (
        .clk, .rst_n(core_rst_n), .rx(uart_rx), .rx_data, .rx_valid, .rx_error,
        .tx(uart_tx), .tx_data, .tx_valid, .tx_ready
    );

    typedef enum logic [4:0] {
        RECEIVE, LAUNCH, WAIT_RESULT, OPEN_RESULT, OPEN_ROW,
        LOAD_VALUE, CONVERT_VALUE, SEND_SIGN, SEND_DIGIT,
        NEXT_ELEMENT, CLOSE_ROW, NEXT_ROW, CLOSE_RESULT,
        SEND_CR, SEND_LF, SEND_ERROR, DISCARD_LINE, SEND_STARTUP
    } state_t;
    typedef enum logic [2:0] {
        EXPECT_MATRIX, EXPECT_ROW, EXPECT_VALUE, EXPECT_DIGIT,
        IN_NUMBER, AFTER_NUMBER, AFTER_ROW
    } parse_state_t;
    state_t state;
    parse_state_t parse_state;

    logic loading_b, input_negative;
    logic [2:0] n, wr_row, wr_col, rd_row, rd_col;
    logic [15:0] magnitude;
    logic [19:0] next_magnitude;
    logic whitespace, digit, parse_byte, syntax_error, write_value;
    logic infer_width, row_width_valid, more_columns, number_state;
    logic signed [DATA_WIDTH-1:0] input_value;
    logic signed [ACC_WIDTH-1:0] result;
    logic start, a_we, b_we, multiplier_done;

    assign whitespace = rx_data == " " || rx_data == 8'h09 || rx_data == CR || rx_data == LF;
    assign digit = (rx_data >= "0" && rx_data <= "9");
    assign next_magnitude = 20'd10 * {4'b0, magnitude} + {16'b0, rx_data[3:0]};
    assign infer_width = !loading_b && wr_row == 0;
    assign row_width_valid = infer_width
        ? (wr_col == 3'd2 || wr_col == 3'd4 || wr_col == 3'd6)
        : (wr_col == n - 3'd1);
    assign more_columns = infer_width ? (wr_col < 3'd6) : (wr_col < n - 3'd1);
    assign number_state = (parse_state == IN_NUMBER || parse_state == AFTER_NUMBER);
    assign parse_byte = rx_valid && (!whitespace || parse_state == IN_NUMBER || parse_state == EXPECT_DIGIT);

    always_comb begin
        syntax_error = 1'b0;
        case (parse_state)
            EXPECT_MATRIX: syntax_error = (rx_data != "[");
            EXPECT_ROW:    syntax_error = (rx_data != "[");
            EXPECT_VALUE:  syntax_error = !digit && rx_data != "-";
            EXPECT_DIGIT:  syntax_error = !digit;
            IN_NUMBER, AFTER_NUMBER: begin
                if (parse_state == IN_NUMBER && digit)
                    syntax_error = next_magnitude > (input_negative ? 20'd32768 : 20'd32767);
                else if (rx_data == ",")
                    syntax_error = !more_columns;
                else if (rx_data == "]")
                    syntax_error = !row_width_valid;
                else
                    syntax_error = !whitespace;
            end
            AFTER_ROW: begin
                if (rx_data == ",")
                    syntax_error = (wr_row >= n - 3'd1);
                else
                    syntax_error = (rx_data != "]" || wr_row != n - 3'd1);
            end
            default: syntax_error = 1'b1;
        endcase
    end

    // Write a parsed element on the same edge that consumes its delimiter.
    assign write_value = (state == RECEIVE) && parse_byte && !syntax_error
                         && number_state && (rx_data == "," || rx_data == "]");
    assign input_value = input_negative ? -$signed(magnitude) : $signed(magnitude);
    assign a_we = write_value && !loading_b;
    assign b_we = write_value && loading_b;
    assign start = (state == LAUNCH);

    generate
        if (USE_DISTRIBUTED_MAC) begin : g_distributed
            matrix_distributed_mac_3x3 #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) multiplier (
                .clk, .rst_n(core_rst_n), .start, .matrix_size(n), .a_we, .b_we,
                .wr_row, .wr_col, .a_data(input_value), .b_data(input_value),
                .rd_row, .rd_col, .c_data(result), .busy(), .done(multiplier_done)
            );
        end else begin : g_systolic
            matrix_systolic_3x3 #(.DATA_WIDTH(DATA_WIDTH), .ACC_WIDTH(ACC_WIDTH)) multiplier (
                .clk, .rst_n(core_rst_n), .start, .matrix_size(n), .a_we, .b_we,
                .wr_row, .wr_col, .a_data(input_value), .b_data(input_value),
                .rd_row, .rd_col, .c_data(result), .busy(), .done(multiplier_done)
            );
        end
    endgenerate

    logic result_negative, leading_zero;
    logic [ACC_WIDTH-1:0] binary_value;
    logic [BINARY_COUNT_WIDTH-1:0] bits_left;
    logic [4*DECIMAL_DIGITS-1:0] bcd, adjusted_bcd;
    logic [3:0] digit_index, output_digit;
    logic [STARTUP_INDEX_WIDTH-1:0] startup_index;
    logic [2:0] error_index;
    logic error_line_ended;

    // One binary-to-BCD shift per clock. Add 3 to each digit of 5 or more.
    always_comb begin
        adjusted_bcd = bcd;
        for (integer i=0; i<DECIMAL_DIGITS; i=i+1)
            if (bcd[4*i +: 4] >= 4'd5)
                adjusted_bcd[4*i +: 4] = bcd[4*i +: 4] + 4'd3;
    end
    assign output_digit = bcd[4*digit_index +: 4];

    always_comb begin
        tx_valid = 1'b1;
        tx_data = '0;
        case (state)
            SEND_STARTUP: tx_data = STARTUP_TEXT[8*startup_index +: 8];
            OPEN_RESULT, OPEN_ROW: tx_data = "[";
            CLOSE_RESULT, CLOSE_ROW: tx_data = "]";
            NEXT_ELEMENT, NEXT_ROW: tx_data = ",";
            SEND_SIGN: tx_data = "-";
            SEND_DIGIT: begin
                tx_valid = !leading_zero || output_digit != 0 || digit_index == 0;
                tx_data = "0" + {4'b0, output_digit};
            end
            SEND_CR: tx_data = CR;
            SEND_LF: tx_data = LF;
            SEND_ERROR: begin
                case (error_index)
                    0: tx_data = "E";
                    1, 2: tx_data = "R";
                    3: tx_data = CR;
                    default: tx_data = LF;
                endcase
            end
            default: tx_valid = 1'b0;
        endcase
    end

    always_ff @(posedge clk) begin
        if (!core_rst_n) begin
            state <= SEND_STARTUP;
            startup_index <= STARTUP_INDEX_WIDTH'(STARTUP_LENGTH - 1);
            parse_state <= EXPECT_MATRIX;
            loading_b <= 1'b0;
            input_negative <= 1'b0;
            n <= '0;
            wr_row <= '0;
            wr_col <= '0;
            rd_row <= '0;
            rd_col <= '0;
            magnitude <= '0;
            result_negative <= 1'b0;
            leading_zero <= 1'b0;
            binary_value <= '0;
            bits_left <= '0;
            bcd <= '0;
            digit_index <= '0;
            error_index <= '0;
            error_line_ended <= 1'b0;
        end else begin
            case (state)
                SEND_STARTUP: if (tx_ready) begin
                    if (startup_index == 0)
                        state <= RECEIVE;
                    else
                        startup_index <= startup_index - 1'b1;
                end
                RECEIVE: begin
                    if (rx_error || (parse_byte && syntax_error)) begin
                        parse_state <= EXPECT_MATRIX;
                        loading_b <= 1'b0;
                        error_index <= '0;
                        error_line_ended <= rx_valid && rx_data == LF;
                        state <= SEND_ERROR;
                    end else if (parse_byte) begin
                        case (parse_state)
                            EXPECT_MATRIX: begin
                                wr_row <= '0;
                                wr_col <= '0;
                                parse_state <= EXPECT_ROW;
                            end
                            EXPECT_ROW: parse_state <= EXPECT_VALUE;
                            EXPECT_VALUE: begin
                                input_negative <= !digit;
                                magnitude <= digit ? {12'b0, rx_data[3:0]} : 16'd0;
                                if (digit)
                                    parse_state <= IN_NUMBER;
                                else
                                    parse_state <= EXPECT_DIGIT;
                            end
                            EXPECT_DIGIT: begin
                                magnitude <= {12'b0, rx_data[3:0]};
                                parse_state <= IN_NUMBER;
                            end
                            IN_NUMBER, AFTER_NUMBER: begin
                                if (digit)
                                    magnitude <= next_magnitude[15:0];
                                else if (rx_data == ",") begin
                                    wr_col <= wr_col + 1'b1;
                                    parse_state <= EXPECT_VALUE;
                                end else if (rx_data == "]") begin
                                    if (infer_width)
                                        n <= wr_col + 1'b1;
                                    parse_state <= AFTER_ROW;
                                end else
                                    parse_state <= AFTER_NUMBER;
                            end
                            AFTER_ROW: begin
                                if (rx_data == ",") begin
                                    wr_row <= wr_row + 1'b1;
                                    wr_col <= '0;
                                    parse_state <= EXPECT_ROW;
                                end else begin
                                    parse_state <= EXPECT_MATRIX;
                                    loading_b <= !loading_b;
                                    if (loading_b)
                                        state <= LAUNCH;
                                end
                            end
                            default: parse_state <= EXPECT_MATRIX;
                        endcase
                    end
                end
                LAUNCH: state <= WAIT_RESULT;
                WAIT_RESULT: if (multiplier_done) begin
                    rd_row <= '0;
                    rd_col <= '0;
                    state <= OPEN_RESULT;
                end
                OPEN_RESULT: if (tx_ready) state <= OPEN_ROW;
                OPEN_ROW: if (tx_ready) state <= LOAD_VALUE;
                LOAD_VALUE: begin
                    result_negative <= result[ACC_WIDTH-1];
                    binary_value <= result[ACC_WIDTH-1] ? -result : result;
                    bits_left <= BINARY_COUNT_WIDTH'(ACC_WIDTH);
                    bcd <= '0;
                    leading_zero <= 1'b1;
                    digit_index <= 4'(DECIMAL_DIGITS-1);
                    state <= CONVERT_VALUE;
                end
                CONVERT_VALUE: begin
                    bcd <= {adjusted_bcd[4*DECIMAL_DIGITS-2:0], binary_value[ACC_WIDTH-1]};
                    binary_value <= binary_value << 1;
                    bits_left <= bits_left - 1'b1;
                    if (bits_left == 1) begin
                        if (result_negative)
                            state <= SEND_SIGN;
                        else
                            state <= SEND_DIGIT;
                    end
                end
                SEND_SIGN: if (tx_ready) state <= SEND_DIGIT;
                SEND_DIGIT: begin
                    if (!tx_valid || tx_ready) begin
                        if (tx_valid)
                            leading_zero <= 1'b0;
                        if (digit_index == 0) begin
                            if (rd_col == n - 3'd1)
                                state <= CLOSE_ROW;
                            else
                                state <= NEXT_ELEMENT;
                        end else
                            digit_index <= digit_index - 1'b1;
                    end
                end
                NEXT_ELEMENT: if (tx_ready) begin
                    rd_col <= rd_col + 1'b1;
                    state <= LOAD_VALUE;
                end
                CLOSE_ROW: if (tx_ready) begin
                    if (rd_row == n - 3'd1)
                        state <= CLOSE_RESULT;
                    else
                        state <= NEXT_ROW;
                end
                NEXT_ROW: if (tx_ready) begin
                    rd_row <= rd_row + 1'b1;
                    rd_col <= '0;
                    state <= OPEN_ROW;
                end
                CLOSE_RESULT: if (tx_ready) state <= SEND_CR;
                SEND_CR: if (tx_ready) state <= SEND_LF;
                SEND_LF: if (tx_ready) state <= RECEIVE;
                SEND_ERROR: begin
                    if (rx_valid && rx_data == LF)
                        error_line_ended <= 1'b1;
                    if (tx_ready) begin
                        if (error_index == 4) begin
                            if (error_line_ended || (rx_valid && rx_data == LF))
                                state <= RECEIVE;
                            else
                                state <= DISCARD_LINE;
                        end else
                            error_index <= error_index + 1'b1;
                    end
                end
                DISCARD_LINE: if (rx_valid && rx_data == LF) state <= RECEIVE;
                default: state <= RECEIVE;
            endcase
        end
    end
endmodule
