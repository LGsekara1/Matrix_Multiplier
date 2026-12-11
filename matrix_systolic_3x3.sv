// Runtime-selectable 3x3, 5x5, 7x7 signed integer matrix multiplier.
// Load A and B while idle using row/column addresses (0-based).
// Pulse start with matrix_size = 3, 5 or 7; done pulses for one clock.
// Read C asynchronously using rd_row/rd_col after done.
// Inputs are retained between jobs. Reset does not initialize matrix storage.
module matrix_systolic_3x3 #(
    parameter integer DATA_WIDTH = 16,
    parameter integer ACC_WIDTH = 2*DATA_WIDTH + 3
)(
    input  logic clk, rst_n,
    input  logic start,
    input  logic [2:0] matrix_size,
    input  logic a_we, b_we,
    input  logic [2:0] wr_row, wr_col,
    input  logic signed [DATA_WIDTH-1:0] a_data, b_data,
    input  logic [2:0] rd_row, rd_col,
    output logic signed [ACC_WIDTH-1:0] c_data,
    output logic busy, done
);
    logic signed [DATA_WIDTH-1:0] a_mem [0:6][0:6];
    logic signed [DATA_WIDTH-1:0] b_mem [0:6][0:6];
    logic signed [ACC_WIDTH-1:0] c_mem [0:6][0:6];
    logic signed [ACC_WIDTH-1:0] acc [0:2][0:2];
    logic signed [DATA_WIDTH-1:0] a_feed [0:2], b_feed [0:2];
    logic [2:0] n, row_base, col_base;
    logic [3:0] tick;
    logic [2:0] rows, cols;
    typedef enum logic [1:0] {IDLE, RUN, STORE} state_t;
    state_t state;
    assign busy = (state != IDLE);
    always_comb begin
        c_data = '0;
        if (rd_row < 7 && rd_col < 7) c_data = c_mem[rd_row][rd_col];
        rows = ((n-row_base) >= 3) ? 3 : (n-row_base);
        cols = ((n-col_base) >= 3) ? 3 : (n-col_base);
    end
    // Fixed 7-element row stride, independent of runtime matrix size.
    always_ff @(posedge clk) begin
        if (rst_n && state == IDLE && !start && wr_row < 7 && wr_col < 7) begin
            if (a_we) a_mem[wr_row][wr_col] <= a_data;
            if (b_we) b_mem[wr_row][wr_col] <= b_data;
        end
    end
    // Skew boundary operands by their row/column index.
    logic signed [DATA_WIDTH-1:0] a_pipe [0:2][0:2];
    logic signed [DATA_WIDTH-1:0] b_pipe [0:2][0:2];
	 
    always_comb begin
        for (integer i=0; i<3; i=i+1) begin
            a_feed[i] = '0; b_feed[i] = '0;
            if (state == RUN && i < rows && tick >= i && (tick-i) < n)
                a_feed[i] = a_mem[row_base+i][tick-i];
            if (state == RUN && i < cols && tick >= i && (tick-i) < n)
                b_feed[i] = b_mem[tick-i][col_base+i];
        end
    end
    // Nine physical MACs. Explicit product width preserves signed precision.
	 genvar r,c;
	 
    generate
        for (r=0; r<3; r=r+1) begin : g_row
            for (c=0; c<3; c=c+1) begin : g_col
                wire signed [DATA_WIDTH-1:0] x, y;
                wire signed [2*DATA_WIDTH-1:0] product;
                if (c == 0) assign x = a_feed[r];
                else assign x = a_pipe[r][c-1];
                if (r == 0) assign y = b_feed[c];
                else assign y = b_pipe[r-1][c];
					 
                always_ff @(posedge clk) begin
                    if (!rst_n || state != RUN) begin
                        a_pipe[r][c] <= '0; b_pipe[r][c] <= '0;
                    end else begin
                        a_pipe[r][c] <= x; b_pipe[r][c] <= y;
                    end
                end
                assign product = x * y;
                always_ff @(posedge clk) begin
                    if (!rst_n || state != RUN) acc[r][c] <= '0;
                    else if (r < rows && c < cols && tick >= r+c && (tick-r-c) < n)
                        acc[r][c] <= acc[r][c] + product;
                end
            end
        end
    endgenerate
    // STORE captures the completed tile before the next tile starts.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            state <= IDLE; done <= 0; n <= 0;
            row_base <= 0; col_base <= 0; tick <= 0;
        end else begin
            done <= 0;
            case (state)
                IDLE: if (start && (matrix_size == 3 || matrix_size == 5 || matrix_size == 7)) begin
                    n <= matrix_size; row_base <= 0; col_base <= 0;
                    tick <= 0; state <= RUN;
                end
                RUN: begin
                    if (tick == ({1'b0,n} + {1'b0,rows} + {1'b0,cols} - 4'd3)) state <= STORE;
                    else tick <= tick + 1'b1;
                end
                STORE: begin
                    for (integer r=0; r<3; r=r+1)
                        for (integer c=0; c<3; c=c+1)
                            if (r < rows && c < cols)
                                c_mem[row_base+r][col_base+c] <= acc[r][c];
                    tick <= 0;
                    if (col_base + 4'd3 < n) begin
                        col_base <= col_base + 3'd3; state <= RUN;
                    end else if (row_base + 4'd3 < n) begin
                        row_base <= row_base + 3'd3; col_base <= 0; state <= RUN;
                    end else begin
                        state <= IDLE; done <= 1;
                    end
                end
                default: state <= IDLE;
            endcase
        end
    end
endmodule
