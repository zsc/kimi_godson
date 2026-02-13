/* verilator lint_off UNOPTFLAT */
// Simplified CAM Register Map Table (Icarus-compatible)

`include "godson2_defines.sv"

module cam_map_table (
    input  logic        clk,
    input  logic        rst_n,
    
    input  logic                    rename_valid [FETCH_W],
    input  logic [LREG_W-1:0]       rename_lsrc1 [FETCH_W],
    input  logic [LREG_W-1:0]       rename_lsrc2 [FETCH_W],
    input  logic [LREG_W-1:0]       rename_ldest [FETCH_W],
    input  logic                    rename_writes_rd [FETCH_W],
    input  logic [BRQ_W-1:0]        rename_brqid [FETCH_W],
    
    output logic [PREG_W-1:0]       rename_psrc1 [FETCH_W],
    output logic [PREG_W-1:0]       rename_psrc2 [FETCH_W],
    output logic                    rename_prdy1 [FETCH_W],
    output logic                    rename_prdy2 [FETCH_W],
    output logic [PREG_W-1:0]       rename_pdest [FETCH_W],
    output logic [PREG_W-1:0]       rename_pdest_old [FETCH_W],
    output logic                    rename_ready,
    input  logic                    rename_fire,
    
    input  logic                    wb_valid,
    input  logic [PREG_W-1:0]       wb_pdest,
    
    input  logic                    commit_valid [COMMIT_W],
    input  logic [PREG_W-1:0]       commit_pdest [COMMIT_W],
    input  logic [PREG_W-1:0]       commit_pdest_old [COMMIT_W],
    
    input  logic                    flush_valid,
    input  logic [BRQ_SIZE-1:0]     flush_brmask,
    input  logic [BRQ_W-1:0]        flush_brqid_bound,
    output logic                    flush_done,
    
    output logic [PREG_W:0]         free_list_cnt
);

    // Map table as separate arrays (Icarus-friendly)
    map_state_t map_state [INT_PRF_SIZE];
    logic [LREG_W-1:0] map_name [INT_PRF_SIZE];
    logic map_valid [INT_PRF_SIZE];
    logic [BRQ_W-1:0] map_brqid [INT_PRF_SIZE];
    
    // Free list
    logic [PREG_W-1:0] free_list [INT_PRF_SIZE];
    logic [PREG_W:0]   free_head, free_tail;
    logic [PREG_W:0]   free_count;
    
    // Temp maps
    logic [PREG_W-1:0] temp_latest_map [0:31];
    logic [FETCH_W-1:0] rename_success;
    logic [FETCH_W:0] num_allocated;
    logic [COMMIT_W:0] num_freed;
    
    // Initialize free list
    integer init_i;
    initial begin
        for (init_i = 0; init_i < 96; init_i = init_i + 1) begin
            free_list[init_i] = 32 + init_i[6:0];
        end
    end
    
    // Reset and initialization
    integer rst_i;
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            // Initialize map table: r0-r31 -> p0-p31
            for (rst_i = 0; rst_i < INT_PRF_SIZE; rst_i = rst_i + 1) begin
                if (rst_i < 32) begin
                    map_state[rst_i] <= MAP_COMMIT;
                    map_name[rst_i] <= rst_i[4:0];
                    map_valid[rst_i] <= 1'b1;
                    map_brqid[rst_i] <= '0;
                end else begin
                    map_state[rst_i] <= MAP_EMPTY;
                    map_name[rst_i] <= '0;
                    map_valid[rst_i] <= 1'b0;
                    map_brqid[rst_i] <= '0;
                end
            end
            free_head <= '0;
            free_tail <= '0;
            free_count <= INT_PRF_SIZE - 32;
            flush_done <= 1'b0;
        end else begin
            // Writeback
            if (wb_valid) begin
                map_state[wb_pdest] <= MAP_WRITEBACK;
            end
            
            // Commit
            for (int i = 0; i < COMMIT_W; i = i + 1) begin
                if (commit_valid[i]) begin
                    map_state[commit_pdest[i]] <= MAP_COMMIT;
                end
            end
            
            // Rename
            if (rename_fire) begin
                for (int i = 0; i < FETCH_W; i = i + 1) begin
                    if (rename_valid[i] && rename_writes_rd[i]) begin
                        map_state[rename_pdest[i]] <= MAP_MAPPED;
                        map_name[rename_pdest[i]] <= rename_ldest[i];
                        map_valid[rename_pdest[i]] <= 1'b1;
                        map_brqid[rename_pdest[i]] <= rename_brqid[i];
                        map_valid[rename_pdest_old[i]] <= 1'b0;
                    end
                end
            end
            
            // Free list management
            if (rename_fire && num_allocated > 0) begin
                free_head <= free_head + num_allocated;
            end
            if (num_freed > 0) begin
                for (int i = 0; i < COMMIT_W; i = i + 1) begin
                    if (commit_valid[i] && commit_pdest_old[i] >= 32) begin
                        free_list[free_tail + i] <= commit_pdest_old[i];
                    end
                end
                free_tail <= free_tail + num_freed;
            end
            
            free_count <= free_count + num_freed - (rename_fire ? num_allocated : '0);
        end
    end
    
    // Combinational rename logic
    integer cam_i, slot, r;
    always_comb begin
        // CAM lookup for each logical register
        for (r = 0; r < 32; r = r + 1) begin
            temp_latest_map[r] = '0;
            for (cam_i = 0; cam_i < INT_PRF_SIZE; cam_i = cam_i + 1) begin
                if (map_name[cam_i] == r[4:0] && map_valid[cam_i]) begin
                    temp_latest_map[r] = cam_i[PREG_W-1:0];
                end
            end
        end
        
        num_allocated = '0;
        rename_success = '0;
        
        // Process each slot
        for (slot = 0; slot < FETCH_W; slot = slot + 1) begin
            if (rename_valid[slot]) begin
                rename_psrc1[slot] = temp_latest_map[rename_lsrc1[slot]];
                rename_psrc2[slot] = temp_latest_map[rename_lsrc2[slot]];
                rename_prdy1[slot] = (map_state[rename_psrc1[slot]] == MAP_WRITEBACK) || 
                                     (map_state[rename_psrc1[slot]] == MAP_COMMIT);
                rename_prdy2[slot] = (map_state[rename_psrc2[slot]] == MAP_WRITEBACK) || 
                                     (map_state[rename_psrc2[slot]] == MAP_COMMIT);
                
                if (rename_writes_rd[slot]) begin
                    if (free_count > num_allocated) begin
                        rename_pdest[slot] = free_list[free_head + num_allocated];
                        rename_pdest_old[slot] = temp_latest_map[rename_ldest[slot]];
                        temp_latest_map[rename_ldest[slot]] = rename_pdest[slot];
                        num_allocated = num_allocated + 1;
                        rename_success[slot] = 1'b1;
                    end else begin
                        rename_success[slot] = 1'b0;
                    end
                end else begin
                    rename_pdest[slot] = '0;
                    rename_pdest_old[slot] = '0;
                    rename_success[slot] = 1'b1;
                end
            end else begin
                rename_psrc1[slot] = '0;
                rename_psrc2[slot] = '0;
                rename_prdy1[slot] = 1'b0;
                rename_prdy2[slot] = 1'b0;
                rename_pdest[slot] = '0;
                rename_pdest_old[slot] = '0;
                rename_success[slot] = 1'b1;
            end
        end
        
        rename_ready = &rename_success;
    end
    
    // Commit freed registers
    integer freed_cnt, i;
    always_comb begin
        num_freed = '0;
        for (i = 0; i < COMMIT_W; i = i + 1) begin
            if (commit_valid[i] && commit_pdest_old[i] >= 32) begin
                num_freed = num_freed + 1;
            end
        end
    end
    
    assign free_list_cnt = free_count;

endmodule
