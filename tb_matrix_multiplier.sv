`timescale 1ns/1ps

module tb_mat_mul;

    parameter DATA_WIDTH = 16;
    parameter ACC_WIDTH  = 2*DATA_WIDTH + 3;

    logic clk, rst_n;
    logic start;
    logic [2:0] matrix_size;

    logic a_we, b_we;
    logic [2:0] wr_row, wr_col;
    logic signed [DATA_WIDTH-1:0] a_data, b_data;

    logic [2:0] rd_row, rd_col;
    logic signed [ACC_WIDTH-1:0] c_data;

    logic busy, done;

    integer i, j;
    integer errors;
	 
	 integer a_matrix [0:2][0:2];
	 integer b_matrix [0:2][0:2];
    
	 
    // DUT instantiation
    
	 
	 matrix_systolic_3x3 #(
        .DATA_WIDTH(DATA_WIDTH),
        .ACC_WIDTH(ACC_WIDTH)
    ) dut (.*);
	 
	 /*
	 matrix_distributed_mac_3x3 #(
        .DATA_WIDTH(DATA_WIDTH),
        .ACC_WIDTH(ACC_WIDTH)
    ) dut (.*);
	 */

    // 100 MHz clock
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        // =========================================
        // 1. Initialize signals
        // =========================================

        rst_n       = 0;
        start       = 0;
        matrix_size = 3'd3;

        a_we        = 0;
        b_we        = 0;

        wr_row      = 0;
        wr_col      = 0;

        rd_row      = 0;
        rd_col      = 0;

        a_data      = 0;
        b_data      = 0;

        errors      = 0;

        // =========================================
        // 2. Reset
        // =========================================

        repeat (3) @(negedge clk);
        rst_n = 1;

        // =========================================
        // 3. Load input matrices
        // =========================================

        /*
		  for (i = 0; i < 3; i = i + 1) begin
            for (j = 0; j < 3; j = j + 1) begin

                @(negedge clk);

                wr_row = i;
                wr_col = j;

                a_data = i+j;
                b_data = i+j;

                a_we = 1;
                b_we = 1;

            end
        end
		  */
		  

		  
		  // Custom A matrix
			a_matrix[0][0] = 1; a_matrix[0][1] = 2; a_matrix[0][2] = 3;
			a_matrix[1][0] = 4; a_matrix[1][1] = 5; a_matrix[1][2] = 6;
			a_matrix[2][0] = 7; a_matrix[2][1] = 8; a_matrix[2][2] = 9;

			// Custom B matrix
			b_matrix[0][0] = 9; b_matrix[0][1] = 8; b_matrix[0][2] = 7;
			b_matrix[1][0] = 6; b_matrix[1][1] = 5; b_matrix[1][2] = 4;
			b_matrix[2][0] = 3; b_matrix[2][1] = 2; b_matrix[2][2] = 1;
			
			for (i = 0; i < 3; i = i + 1) begin
				 for (j = 0; j < 3; j = j + 1) begin
					  @(negedge clk);

					  wr_row = i;
					  wr_col = j;

					  a_data = a_matrix[i][j];
					  b_data = b_matrix[i][j];

					  a_we = 1;
					  b_we = 1;
				 end
			end

			@(negedge clk);
			a_we = 0;
			b_we = 0;

        // =========================================
        // 4. Start matrix multiplication
        // =========================================

        start = 1;

        @(negedge clk);

        start = 0;

        // =========================================
        // 5. Wait for computation to finish
        // =========================================

        wait (done == 1'b1);

        $display("Matrix multiplication completed");

        // =========================================
        // 6. Read and verify output matrix
        // =========================================

		  
		  for (i = 0; i < 3; i = i + 1) begin
            for (j = 0; j < 3; j = j + 1) begin

                rd_row = i;
                rd_col = j;

                #1;

                $display("A[%0d][%0d] = %0d",
                         i, j, $signed(dut.a_mem[i][j]));

                
                

            end
        end
		  
		  
		  for (i = 0; i < 3; i = i + 1) begin
            for (j = 0; j < 3; j = j + 1) begin

                rd_row = i;
                rd_col = j;

                #1;

                $display("B[%0d][%0d] = %0d",
                         i, j, $signed(dut.b_mem[i][j]));

            end
        end
		  
		  
		  
		  
        for (i = 0; i < 3; i = i + 1) begin
            for (j = 0; j < 3; j = j + 1) begin

                rd_row = i;
                rd_col = j;

                #1;

                $display("C[%0d][%0d] = %0d",
                         i, j, $signed(dut.c_mem[i][j]));

                
                

            end
        end
		  
		  
		  
		  

        // =========================================
        // 7. Test summary
        // =========================================

        /*if (errors == 0)
            $display("TEST PASSED");
        else
            $display("TEST FAILED: %0d errors", errors);
			*/
			
        #20;
        

    end

    // Simulation timeout
    initial begin
        #10000;
        $fatal(1, "Simulation timeout");
    end

endmodule