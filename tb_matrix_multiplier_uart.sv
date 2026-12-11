`timescale 1ns/1ps

module tb_matrix_multiplier_uart #(
    parameter bit USE_DISTRIBUTED_MAC = 1'b0,
    parameter integer BAUD_RATE = 2_500_000
);
    localparam integer BIT_TIME = (1_000_000_000 + BAUD_RATE/2) / BAUD_RATE;
    logic clk = 1'b0;
    logic rst_n = 1'b0;
    logic uart_rx = 1'b1;
    wire uart_tx;

    always #10 clk = ~clk;

    matrix_multiplier_uart #(
        .BAUD_RATE(BAUD_RATE),
        .USE_DISTRIBUTED_MAC(USE_DISTRIBUTED_MAC)
    ) dut (.*);

    task automatic send_byte(input byte value);
        uart_rx = 1'b0;
        #BIT_TIME;
        for (int i = 0; i < 8; i++) begin
            uart_rx = value[i];
            #BIT_TIME;
        end
        uart_rx = 1'b1;
        #BIT_TIME;
    endtask

    task automatic check_reply(input string expected);
        logic [7:0] value;
        for (int j = 0; j < expected.len(); j++) begin
            @(negedge uart_tx);
            #(BIT_TIME + BIT_TIME/2);
            for (int i = 0; i < 8; i++) begin
                value[i] = uart_tx;
                #BIT_TIME;
            end
            if (uart_tx !== 1'b1 || value !== expected[j])
                $fatal(1, "Byte %0d expected %h, got %h (stop %b)", j, expected[j], value, uart_tx);
        end
    endtask

    task automatic exchange(input string request, input string expected);
        fork
            begin
                for (int i = 0; i < request.len(); i++)
                    send_byte(request[i]);
            end
            check_reply({expected, 8'h0d, 8'h0a});
        join
        #BIT_TIME;
    endtask

    function automatic string test_matrix(input int n, input int role);
        string formatted;
        longint signed value;
        formatted = "[";
        for (int i = 0; i < n; i++) begin
            if (i != 0)
                formatted = {formatted, ","};
            formatted = {formatted, "["};
            for (int j = 0; j < n; j++) begin
                case (role)
                    0: value = i*100 - j*73;
                    1: value = (i == j) ? 1 : 0;
                    2: value = -32768;
                    3: value = (j % 2 == 0) ? -32768 : 32767;
                    default: value = (j % 2 == 0) ? 64'sd7516192768 : -64'sd7515963392;
                endcase
                if (j != 0)
                    formatted = {formatted, ","};
                formatted = {formatted, $sformatf("%0d", value)};
            end
            formatted = {formatted, "]"};
        end
        return {formatted, "]"};
    endfunction

    initial begin
        #173;
        rst_n = 1'b1;
        check_reply({
            "Send matrix A, then matrix B. Both must be the same size (3, 5, or 7).", 8'h0d, 8'h0a,
            "Example matrix format [[1,2,3],[4,5,6],[7,8,9]]", 8'h0d, 8'h0a,
            "Use integers from -32768 to 32767. Press Enter after each matrix.", 8'h0d, 8'h0a
        });
        exchange({"[[1, 2,3],[4,5,6],[7,8,9]]", 8'h0d, 8'h0a,
                  "[[9,8,7],[6,5,4],[3,2,1]]", 8'h0a},
                 "[[30,24,18],[84,69,54],[138,114,90]]");
        exchange({test_matrix(5, 0), 8'h0a, test_matrix(5, 1)}, test_matrix(5, 0));
        exchange({test_matrix(7, 2), test_matrix(7, 3)}, test_matrix(7, 4));
        exchange({"[[1,2,3,4]]", 8'h0a}, "ERR");
        exchange({"[[32768]]", 8'h0a}, "ERR");
        exchange({"[[-32769]]", 8'h0a}, "ERR");
        exchange({"[[1 2,3,4]]", 8'h0a}, "ERR");
        exchange({test_matrix(3, 1), 8'h0a, "[[1,2]]", 8'h0a}, "ERR");
        exchange("bad input without a newline", "ERR");
        send_byte(8'h0a);
        exchange({test_matrix(3, 1), 8'h0a, test_matrix(3, 1)}, test_matrix(3, 1));
        $display("UART test passed (USE_DISTRIBUTED_MAC=%0d, BAUD_RATE=%0d)",
                 USE_DISTRIBUTED_MAC, BAUD_RATE);
        $finish;
    end

    initial begin
        #(64'd62_500 * BIT_TIME);
        $fatal(1, "UART test timed out");
    end
endmodule
