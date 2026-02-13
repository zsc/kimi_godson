/* verilator lint_off UNOPTFLAT */
// Branch Queue (BRQ)
// Tracks branch predictions and supports misprediction recovery
// One entry per basic block (sequence of instructions between branches)

`include "godson2_defines.sv"

module brq (
    input  logic        clk,
    input  logic        rst_n,
    
    // Dispatch interface (when a branch is decoded)
    input  logic                    br_alloc_valid,
    input  logic [63:0]             br_alloc_pc,
    input  logic [63:0]             br_alloc_target,
    input  logic                    br_alloc_pred_taken,
    input  logic [ROQ_W-1:0]        br_alloc_roqid,
    output logic [BRQ_W-1:0]        br_alloc_brqid,
    output logic                    br_alloc_ready,
    
    // Current brqid for non-branch instructions
    output logic [BRQ_W-1:0]        current_brqid,
    
    // Branch resolution (from execute/writeback)
    input  logic                    br_resolve_valid,
    input  logic [BRQ_W-1:0]        br_resolve_brqid,
    input  logic                    br_resolve_mispredict,
    input  logic                    br_resolve_actual_taken,
    input  logic [63:0]             br_resolve_actual_target,
    
    // Branch bus output
    output br_bus_t                 br_bus,
    
    // Flush interface
    input  logic                    flush_valid,
    output logic [BRQ_SIZE-1:0]     flush_brmask,
    output logic [BRQ_W-1:0]        flush_brqid_bound
);

    // =========================================================================
    // BRQ Entry Structure
    // =========================================================================
    typedef struct packed {
        logic        valid;
        logic [63:0] pc;
        logic [63:0] target;       // Predicted target
        logic        pred_taken;   // Prediction
        logic [ROQ_W-1:0] roqid;   // Associated ROQ entry
        logic        resolved;     // Has been resolved
        logic        mispredict;   // Was a mispredict
    } brq_entry_t;
    
    brq_entry_t brq_entries [BRQ_SIZE];
    
    // =========================================================================
    // Allocation Pointer
    // Circular buffer: next entry to allocate
    // =========================================================================
    logic [BRQ_W:0]   alloc_ptr;     // Extra bit for wrap detection
    logic [BRQ_W-1:0] alloc_idx;
    logic             alloc_phase;
    
    assign alloc_idx = alloc_ptr[BRQ_W-1:0];
    assign alloc_phase = alloc_ptr[BRQ_W];
    
    // Current brqid for non-branch instructions (current basic block)
    // Points to the most recently allocated branch entry (or 0 initially)
    logic [BRQ_W-1:0] cur_brqid;
    
    assign current_brqid = cur_brqid;
    
    // =========================================================================
    // Allocation Logic
    // =========================================================================
    logic brq_full;
    
    // Check if BRQ is full (simplified: within 2 of wrapping)
    always_comb begin
        brq_full = 1'b0;
        for (int i = 0; i < BRQ_SIZE; i++) begin
            if (!brq_entries[i].valid) begin
                // Find first invalid entry
                if (i[BRQ_W-1:0] == ((alloc_idx + 2) & (BRQ_SIZE-1))) begin
                    brq_full = 1'b1;
                end
            end
        end
    end
    
    assign br_alloc_ready = !brq_full;
    assign br_alloc_brqid = alloc_idx;
    
    // Allocation
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            alloc_ptr <= '0;
            cur_brqid <= '0;
            for (int i = 0; i < BRQ_SIZE; i++) begin
                brq_entries[i].valid <= 1'b0;
            end
        end else begin
            if (flush_valid) begin
                // Invalidate entries from resolved branch onwards
                for (int i = 0; i < BRQ_SIZE; i++) begin
                    if (brq_entries[i].valid && 
                        i[BRQ_W-1:0] >= br_resolve_brqid) begin
                        brq_entries[i].valid <= 1'b0;
                    end
                end
                // Reset alloc pointer to resolved branch + 1
                alloc_ptr <= {~alloc_phase, br_resolve_brqid} + 1;
                cur_brqid <= br_resolve_brqid;
            end else if (br_alloc_valid && br_alloc_ready) begin
                // Allocate new entry
                brq_entries[alloc_idx].valid <= 1'b1;
                brq_entries[alloc_idx].pc <= br_alloc_pc;
                brq_entries[alloc_idx].target <= br_alloc_target;
                brq_entries[alloc_idx].pred_taken <= br_alloc_pred_taken;
                brq_entries[alloc_idx].roqid <= br_alloc_roqid;
                brq_entries[alloc_idx].resolved <= 1'b0;
                brq_entries[alloc_idx].mispredict <= 1'b0;
                
                // Update cur_brqid to this branch's ID (for subsequent instructions)
                cur_brqid <= alloc_idx;
                
                // Advance alloc pointer
                alloc_ptr <= alloc_ptr + 1;
            end
        end
    end
    
    // =========================================================================
    // Branch Resolution
    // =========================================================================
    always_ff @(posedge clk) begin
        if (br_resolve_valid) begin
            brq_entries[br_resolve_brqid].resolved <= 1'b1;
            brq_entries[br_resolve_brqid].mispredict <= br_resolve_mispredict;
        end
    end
    
    // =========================================================================
    // Branch Bus Generation
    // When a mispredict is detected, generate brbus with recovery info
    // =========================================================================
    logic [BRQ_SIZE-1:0] brmask;
    
    // Generate brmask: all brqids from mispredicted branch+1 to current
    function automatic logic [BRQ_SIZE-1:0] gen_brmask(logic [BRQ_W-1:0] mispred_id,
                                                        logic [BRQ_W-1:0] cur_id);
        logic [BRQ_SIZE-1:0] mask;
        mask = '0;
        for (int i = 0; i < BRQ_SIZE; i++) begin
            // Set bits for entries after mispredicted branch
            if (mispred_id < cur_id) begin
                // No wrap
                if (i[BRQ_W-1:0] > mispred_id && i[BRQ_W-1:0] <= cur_id) begin
                    mask[i] = 1'b1;
                end
            end else if (mispred_id > cur_id) begin
                // Wrap around
                if (i[BRQ_W-1:0] > mispred_id || i[BRQ_W-1:0] <= cur_id) begin
                    mask[i] = 1'b1;
                end
            end
        end
        return mask;
    endfunction
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            br_bus.valid <= 1'b0;
            br_bus.roqid <= '0;
            br_bus.brqid <= '0;
            br_bus.mispredict <= 1'b0;
            br_bus.correct_taken <= 1'b0;
            br_bus.correct_target <= '0;
            br_bus.brmask <= '0;
            br_bus.redirect_pc <= '0;
        end else begin
            if (br_resolve_valid && br_resolve_mispredict) begin
                br_bus.valid <= 1'b1;
                br_bus.roqid <= brq_entries[br_resolve_brqid].roqid;
                br_bus.brqid <= br_resolve_brqid;
                br_bus.mispredict <= 1'b1;
                br_bus.correct_taken <= br_resolve_actual_taken;
                br_bus.correct_target <= br_resolve_actual_target;
                br_bus.brmask <= gen_brmask(br_resolve_brqid, cur_brqid);
                br_bus.redirect_pc <= br_resolve_actual_taken ? 
                                      br_resolve_actual_target :
                                      brq_entries[br_resolve_brqid].pc + 4;
            end else begin
                br_bus.valid <= 1'b0;
                br_bus.mispredict <= 1'b0;
            end
        end
    end
    
    // Combinational brmask output for flush interface
    always_comb begin
        if (br_resolve_valid && br_resolve_mispredict) begin
            flush_brmask = gen_brmask(br_resolve_brqid, cur_brqid);
            flush_brqid_bound = br_resolve_brqid;
        end else if (flush_valid) begin
            flush_brmask = gen_brmask(br_resolve_brqid, cur_brqid);
            flush_brqid_bound = br_resolve_brqid;
        end else begin
            flush_brmask = '0;
            flush_brqid_bound = '0;
        end
    end

endmodule
