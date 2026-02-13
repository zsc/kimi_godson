// Issue Queue (Integer and Floating Point)
/* verilator lint_off UNOPTFLAT */
// Grouped reservation station with age-based priority
// Implements: dispatch, issue (oldest-first), writeback snooping, flush

`include "godson2_defines.sv"

module issue_queue #(
    parameter int IQ_SIZE = 32,
    parameter int IQ_TYPE = 0  // 0=Integer, 1=Floating Point
)(
    input  logic        clk,
    input  logic        rst_n,
    
    // Dispatch interface
    input  logic                    dispatch_valid [FETCH_W],
    input  uop_t                    dispatch_uop [FETCH_W],
    output logic                    dispatch_ready,
    input  logic                    dispatch_fire,
    
    // Issue interface (to FUs)
    output logic                    issue_valid [NUM_FU],
    output uop_t                    issue_uop [NUM_FU],
    input  logic                    issue_ack [NUM_FU],  // FU accepted the issue
    
    // Writeback snoop (for operand readiness)
    input  wb_bus_t                 wb_bus [NUM_FU],  // From all FUs
    
    // Barriers
    input  logic                    barrier_before_active,
    input  logic [ROQ_W-1:0]        barrier_roqid_limit,
    
    // Flush interface
    input  logic                    flush_valid,
    input  logic [BRQ_SIZE-1:0]     flush_brmask,
    input  logic [BRQ_W-1:0]        flush_brqid_bound
);

    // =========================================================================
    // IQ Entry Structure
    // =========================================================================
    typedef struct packed {
        // Common fields
        fu_t                fu;
        logic [ROQ_W-1:0]   roqid;
        logic [BRQ_W-1:0]   brqid;
        logic [7:0]         op;
        logic [PREG_W-1:0]  pdest;
        
        // Source operands
        logic [PREG_W-1:0]  psrc1;
        logic               prdy1;
        logic [PREG_W-1:0]  psrc2;
        logic               prdy2;
        
        // Branch prediction
        logic               pred_taken;
        logic [63:0]        pred_target;
        
        // Age for oldest-first selection
        logic [IQ_W:0]      age;
        logic               valid;
        
        // Integer queue specific
        logic               crdy;           // Wait for prior ops (WAIT_ISSUE_OP)
        logic [15:0]       imm;
        logic [4:0]        fmt;
        
        // Barrier flags
        logic               barrier_before;
        logic               barrier_after;
    } iq_entry_t;
    
    iq_entry_t iq_entries [IQ_SIZE];

    // Selected issue slot per FU (computed combinationally, used for deallocation)
    logic [IQ_W-1:0]  issue_slot [NUM_FU];
    logic             issue_slot_valid [NUM_FU];
    
    // =========================================================================
    // Dispatch Logic
    // =========================================================================
    logic [FETCH_W-1:0] free_slot_valid;
    logic [IQ_W-1:0]    free_slot [FETCH_W];
    logic [FETCH_W:0]   num_dispatch;
    logic [FETCH_W:0]   num_free;

    always_comb begin
        num_dispatch = '0;
        for (int s = 0; s < FETCH_W; s++) begin
            if (dispatch_valid[s]) num_dispatch = num_dispatch + 1;
        end

        num_free = '0;
        for (int s = 0; s < FETCH_W; s++) begin
            free_slot_valid[s] = 1'b0;
            free_slot[s] = '0;
        end

        for (int i = 0; i < IQ_SIZE; i++) begin
            if (!iq_entries[i].valid && (num_free < FETCH_W)) begin
                free_slot_valid[num_free] = 1'b1;
                free_slot[num_free] = i[IQ_W-1:0];
                num_free = num_free + 1;
            end
        end

        dispatch_ready = (num_free >= num_dispatch);
    end

    // Dispatch entry (all-or-nothing on dispatch_fire)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            for (int i = 0; i < IQ_SIZE; i++) begin
                iq_entries[i].valid <= 1'b0;
                iq_entries[i].age <= '0;
            end
        end else begin
            // Age update (saturating)
            if (!flush_valid) begin
                for (int i = 0; i < IQ_SIZE; i++) begin
                    if (iq_entries[i].valid && iq_entries[i].age < {IQ_W{1'b1}}) begin
                        iq_entries[i].age <= iq_entries[i].age + 1;
                    end
                end
            end

            if (flush_valid) begin
                // Invalidate entries in flush range
                for (int i = 0; i < IQ_SIZE; i++) begin
                    if (iq_entries[i].valid &&
                        iq_entries[i].brqid >= flush_brqid_bound) begin
                        iq_entries[i].valid <= 1'b0;
                    end
                end
            end

            // Deallocate issued entries
            for (int f = 0; f < NUM_FU; f++) begin
                if (issue_ack[f] && issue_slot_valid[f]) begin
                    iq_entries[issue_slot[f]].valid <= 1'b0;
                end
            end

            if (!flush_valid && dispatch_fire && dispatch_ready && (num_dispatch > 0)) begin
                int alloc_k;
                alloc_k = 0;
                for (int s = 0; s < FETCH_W; s++) begin
                    if (dispatch_valid[s]) begin
                        logic [IQ_W-1:0] idx;
                        idx = free_slot[alloc_k];
                        alloc_k = alloc_k + 1;

                        iq_entries[idx].valid <= 1'b1;
                        iq_entries[idx].fu <= dispatch_uop[s].fu;
                        iq_entries[idx].roqid <= dispatch_uop[s].roqid;
                        iq_entries[idx].brqid <= dispatch_uop[s].brqid;
                        iq_entries[idx].op <= dispatch_uop[s].op;
                        iq_entries[idx].pdest <= dispatch_uop[s].pdest;
                        iq_entries[idx].psrc1 <= dispatch_uop[s].psrc1;
                        iq_entries[idx].prdy1 <= dispatch_uop[s].prdy1;
                        iq_entries[idx].psrc2 <= dispatch_uop[s].psrc2;
                        iq_entries[idx].prdy2 <= dispatch_uop[s].prdy2;
                        iq_entries[idx].pred_taken <= dispatch_uop[s].pred_taken;
                        iq_entries[idx].pred_target <= dispatch_uop[s].pred_target;
                        iq_entries[idx].age <= '0;  // Youngest
                        iq_entries[idx].imm <= dispatch_uop[s].imm;
                        iq_entries[idx].fmt <= dispatch_uop[s].fmt;
                        iq_entries[idx].barrier_before <= dispatch_uop[s].issue_barrier_before;
                        iq_entries[idx].barrier_after <= dispatch_uop[s].issue_barrier_after;
                        iq_entries[idx].crdy <= !dispatch_uop[s].issue_barrier_before;
                    end
                end
            end
        end
    end
    
    // =========================================================================
    // Writeback Snoop (update operand ready status)
    // =========================================================================
    // Check three cases:
    // 1. Entry's prdy bit is already set
    // 2. Current cycle writeback matches psrc
    // 3. Next cycle writeback预告 matches psrc (wb_bus[i].next_valid/next_pdest)
    
    always_ff @(posedge clk) begin
        if (!flush_valid) begin
            for (int i = 0; i < IQ_SIZE; i++) begin
                if (iq_entries[i].valid) begin
                    // Snoop all writeback buses
                    for (int w = 0; w < NUM_FU; w++) begin
                        // Current cycle writeback
                        if (wb_bus[w].valid && wb_bus[w].pdest == iq_entries[i].psrc1) begin
                            iq_entries[i].prdy1 <= 1'b1;
                        end
                        if (wb_bus[w].valid && wb_bus[w].pdest == iq_entries[i].psrc2) begin
                            iq_entries[i].prdy2 <= 1'b1;
                        end
                        
                        // Next cycle预告
                        if (wb_bus[w].next_valid && wb_bus[w].next_pdest == iq_entries[i].psrc1) begin
                            iq_entries[i].prdy1 <= 1'b1;
                        end
                        if (wb_bus[w].next_valid && wb_bus[w].next_pdest == iq_entries[i].psrc2) begin
                            iq_entries[i].prdy2 <= 1'b1;
                        end
                    end
                end
            end
        end
    end
    
    // =========================================================================
    // Issue Logic (Oldest-First Priority)
    // For each FU, find the oldest ready entry with matching FU type
    // =========================================================================
    
    // Determine which FU types this queue handles
    function automatic logic fu_match(fu_t entry_fu, int fu_idx);
        case (IQ_TYPE)
            0: begin  // Integer queue
                return (entry_fu == FU_ALU1 && fu_idx == 0) ||
                       (entry_fu == FU_ALU2 && fu_idx == 1) ||
                       (entry_fu == FU_AGU  && fu_idx == 2);
            end
            1: begin  // FP queue
                return (entry_fu == FU_FPU1 && fu_idx == 3) ||
                       (entry_fu == FU_FPU2 && fu_idx == 4);
            end
            default: return 1'b0;
        endcase
    endfunction
    
    // Find oldest ready entry for each FU - using simple logic to avoid combinational loops
    logic [IQ_W:0]    max_age [NUM_FU];
    
    // Pre-compute ready status for all entries (simplified - no wb_bus bypass to avoid loops)
    logic entry_ready_vec [IQ_SIZE][NUM_FU];
    
    always_comb begin
        for (int i = 0; i < IQ_SIZE; i++) begin
            for (int f = 0; f < NUM_FU; f++) begin
                logic operands_ready;
                operands_ready = iq_entries[i].prdy1 && iq_entries[i].prdy2 && iq_entries[i].crdy;
                
                // Combine all conditions (wb_bus bypass removed to avoid combinational loops)
                entry_ready_vec[i][f] = iq_entries[i].valid && 
                                       fu_match(iq_entries[i].fu, f) && 
                                       operands_ready &&
                                       (!barrier_before_active || 
                                        (iq_entries[i].roqid <= barrier_roqid_limit));
            end
        end
    end
    
    always_comb begin
        // Initialize
        for (int f = 0; f < NUM_FU; f++) begin
            issue_slot[f] = '0;
            issue_slot_valid[f] = 1'b0;
            max_age[f] = '0;
        end
        
        // Search for oldest ready entry for each FU
        for (int i = 0; i < IQ_SIZE; i++) begin
            for (int f = 0; f < NUM_FU; f++) begin
                if (entry_ready_vec[i][f] && 
                    (!issue_slot_valid[f] || iq_entries[i].age > max_age[f])) begin
                    issue_slot[f] = i[IQ_W-1:0];
                    issue_slot_valid[f] = 1'b1;
                    max_age[f] = iq_entries[i].age;
                end
            end
        end
    end
    
    // Issue outputs (combinational) - generate for each FU
    genvar g;
    generate
        for (g = 0; g < NUM_FU; g++) begin : issue_gen
            always_comb begin
                if (issue_slot_valid[g]) begin
                    issue_valid[g] = 1'b1;
                    issue_uop[g].pc = 64'h0;
                    issue_uop[g].op = iq_entries[issue_slot[g]].op;
                    issue_uop[g].fu = iq_entries[issue_slot[g]].fu;
                    issue_uop[g].is_branch = (iq_entries[issue_slot[g]].fu == FU_ALU1 || 
                                              iq_entries[issue_slot[g]].fu == FU_ALU2) && 
                                             (iq_entries[issue_slot[g]].op == OP_BEQ || 
                                              iq_entries[issue_slot[g]].op == OP_BNE);
                    issue_uop[g].is_load = (iq_entries[issue_slot[g]].fu == FU_AGU) && 
                                           (iq_entries[issue_slot[g]].op == OP_LW || 
                                            iq_entries[issue_slot[g]].op == OP_LD);
                    issue_uop[g].is_store = (iq_entries[issue_slot[g]].fu == FU_AGU) && 
                                            (iq_entries[issue_slot[g]].op == OP_SW || 
                                             iq_entries[issue_slot[g]].op == OP_SD);
                    issue_uop[g].writes_rd = 1'b1;
                    issue_uop[g].ldest = 5'h0;
                    issue_uop[g].lsrc1 = 5'h0;
                    issue_uop[g].lsrc2 = 5'h0;
                    issue_uop[g].imm = iq_entries[issue_slot[g]].imm;
                    issue_uop[g].fmt = iq_entries[issue_slot[g]].fmt;
                    issue_uop[g].pdest = iq_entries[issue_slot[g]].pdest;
                    issue_uop[g].psrc1 = iq_entries[issue_slot[g]].psrc1;
                    issue_uop[g].prdy1 = iq_entries[issue_slot[g]].prdy1;
                    issue_uop[g].psrc2 = iq_entries[issue_slot[g]].psrc2;
                    issue_uop[g].prdy2 = iq_entries[issue_slot[g]].prdy2;
                    issue_uop[g].pdest_old = 7'h0;
                    issue_uop[g].roqid = iq_entries[issue_slot[g]].roqid;
                    issue_uop[g].brqid = iq_entries[issue_slot[g]].brqid;
                    issue_uop[g].pred_taken = iq_entries[issue_slot[g]].pred_taken;
                    issue_uop[g].pred_target = iq_entries[issue_slot[g]].pred_target;
                end else begin
                    issue_valid[g] = 1'b0;
                    issue_uop[g] = '0;
                end
            end
        end
    endgenerate
    
    // Deallocation handled in dispatch/age always_ff above

endmodule
