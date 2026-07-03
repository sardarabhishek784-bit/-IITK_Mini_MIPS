`timescale 1ns / 1ps
module matrix_accelerator(
    input clk,
    input [3:0] row_id,
    input [3:0] col_id,
    input [31:0] value,
    input vector_id,
    input input_done,
    input [3:0] index,
    input start_arm,
    input stop_arm,
    output reg [31:0] y_out,
    output reg done,
    output reg [31:0] arm_cycles
);

    reg [31:0] M [0:15][0:15]; // 16x16 Matrix
    reg [31:0] x [0:15];       // 16x1 Input Vector
    reg [31:0] y [0:15];       // 16x1 Output Vector
    reg [31:0] v [0:15];       // Temp row vector
    reg [31:0] w [0:15];       // Temp multiplication result

    reg [3:0] state;
    reg [3:0] current_row;     // Tracks which row of the matrix we are processing
    
    initial begin
        state = 0;
        current_row = 0;
        done = 0;
        arm_cycles = 0;
    end
    
    genvar i;

    generate
        for (i = 0; i < 16; i = i + 1) begin: compute_loop
            always @(posedge clk) begin
                if (state == 1)      v[i] <= M[current_row][i];
                
                else if (state == 2) w[i] <= v[i] * x[i];
                
                else if (state == 3 && i < 8) w[i] <= w[i] + w[i + 8];
                else if (state == 4 && i < 4) w[i] <= w[i] + w[i + 4];
                else if (state == 5 && i < 2) w[i] <= w[i] + w[i + 2];
                else if (state == 6 && i == 0) w[0] <= w[0] + w[1];
            end
        end
    endgenerate

    always @(posedge clk) begin
        if (state == 0) begin
            if (!input_done) begin
                if (vector_id == 0) M[row_id][col_id] <= value;
                else x[row_id] <= value;
            end
            else begin
                state <= 1;
                current_row <= 0;
            end
        end
        
        else if (state >= 1 && state <= 6) begin
            state <= state + 1;
        end
        
        else if (state == 7) begin
            y[current_row] <= w[0]; // Save the inner product result
            
            if (current_row == 15) begin
                state <= 8; // All 16 rows processed, exit loop
                done <= 1;
            end
            else begin
                current_row <= current_row + 1;
                state <= 1; // Jump back to State 1 for the next row
            end
        end
        
        else if (state == 8) begin
            y_out <= y[index]; 
            
            if (start_arm && !stop_arm) arm_cycles <= arm_cycles + 1;
        end
    end

endmodule