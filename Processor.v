`timescale 1ns/1ps
`include "defs.vh"
module Processor_new(
    input clk,
    output halt,
    input reset,
    output reg [7:0] pc,
    input [31:0] ins,
    output [31:0] io_reg1,
    output [31:0] io_reg2,
    output [31:0] io_reg3,
    output [31:0] io_reg4
);

    // --- live decode wires (driven directly from ins so RF outputs are valid combinationally)
    wire [5:0] opcode; 
    wire [5:0] func; 
    wire [4:0] shift_amount; 
    wire [4:0] src1_addr; 
    wire [4:0] src2_addr; 
    wire [31:0] src1; 
    wire [31:0] src2; 
    wire [4:0] dest_addr; 
    wire [15:0] imm;

    // --- ALU interface & pipeline regs
    wire [31:0] alu_src2;
    wire [31:0] dest_data;
    wire dest_data_valid;
    wire [7:0] next_pc;

    // registered pipeline fields (stage-0 -> stage-1)
    reg [31:0] write_data_r;
    reg [4:0]  write_addr_r;
    reg        write_enable_r;

    reg [31:0] ins_r;
    reg [5:0]  opcode_r;
    reg [5:0]  func_r;
    reg [31:0] src1_r;
    reg [31:0] src2_r;
    reg [4:0]  shift_amount_r;
    reg [4:0]  dest_addr_r;
    reg [15:0] imm_r;

    // IO buffer and control
    reg [31:0] io_reg [0:3];
    reg [1:0] io_reg_index;
    reg fetched;
    reg [1:0] state;

    assign io_reg1 = io_reg[0];
    assign io_reg2 = io_reg[1];
    assign io_reg3 = io_reg[2];
    assign io_reg4 = io_reg[3];

    // --- Live decode from ins (combinational)
    assign opcode       = ins[31:26];
    assign src1_addr    = ins[25:21];
    assign src2_addr    = ins[20:16];
    assign shift_amount = ins[10:6];
    assign func         = ins[5:0];
    assign imm          = ins[15:0];
    // dest_addr must be computed from live ins (not ins_r)
    assign dest_addr    = (ins[31:26] == `OP_REG) ? ins[15:11] : ins[20:16];

    // sign/zero extend from registered immediate (used by ALU in execute stage)
    wire [31:0] imm_sign_ext_r = {{16{imm_r[15]}}, imm_r};
    wire [31:0] imm_zero_ext_r = {16'b0, imm_r};

    // build alu_src2 from registered opcode/values (ALU in execute stage uses registered operands)
    assign alu_src2 =
        (opcode_r == `OP_ADDI) ? imm_sign_ext_r :
        (opcode_r == `OP_ANDI) ? imm_zero_ext_r :
        (opcode_r == `OP_ORI ) ? imm_zero_ext_r :
        (opcode_r == `OP_XORI) ? imm_zero_ext_r :
        src2_r;

    // Instantiate register file and ALU
    RegisterFile rf (
        src1_addr,
        src2_addr,
        src1,
        src2,
        write_addr_r,
        write_data_r,
        write_enable_r & fetched,
        clk
    );

    ALU alu (
        src1_r,
        alu_src2,
        shift_amount_r,
        opcode_r,
        func_r,
        dest_data,
        dest_data_valid
    );

    assign next_pc = (fetched & ~halt) ? pc + 1 : 8'b0;

    // initialize IO buffer
    integer j;
    initial begin
        for (j = 0; j < 4; j = j + 1)
            io_reg[j] = 32'b0;
        io_reg_index = 2'b0;
    end

    // --- FSM: 3-stage pipeline
    always @(posedge clk) begin
        if (reset) begin
            pc <= 8'b0;
            io_reg_index <= 2'b0;
            fetched <= 1'b0;
            state <= 2'd0;
            // clear pipeline regs
            write_enable_r <= 1'b0;
            write_data_r <= 32'b0;
            write_addr_r <= 5'b0;
            ins_r <= 32'b0;
            opcode_r <= 6'b0;
            func_r <= 6'b0;
            src1_r <= 32'b0;
            src2_r <= 32'b0;
            shift_amount_r <= 5'b0;
            dest_addr_r <= 5'b0;
            imm_r <= 16'b0;
        end
        else begin
            fetched <= 1'b1;
            case (state)
                // Stage 0: Fetch / Decode / RF read -> latch into pipeline regs
                2'd0: begin
                    // latch live decode and RF outputs
                    ins_r          <= ins;          // optional
                    opcode_r       <= opcode;       // from live ins
                    func_r         <= func;
                    src1_r         <= src1;         // regfile output for rs
                    src2_r         <= src2;         // regfile output for rt
                    shift_amount_r <= shift_amount;
                    dest_addr_r    <= dest_addr;    // computed from live ins
                    imm_r          <= imm;          // capture immediate for next stage
                    state <= 2'd1;
                end

                // Stage 1: Execute (ALU) - dest_data and dest_data_valid are combinationally ready now
                2'd1: begin
                    write_data_r   <= dest_data;
                    write_addr_r   <= dest_addr_r;
                    write_enable_r <= dest_data_valid;
                    state <= 2'd2;
                end

                // Stage 2: Writeback and PC update
                2'd2: begin
                    // writeback to register file (already handled via write_*_r registers)
                    // perform syscall IO write once here if the executed instruction was SYS_write
                    if ((opcode_r == `OP_REG) && (func_r == `FUNC_SYSCALL) && (src1_r == `SYS_write)) begin
                        io_reg[io_reg_index] <= src2_r;        // write value
                        io_reg_index <= io_reg_index + 1;      // then increment index (circular)
                    end
                
                    pc <= halt ? pc : next_pc;
                    state <= 2'd0;
                end

                default: state <= 2'd0;
            endcase
        end
    end

    // Halt should reflect the instruction in the execute stage (registered)
    assign halt = (reset | ~fetched) ? 1'b0 :
                  ((opcode_r == `OP_REG) && (func_r == `FUNC_SYSCALL) && (src1_r == `SYS_exit)) ? 1'b1 : 1'b0;

endmodule