module uart_8n1 #(
    parameter integer CLKS_PER_BIT = 434
) (
    input  logic clk, rst_n,
    input  logic rx,
    output logic [7:0] rx_data,
    output logic rx_valid, rx_error,
    output logic tx,
    input  logic [7:0] tx_data,
    input  logic tx_valid,
    output logic tx_ready
);
    localparam integer COUNT_WIDTH = $clog2(CLKS_PER_BIT);
    localparam logic [COUNT_WIDTH-1:0] FULL_BIT = COUNT_WIDTH'(CLKS_PER_BIT - 1);
    localparam logic [COUNT_WIDTH-1:0] HALF_BIT = COUNT_WIDTH'(CLKS_PER_BIT / 2 - 1);
    typedef enum logic [1:0] {RX_IDLE, RX_START, RX_DATA, RX_STOP} rx_state_t;
    rx_state_t rx_state;
    logic rx_meta, rx_sync;
    logic [COUNT_WIDTH-1:0] rx_count, tx_count;
    logic [2:0] rx_bit;
    logic [7:0] rx_shift;
    logic [9:0] tx_shift;
    logic [3:0] tx_remaining;

    // Synchronize the incoming UART signal before sampling it.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rx_meta <= 1'b1;
            rx_sync <= 1'b1;
        end else begin
            rx_meta <= rx;
            rx_sync <= rx_meta;
        end
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            rx_state <= RX_IDLE;
            rx_valid <= 1'b0;
            rx_error <= 1'b0;
            rx_data <= '0;
            rx_shift <= '0;
            rx_count <= '0;
            rx_bit <= '0;
        end else begin
            rx_valid <= 1'b0;
            rx_error <= 1'b0;

            if (rx_state == RX_IDLE) begin
                if (!rx_sync) begin
                    rx_count <= HALF_BIT;
                    rx_state <= RX_START;
                end
            end else if (rx_count != 0) begin
                rx_count <= rx_count - 1'b1;
            end else begin
                rx_count <= FULL_BIT;
                case (rx_state)
                    RX_START: begin
                        rx_bit <= '0;
                        if (rx_sync)
                            rx_state <= RX_IDLE;
                        else
                            rx_state <= RX_DATA;
                    end
                    RX_DATA: begin
                        rx_shift[rx_bit] <= rx_sync;
                        rx_bit <= rx_bit + 1'b1;
                        if (rx_bit == 3'd7)
                            rx_state <= RX_STOP;
                    end
                    RX_STOP: begin
                        rx_data <= rx_shift;
                        rx_valid <= rx_sync;
                        rx_error <= !rx_sync;
                        rx_state <= RX_IDLE;
                    end
                    default: rx_state <= RX_IDLE;
                endcase
            end
        end
    end

    assign tx_ready = (tx_remaining == 0);
    assign tx = tx_shift[0];

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            tx_shift <= '1;
            tx_count <= '0;
            tx_remaining <= '0;
        end else if (tx_ready) begin
            if (tx_valid) begin
                tx_shift <= {1'b1, tx_data, 1'b0};
                tx_count <= FULL_BIT;
                tx_remaining <= 4'd10;
            end
        end else if (tx_count == 0) begin
            tx_shift <= {1'b1, tx_shift[9:1]};
            tx_count <= FULL_BIT;
            tx_remaining <= tx_remaining - 1'b1;
        end else begin
            tx_count <= tx_count - 1'b1;
        end
    end
endmodule
