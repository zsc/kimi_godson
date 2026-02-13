/* verilator lint_off UNOPTFLAT */
// Fetch and Decode Stage
// Fetches up to 4 instructions per cycle, decodes to internal uop format

`include "godson2_defines.sv"

module fetch_decode (
    input  logic        clk,
    input  logic        rst_n,
    
    // Control
    input  logic        stall,
    input  logic        flush,
    input  logic [63:0] redirect_pc,
    input  logic        redirect_valid,
    
    // ICache interface
    output logic        imem_req_valid,
    output logic [63:0] imem_req_addr,
    input  logic        imem_resp_valid,
    input  logic [127:0] imem_resp_data,
    
    // Decode output (to rename)
    output decoded_inst_t decoded0, decoded1, decoded2, decoded3,
    output logic         decoded_valid0, decoded_valid1, decoded_valid2, decoded_valid3,
    input  logic         rename_ready,
    
    // Fetch PC for debug
    output logic [63:0]  fetch_pc
);

    // =========================================================================
    // Program Counter
    // =========================================================================
    logic [63:0] pc;
    logic [63:0] next_pc;
    
    assign fetch_pc = pc;

    // Instruction buffer state (declared early for backpressure logic)
    logic        buffer_valid;
    logic [3:0]  valid_mask;
    
    // PC update
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            pc <= 64'h1000;
        end else begin
            if (redirect_valid) begin
                pc <= redirect_pc;
            end else if (!stall && imem_resp_valid && rename_ready) begin
                pc <= next_pc;
            end
        end
    end
    
    // =========================================================================
    // Instruction Memory Request
    // =========================================================================
    always_comb begin
        // Simple backpressure: don't fetch a new bundle if the buffer is full
        // and the backend didn't accept the current one.
        imem_req_valid = !stall && !flush && (!buffer_valid || rename_ready);
        imem_req_addr = pc;
    end
    
    // =========================================================================
    // Instruction Buffer
    // =========================================================================
    logic [31:0] inst0, inst1, inst2, inst3;
    logic [63:0] inst_pc0, inst_pc1, inst_pc2, inst_pc3;
    
    always_ff @(posedge clk) begin
        if (flush) begin
            buffer_valid <= 1'b0;
            valid_mask <= 4'b0000;
        end else if (imem_resp_valid && !stall && (!buffer_valid || rename_ready)) begin
            buffer_valid <= 1'b1;
            inst0 <= imem_resp_data[31:0];
            inst1 <= imem_resp_data[63:32];
            inst2 <= imem_resp_data[95:64];
            inst3 <= imem_resp_data[127:96];
            inst_pc0 <= pc;
            inst_pc1 <= pc + 4;
            inst_pc2 <= pc + 8;
            inst_pc3 <= pc + 12;
            valid_mask <= 4'b1111;
        end else if (rename_ready && buffer_valid) begin
            buffer_valid <= 1'b0;
            valid_mask <= 4'b0000;
        end
    end
    
    // =========================================================================
    // Pre-decode: Detect branches
    // =========================================================================
    logic is_branch0, is_branch1, is_branch2, is_branch3;
    logic pred_taken0, pred_taken1, pred_taken2, pred_taken3;
    logic [63:0] branch_target0, branch_target1, branch_target2, branch_target3;
    logic found_branch;
    logic [1:0] branch_slot;
    
    // Branch detection for each slot
    always_comb begin
        // Slot 0
        is_branch0 = 1'b0;
        pred_taken0 = 1'b0;
        branch_target0 = 64'h0;
        if (valid_mask[0]) begin
            case (inst0[6:2])
                5'b11000: begin  // Branch
                    is_branch0 = 1'b1;
                    pred_taken0 = inst0[31];
                    branch_target0 = inst_pc0 + {{52{inst0[31]}}, inst0[7], inst0[30:25], inst0[11:8], 1'b0};
                end
                5'b11011: begin  // JAL
                    is_branch0 = 1'b1;
                    pred_taken0 = 1'b1;
                    branch_target0 = inst_pc0 + {{44{inst0[31]}}, inst0[19:12], inst0[20], inst0[30:21], 1'b0};
                end
            endcase
        end
        
        // Slot 1
        is_branch1 = 1'b0;
        pred_taken1 = 1'b0;
        branch_target1 = 64'h0;
        if (valid_mask[1]) begin
            case (inst1[6:2])
                5'b11000: begin
                    is_branch1 = 1'b1;
                    pred_taken1 = inst1[31];
                    branch_target1 = inst_pc1 + {{52{inst1[31]}}, inst1[7], inst1[30:25], inst1[11:8], 1'b0};
                end
                5'b11011: begin
                    is_branch1 = 1'b1;
                    pred_taken1 = 1'b1;
                    branch_target1 = inst_pc1 + {{44{inst1[31]}}, inst1[19:12], inst1[20], inst1[30:21], 1'b0};
                end
            endcase
        end
        
        // Slot 2
        is_branch2 = 1'b0;
        pred_taken2 = 1'b0;
        branch_target2 = 64'h0;
        if (valid_mask[2]) begin
            case (inst2[6:2])
                5'b11000: begin
                    is_branch2 = 1'b1;
                    pred_taken2 = inst2[31];
                    branch_target2 = inst_pc2 + {{52{inst2[31]}}, inst2[7], inst2[30:25], inst2[11:8], 1'b0};
                end
                5'b11011: begin
                    is_branch2 = 1'b1;
                    pred_taken2 = 1'b1;
                    branch_target2 = inst_pc2 + {{44{inst2[31]}}, inst2[19:12], inst2[20], inst2[30:21], 1'b0};
                end
            endcase
        end
        
        // Slot 3
        is_branch3 = 1'b0;
        pred_taken3 = 1'b0;
        branch_target3 = 64'h0;
        if (valid_mask[3]) begin
            case (inst3[6:2])
                5'b11000: begin
                    is_branch3 = 1'b1;
                    pred_taken3 = inst3[31];
                    branch_target3 = inst_pc3 + {{52{inst3[31]}}, inst3[7], inst3[30:25], inst3[11:8], 1'b0};
                end
                5'b11011: begin
                    is_branch3 = 1'b1;
                    pred_taken3 = 1'b1;
                    branch_target3 = inst_pc3 + {{44{inst3[31]}}, inst3[19:12], inst3[20], inst3[30:21], 1'b0};
                end
            endcase
        end
    end
    
    // Find first branch (only 1 per cycle allowed)
    always_comb begin
        found_branch = 1'b0;
        branch_slot = 2'd0;
        
        if (is_branch0) begin
            found_branch = 1'b1;
            branch_slot = 2'd0;
        end else if (is_branch1) begin
            found_branch = 1'b1;
            branch_slot = 2'd1;
        end else if (is_branch2) begin
            found_branch = 1'b1;
            branch_slot = 2'd2;
        end else if (is_branch3) begin
            found_branch = 1'b1;
            branch_slot = 2'd3;
        end
    end
    
    // Compute next PC
    always_comb begin
        if (found_branch) begin
            case (branch_slot)
                2'd0: next_pc = pred_taken0 ? branch_target0 : pc + 16;
                2'd1: next_pc = pred_taken1 ? branch_target1 : pc + 16;
                2'd2: next_pc = pred_taken2 ? branch_target2 : pc + 16;
                2'd3: next_pc = pred_taken3 ? branch_target3 : pc + 16;
            endcase
        end else begin
            next_pc = pc + 16;
        end
    end
    
    // =========================================================================
    // Decode Logic - Helper function
    // =========================================================================
    
    function automatic decoded_inst_t decode_inst(
        input logic [31:0] inst,
        input logic [63:0] pc,
        input logic is_br,
        input logic pred_taken_in,
        input logic [63:0] br_target
    );
        decoded_inst_t result;
        logic [6:0] opcode;
        logic [2:0] funct3;
        logic [6:0] funct7;
        
        opcode = inst[6:0];
        funct3 = inst[14:12];
        funct7 = inst[31:25];
        
        // Defaults
        result.pc = pc;
        result.op = OP_NOP;
        result.fu = FU_ALU1;
        result.is_branch = 1'b0;
        result.is_load = 1'b0;
        result.is_store = 1'b0;
        result.is_fp = 1'b0;
        result.writes_rd = 1'b0;
        result.ldest = 5'd0;
        result.lsrc1 = 5'd0;
        result.lsrc2 = 5'd0;
        result.imm = 16'd0;
        result.fmt = 5'd0;
        result.pred_taken = 1'b0;
        result.pred_target = 64'd0;
        result.issue_barrier_before = 1'b0;
        result.issue_barrier_after = 1'b0;
        result.fetch_barrier = 1'b0;
        
        case (opcode[6:2])
            5'b01100: begin  // R-type
                result.writes_rd = (inst[11:7] != 0);
                result.lsrc1 = inst[19:15];
                result.lsrc2 = inst[24:20];
                result.ldest = inst[11:7];
                
                case (funct3)
                    3'b000: result.op = (funct7[5]) ? OP_SUB : OP_ADD;
                    3'b111: result.op = OP_AND;
                    3'b110: result.op = OP_OR;
                    3'b100: result.op = OP_XOR;
                    3'b010: result.op = OP_SLT;  // Set less than
                    default: result.op = OP_ILLEGAL;
                endcase
                
                if (result.op == OP_ADD || result.op == OP_SUB)
                    result.fu = FU_ALU1;
                else
                    result.fu = FU_ALU2;
            end
            
            5'b00100: begin  // I-type arithmetic
                result.writes_rd = (inst[11:7] != 0);  // x0 is not writable
                result.lsrc1 = inst[19:15];
                result.ldest = inst[11:7];
                result.imm = inst[31:20];
                
                case (funct3)
                    3'b000: begin
                        result.op = OP_ADDI;
                        result.fu = FU_ALU1;
                    end
                    default: result.op = OP_ILLEGAL;
                endcase
            end
            
            5'b00000: begin  // Load
                result.writes_rd = (inst[11:7] != 0);
                result.lsrc1 = inst[19:15];
                result.ldest = inst[11:7];
                result.imm = inst[31:20];
                result.is_load = 1'b1;
                
                case (funct3)
                    3'b010: result.op = OP_LW;
                    3'b011: result.op = OP_LD;
                    default: result.op = OP_ILLEGAL;
                endcase
                result.fu = FU_AGU;
            end
            
            5'b01000: begin  // Store
                result.lsrc1 = inst[19:15];
                result.lsrc2 = inst[24:20];
                result.imm = {inst[31:25], inst[11:7]};
                result.is_store = 1'b1;
                
                case (funct3)
                    3'b010: result.op = OP_SW;
                    3'b011: result.op = OP_SD;
                    default: result.op = OP_ILLEGAL;
                endcase
                result.fu = FU_AGU;
            end
            
            5'b11000: begin  // Branch
                result.lsrc1 = inst[19:15];
                result.lsrc2 = inst[24:20];
                result.is_branch = 1'b1;
                
                case (funct3)
                    3'b000: result.op = OP_BEQ;
                    3'b001: result.op = OP_BNE;
                    default: result.op = OP_ILLEGAL;
                endcase
                result.fu = FU_ALU1;
                result.pred_taken = pred_taken_in;
                result.pred_target = br_target;
            end
            
            5'b11011: begin  // JAL
                result.writes_rd = (inst[11:7] != 0);
                result.ldest = inst[11:7];
                result.is_branch = 1'b1;
                result.op = OP_JAL;
                result.fu = FU_ALU1;
                result.pred_taken = 1'b1;
                result.pred_target = br_target;
            end
            
            5'b11100: begin  // SYSTEM (ECALL/EBREAK)
                if (inst[20])  // EBREAK (inst[20] = 1)
                    result.op = OP_EBREAK;
                else
                    result.op = OP_ILLEGAL;
            end
            
            default: begin
                result.op = OP_ILLEGAL;
            end
        endcase
        
        return result;
    endfunction
    
    // Decode all 4 slots
    always_comb begin
        decoded0 = decode_inst(inst0, inst_pc0, is_branch0, pred_taken0, branch_target0);
        decoded1 = decode_inst(inst1, inst_pc1, is_branch1, pred_taken1, branch_target1);
        decoded2 = decode_inst(inst2, inst_pc2, is_branch2, pred_taken2, branch_target2);
        decoded3 = decode_inst(inst3, inst_pc3, is_branch3, pred_taken3, branch_target3);
        
        // Valid signals (invalidate instructions after branch)
        decoded_valid0 = buffer_valid && valid_mask[0];
        decoded_valid1 = buffer_valid && valid_mask[1] && !(found_branch && branch_slot == 2'd0);
        decoded_valid2 = buffer_valid && valid_mask[2] && !(found_branch && (branch_slot == 2'd0 || branch_slot == 2'd1));
        decoded_valid3 = buffer_valid && valid_mask[3] && !(found_branch && (branch_slot != 2'd3));
    end

endmodule
