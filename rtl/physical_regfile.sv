/* verilator lint_off UNOPTFLAT */
// Physical Register File (PRF)
// 128-entry integer register file with 4 read ports, 5 write ports
// Supports bypassing for same-cycle write->read

`include "godson2_defines.sv"

module physical_regfile (
    input  logic        clk,
    input  logic        rst_n,
    
    // Read ports (4 read ports for up to 2 instructions being issued)
    input  logic [PREG_W-1:0]   raddr1, raddr2, raddr3, raddr4,
    output logic [XLEN-1:0]     rdata1, rdata2, rdata3, rdata4,
    
    // Bypass inputs (for same-cycle forwarding)
    input  logic                bypass_valid [NUM_FU],
    input  logic [PREG_W-1:0]   bypass_pdest [NUM_FU],
    input  logic [XLEN-1:0]     bypass_value [NUM_FU],
    
    // Write ports (from FUs)
    input  logic                wen1, wen2, wen3, wen4, wen5,
    input  logic [PREG_W-1:0]   waddr1, waddr2, waddr3, waddr4, waddr5,
    input  logic [XLEN-1:0]     wdata1, wdata2, wdata3, wdata4, wdata5
);

    // =========================================================================
    // Register File Array
    // =========================================================================
    logic [XLEN-1:0] prf [INT_PRF_SIZE];
    
    // =========================================================================
    // Write Logic
    // =========================================================================
    always_ff @(posedge clk) begin
        if (wen1) prf[waddr1] <= wdata1;
        if (wen2) prf[waddr2] <= wdata2;
        if (wen3) prf[waddr3] <= wdata3;
        if (wen4) prf[waddr4] <= wdata4;
        if (wen5) prf[waddr5] <= wdata5;
    end
    
    // =========================================================================
    // Read with Bypass Logic
    // Check for bypass matches before reading from array
    // =========================================================================
    
    // Helper function for read with bypass
    function automatic logic [XLEN-1:0] read_with_bypass(
        logic [PREG_W-1:0] raddr,
        logic [XLEN-1:0]   rf_data
    );
        logic [XLEN-1:0] result;
        logic bypass_hit;
        
        bypass_hit = 1'b0;
        result = rf_data;
        
        // Check all write ports and bypass inputs
        if (wen1 && waddr1 == raddr) begin
            result = wdata1;
            bypass_hit = 1'b1;
        end else if (wen2 && waddr2 == raddr) begin
            result = wdata2;
            bypass_hit = 1'b1;
        end else if (wen3 && waddr3 == raddr) begin
            result = wdata3;
            bypass_hit = 1'b1;
        end else if (wen4 && waddr4 == raddr) begin
            result = wdata4;
            bypass_hit = 1'b1;
        end else if (wen5 && waddr5 == raddr) begin
            result = wdata5;
            bypass_hit = 1'b1;
        end else begin
            // Check bypass inputs (for same-cycle forwarding from issue stage)
            for (int i = 0; i < NUM_FU; i++) begin
                if (bypass_valid[i] && bypass_pdest[i] == raddr) begin
                    result = bypass_value[i];
                    bypass_hit = 1'b1;
                end
            end
        end
        
        return result;
    endfunction
    
    // =========================================================================
    // Read Logic (asynchronous with bypass)
    // =========================================================================
    always_comb begin
        rdata1 = read_with_bypass(raddr1, prf[raddr1]);
        rdata2 = read_with_bypass(raddr2, prf[raddr2]);
        rdata3 = read_with_bypass(raddr3, prf[raddr3]);
        rdata4 = read_with_bypass(raddr4, prf[raddr4]);
    end
    
    // =========================================================================
    // Initialization (for simulation)
    // =========================================================================
    integer init_idx;
    initial begin
        for (init_idx = 0; init_idx < INT_PRF_SIZE; init_idx = init_idx + 1) begin
            prf[init_idx] = '0;
        end
    end

endmodule
