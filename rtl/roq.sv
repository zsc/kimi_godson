/* verilator lint_off UNOPTFLAT */
// Reorder Queue (ROQ)
// Manages in-order commit and precise exceptions
// All instructions stay in ROQ from rename to commit

`include "godson2_defines.sv"

module roq (
    input  logic        clk,
    input  logic        rst_n,
    
    // Dispatch interface (from rename)
    input  logic                    dispatch_valid [FETCH_W],
    input  uop_t                    dispatch_uop [FETCH_W],
    output logic [ROQ_W-1:0]        dispatch_roqid [FETCH_W],
    output logic                    dispatch_ready,  // ROQ has space
    input  logic                    dispatch_fire,   // Core accepted this dispatch group
    
    // Writeback interface
    input  logic                    wb_valid,
    input  logic [ROQ_W-1:0]        wb_roqid,
    input  logic                    wb_is_branch,
    input  logic                    wb_ex,
    input  logic [5:0]              wb_excode,
    input  logic [XLEN-1:0]         wb_value,
    
    // Branch bus formation (brbus)
    output logic                    brbus_valid,
    output logic [ROQ_W-1:0]        brbus_roqid,
    output logic [BRQ_W-1:0]        brbus_brqid,
    
    // Commit interface
    output commit_t                 commit [COMMIT_W],
    output logic                    commit_ex,
    output logic [5:0]              commit_excode,
    output logic [63:0]             commit_ex_pc,
    
    // Exception/Flush interface
    output logic                    exception_valid,
    output logic [63:0]             exception_pc,
    
    // Flush control
    input  logic                    flush_valid,
    input  logic [BRQ_SIZE-1:0]     flush_brmask,
    input  logic [BRQ_W-1:0]        flush_brqid_bound,
    output logic [ROQ_W-1:0]        roq_head,
    output logic [ROQ_W-1:0]        roq_tail,
    output logic [ROQ_W:0]          roq_count
);

    // =========================================================================
    // ROQ Entry Structure
    // =========================================================================
    typedef struct packed {
        roq_state_t         state;
        logic [7:0]         op;
        logic [PREG_W-1:0]  pdest;
        logic [PREG_W-1:0]  pdest_old;
        logic [BRQ_W-1:0]   brqid;
        logic               ex;
        logic [5:0]         excode;
        logic [63:0]        pc;
        logic [XLEN-1:0]    result;
        
        // Instruction type flags
        logic               is_branch;
        logic               is_store;
        logic               is_load;
    } roq_entry_t;
    
    roq_entry_t roq_entries [ROQ_SIZE];
    
    // =========================================================================
    // Head/Tail Pointers
    // =========================================================================
    logic [ROQ_W:0]   head;  // Extra bit for full/empty detection
    logic [ROQ_W:0]   tail;
    logic [ROQ_W-1:0] head_idx, tail_idx;
    logic             head_phase, tail_phase;
    
    assign head_idx = head[ROQ_W-1:0];
    assign tail_idx = tail[ROQ_W-1:0];
    assign head_phase = head[ROQ_W];
    assign tail_phase = tail[ROQ_W];
    
    // =========================================================================
    // Dispatch Logic
    // =========================================================================
    logic [FETCH_W:0] num_dispatch;
    logic [ROQ_W:0]   next_tail;
    logic             has_space;
    
    always_comb begin
        num_dispatch = '0;
        for (int i = 0; i < FETCH_W; i++) begin
            if (dispatch_valid[i]) num_dispatch = num_dispatch + 1;
        end
        
        next_tail = tail + num_dispatch;
        // Check if there's enough space
        has_space = (roq_count + num_dispatch) <= ROQ_SIZE;
    end
    
    always_comb begin
        dispatch_ready = has_space && !exception_valid;
    end
    
    // Generate ROQ IDs for dispatching instructions
    always_comb begin
        for (int i = 0; i < FETCH_W; i++) begin
            dispatch_roqid[i] = tail_idx + i[ROQ_W-1:0];
        end
    end
    
    // =========================================================================
    // Dispatch Entry Update
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            tail <= '0;
        end else begin
            if (flush_valid) begin
                // Reset tail to head (clear all entries)
                tail <= head;
            end else if (dispatch_fire && num_dispatch > 0) begin
                tail <= next_tail;
            end
        end
    end
    
    // Write dispatch entries
    always_ff @(posedge clk) begin
        if (dispatch_fire && num_dispatch > 0) begin
            for (int i = 0; i < FETCH_W; i++) begin
                if (dispatch_valid[i]) begin
                    logic [ROQ_W-1:0] idx;
                    idx = tail_idx + i[ROQ_W-1:0];
                    roq_entries[idx].state     <= ROQ_MAPPED;
                    roq_entries[idx].op        <= dispatch_uop[i].op;
                    roq_entries[idx].pdest     <= dispatch_uop[i].pdest;
                    roq_entries[idx].pdest_old <= dispatch_uop[i].pdest_old;
                    roq_entries[idx].brqid     <= dispatch_uop[i].brqid;
                    roq_entries[idx].ex        <= 1'b0;
                    roq_entries[idx].excode    <= '0;
                    roq_entries[idx].pc        <= dispatch_uop[i].pc;
                    roq_entries[idx].is_branch <= dispatch_uop[i].is_branch;
                    roq_entries[idx].is_store  <= dispatch_uop[i].is_store;
                    roq_entries[idx].is_load   <= dispatch_uop[i].is_load;
                end
            end
        end
    end
    
    // =========================================================================
    // Writeback Logic
    // =========================================================================
    always_ff @(posedge clk) begin
        if (wb_valid) begin
            if (wb_is_branch) begin
                roq_entries[wb_roqid].state <= ROQ_BRWTBK;
            end else begin
                roq_entries[wb_roqid].state <= ROQ_WRITEBACK;
            end
            roq_entries[wb_roqid].result <= wb_value;
            
            // Update exception info if any
            if (wb_ex) begin
                roq_entries[wb_roqid].ex     <= 1'b1;
                roq_entries[wb_roqid].excode <= wb_excode;
            end
        end
    end
    
    // =========================================================================
    // Branch Bus Formation
    // Find oldest ROQ_BRWTBK entry and form brbus
    // =========================================================================
    logic [ROQ_W-1:0] brwtbk_entry;
    logic             brwtbk_found;
    
    always_comb begin
        brwtbk_found = 1'b0;
        brwtbk_entry = '0;
        
        // Search from head to tail for oldest BRWTBK entry
        for (int i = 0; i < ROQ_SIZE; i++) begin
            if (head_phase == tail_phase) begin
                // No wrap: head <= tail
                if (i >= head_idx && i < tail_idx) begin
                    if (roq_entries[i].state == ROQ_BRWTBK && !brwtbk_found) begin
                        brwtbk_found = 1'b1;
                        brwtbk_entry = i[ROQ_W-1:0];
                    end
                end
            end else begin
                // Wrap: tail < head
                if (i >= head_idx || i < tail_idx) begin
                    if (roq_entries[i].state == ROQ_BRWTBK && !brwtbk_found) begin
                        brwtbk_found = 1'b1;
                        brwtbk_entry = i[ROQ_W-1:0];
                    end
                end
            end
        end
    end
    
    always_comb begin
        brbus_valid = brwtbk_found;
        brbus_roqid = brwtbk_entry;
        brbus_brqid = brwtbk_found ? roq_entries[brwtbk_entry].brqid : '0;
    end
    
    // Mark BRWTBK as WRITEBACK after brbus formation
    always_ff @(posedge clk) begin
        if (brbus_valid) begin
            roq_entries[brbus_roqid].state <= ROQ_WRITEBACK;
        end
    end
    
    // =========================================================================
    // Commit Logic
    // Commit up to COMMIT_W consecutive entries starting from head
    // Only commit if: state==WRITEBACK && !ex
    // Stop at first exception
    // =========================================================================
    logic [COMMIT_W:0]  num_commit;
    logic [COMMIT_W-1:0] can_commit;
    logic               head_ex;
    logic [ROQ_W:0]     next_head;
    
    always_comb begin
        num_commit = '0;
        can_commit = '0;
        
        for (int i = 0; i < COMMIT_W; i++) begin
            logic [ROQ_W-1:0] check_idx;
            logic in_range;
            check_idx = head_idx + i[ROQ_W-1:0];
            
            // Check if this index is valid (within head..tail)
            if (head_phase == tail_phase) begin
                in_range = (check_idx >= head_idx) && (check_idx < tail_idx);
            end else begin
                in_range = (check_idx >= head_idx) || (check_idx < tail_idx);
            end
            
            if (in_range && 
                roq_entries[check_idx].state == ROQ_WRITEBACK &&
                !roq_entries[check_idx].ex &&
                num_commit == i) begin
                can_commit[i] = 1'b1;
                num_commit = num_commit + 1;
            end
        end
        
        next_head = head + num_commit;
    end
    
    // Check if head has exception
    always_comb begin
        head_ex = (head_idx != tail_idx || head_phase != tail_phase) &&
                  (roq_entries[head_idx].state == ROQ_WRITEBACK) &&
                  roq_entries[head_idx].ex;

        exception_valid = head_ex;
        exception_pc = head_ex ? roq_entries[head_idx].pc : '0;
        commit_ex = head_ex;
        commit_excode = head_ex ? roq_entries[head_idx].excode : '0;
        commit_ex_pc = head_ex ? roq_entries[head_idx].pc : '0;
    end
    
    // =========================================================================
    // Commit Outputs
    // =========================================================================
    always_comb begin
        for (int i = 0; i < COMMIT_W; i++) begin
            if (i < num_commit) begin
                logic [ROQ_W-1:0] idx;
                idx = head_idx + i[ROQ_W-1:0];
                commit[i].valid = 1'b1;
                commit[i].roqid = idx;
                commit[i].op = roq_entries[idx].op;
                commit[i].pdest = roq_entries[idx].pdest;
                commit[i].wdata = roq_entries[idx].result;
                commit[i].is_store = roq_entries[idx].is_store;
                commit[i].store_addr = '0;  // Filled by memq
                commit[i].store_data = roq_entries[idx].result;
                commit[i].store_strb = '0;
                commit[i].ex = 1'b0;
            end else begin
                commit[i] = '0;
            end
        end
    end
    
    // =========================================================================
    // Head Update
    // =========================================================================
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            head <= '0;
        end else begin
            if (flush_valid) begin
                // Keep head at exception PC, will be updated by redirect
                head <= next_head;  // Actually should redirect PC
            end else if (num_commit > 0) begin
                head <= next_head;
            end
        end
    end
    
    // =========================================================================
    // Flush / Recovery
    // =========================================================================
    function automatic logic in_flush_range(logic [BRQ_W-1:0] entry_brqid);
        return entry_brqid >= flush_brqid_bound;
    endfunction
    
    always_ff @(posedge clk) begin
        if (flush_valid) begin
            // Mark entries in flush range as empty
            for (int i = 0; i < ROQ_SIZE; i++) begin
                if (roq_entries[i].state != ROQ_EMPTY && 
                    in_flush_range(roq_entries[i].brqid)) begin
                    roq_entries[i].state <= ROQ_EMPTY;
                end
            end
        end
    end
    
    // =========================================================================
    // Status
    // =========================================================================
    always_comb begin
        if (head_phase == tail_phase) begin
            roq_count = tail_idx - head_idx;
        end else begin
            roq_count = ROQ_SIZE - head_idx + tail_idx;
        end
    end
    
    assign roq_head = head_idx;
    assign roq_tail = tail_idx;

endmodule
