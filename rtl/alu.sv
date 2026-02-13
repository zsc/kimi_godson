/* verilator lint_off UNOPTFLAT */
// Arithmetic Logic Unit (ALU)
// Single-cycle integer operations: ADD, SUB, AND, OR, XOR, ADDI

`include "godson2_defines.sv"

module alu (
    input  logic        clk,
    input  logic        rst_n,
    
    // Issue interface
    input  logic        issue_valid,
    input  uop_t        issue_uop,
    input  logic [XLEN-1:0] op1_data,
    input  logic [XLEN-1:0] op2_data,
    output logic        issue_ready,
    
    // Writeback output (full wb_bus)
    output wb_bus_t     wb_bus_out
);

    // =========================================================================
    // ALU Operation
    // =========================================================================
    logic [XLEN-1:0] alu_result;
    logic            alu_ex;
    logic [5:0]      alu_excode;
    
    // Execute based on opcode
    always_comb begin
        alu_result = '0;
        alu_ex = 1'b0;
        alu_excode = EXC_NONE;
        
        case (issue_uop.op)
            OP_ADD:  alu_result = op1_data + op2_data;
            OP_SUB:  alu_result = op1_data - op2_data;
            OP_AND:  alu_result = op1_data & op2_data;
            OP_OR:   alu_result = op1_data | op2_data;
            OP_XOR:  alu_result = op1_data ^ op2_data;
            OP_SLT:  alu_result = ($signed(op1_data) < $signed(op2_data)) ? 64'd1 : 64'd0;
            OP_ADDI: alu_result = op1_data + {{48{issue_uop.imm[15]}}, issue_uop.imm};  // Sign extend
            OP_NOP:  alu_result = '0;
            OP_EBREAK,
            OP_HALT: alu_result = '0;
            OP_ILLEGAL: begin
                alu_ex = 1'b1;
                alu_excode = EXC_ILLEGAL;
            end
            default: begin
                // Check if it's a branch
                if (issue_uop.is_branch) begin
                    alu_result = op1_data - op2_data;  // For BEQ/BNE comparison
                end else begin
                    alu_ex = 1'b1;
                    alu_excode = EXC_ILLEGAL;
                end
            end
        endcase
    end
    
    // =========================================================================
    // Branch Resolution
    // =========================================================================
    logic branch_taken;
    logic branch_mispredict;
    
    always_comb begin
        branch_taken = 1'b0;
        case (issue_uop.op)
            OP_BEQ: branch_taken = (op1_data == op2_data);
            OP_BNE: branch_taken = (op1_data != op2_data);
            OP_JAL: branch_taken = 1'b1;
            OP_JR:  branch_taken = 1'b1;
            default: branch_taken = 1'b0;
        endcase
        
        branch_mispredict = issue_uop.is_branch && 
                           (branch_taken != issue_uop.pred_taken);
    end
    
    assign issue_ready = 1'b1;  // Always ready
    
    // =========================================================================
    // Pipeline Register (1 cycle latency)
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_bus_out <= '0;
        end else begin
            // Defaults
            wb_bus_out.valid <= 1'b0;
            wb_bus_out.roqid <= '0;
            wb_bus_out.pdest <= '0;
            wb_bus_out.value <= '0;
            wb_bus_out.is_branch <= 1'b0;
            wb_bus_out.taken <= 1'b0;
            wb_bus_out.target <= '0;
            wb_bus_out.ex <= 1'b0;
            wb_bus_out.excode <= EXC_NONE;
            wb_bus_out.next_valid <= 1'b0;
            wb_bus_out.next_pdest <= '0;

            if (issue_valid) begin
                wb_bus_out.valid <= 1'b1;
                wb_bus_out.roqid <= issue_uop.roqid;
                wb_bus_out.pdest <= issue_uop.pdest;
                wb_bus_out.value <= alu_result;
                wb_bus_out.ex <= alu_ex;
                wb_bus_out.excode <= alu_excode;
                wb_bus_out.is_branch <= issue_uop.is_branch;
                wb_bus_out.taken <= branch_taken;
                wb_bus_out.target <= issue_uop.op == OP_JR ? op1_data : issue_uop.pred_target;
            end
        end
    end

endmodule
