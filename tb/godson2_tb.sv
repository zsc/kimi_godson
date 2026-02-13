// Godson-2 Core Testbench
// Tests the out-of-order processor core

`include "godson2_defines.sv"

/* verilator lint_off UNOPTFLAT */
module godson2_tb;

    // =========================================================================
    // Clock and Reset
    // =========================================================================
    logic clk = 0;
    logic rst_n;
    
    always #5 clk = ~clk;
    
    // =========================================================================
    // DUT Signals
    // =========================================================================
    logic        imem_req_valid;
    logic [63:0] imem_req_addr;
    logic        imem_resp_valid;
    logic [127:0] imem_resp_data;
    
    logic        dmem_req_valid;
    logic        dmem_req_is_store;
    logic [63:0] dmem_req_addr;
    logic [63:0] dmem_req_wdata;
    logic [7:0]  dmem_req_strb;
    logic        dmem_resp_valid;
    logic [63:0] dmem_resp_rdata;
    
    logic [COMMIT_W-1:0] trace_valid;
    logic [63:0]         trace_pc [COMMIT_W];
    logic [7:0]          trace_op [COMMIT_W];
    logic [4:0]          trace_ldest [COMMIT_W];
    logic [PREG_W-1:0]   trace_pdest [COMMIT_W];
    logic [XLEN-1:0]     trace_wdata [COMMIT_W];
    logic                trace_halt;
    
    logic [63:0]         debug_pc;
    logic [ROQ_W:0]      debug_roq_count;
    
    // =========================================================================
    // DUT Instantiation
    // =========================================================================
    godson2_core u_dut (
        .clk(clk),
        .rst_n(rst_n),
        .imem_req_valid(imem_req_valid),
        .imem_req_addr(imem_req_addr),
        .imem_resp_valid(imem_resp_valid),
        .imem_resp_data(imem_resp_data),
        .dmem_req_valid(dmem_req_valid),
        .dmem_req_is_store(dmem_req_is_store),
        .dmem_req_addr(dmem_req_addr),
        .dmem_req_wdata(dmem_req_wdata),
        .dmem_req_strb(dmem_req_strb),
        .dmem_resp_valid(dmem_resp_valid),
        .dmem_resp_rdata(dmem_resp_rdata),
        .trace_valid(trace_valid),
        .trace_pc(trace_pc),
        .trace_op(trace_op),
        .trace_ldest(trace_ldest),
        .trace_pdest(trace_pdest),
        .trace_wdata(trace_wdata),
        .trace_halt(trace_halt),
        .debug_pc(debug_pc),
        .debug_roq_count(debug_roq_count)
    );
    
    // =========================================================================
    // Simple Instruction Memory - returns NOPs
    // =========================================================================
    always @(posedge clk) begin
        if (imem_req_valid) begin
            imem_resp_data <= {32'h00000013, 32'h00000013, 32'h00000013, 32'h00000013}; // NOPs
            imem_resp_valid <= 1'b1;
        end else begin
            imem_resp_valid <= 1'b0;
        end
    end
    
    // =========================================================================
    // Simple Data Memory - not responding
    // =========================================================================
    always @(posedge clk) begin
        dmem_resp_valid <= 1'b0;
        dmem_resp_rdata <= '0;
    end
    
    // =========================================================================
    // Test
    // =========================================================================
    integer cycle_count;
    
    initial begin
        $display("============================================");
        $display("Godson-2 OoO Core Testbench (Simple)");
        $display("============================================");
        
        rst_n = 0;
        cycle_count = 0;
        
        // Release reset
        repeat(5) @(posedge clk);
        rst_n = 1;
        
        // Run for 20 cycles
        for (cycle_count = 0; cycle_count < 20; cycle_count++) begin
            @(posedge clk);
            
            // Display commit trace
            if (trace_valid != 0) begin
                $display("Cycle %0d: Commit", cycle_count);
            end
        end
        
        $display("\n=== Test Complete ===");
        $display("Final PC: %h, ROQ count: %0d", debug_pc, debug_roq_count);
        $finish;
    end
    
    // =========================================================================
    // Waveform Dump
    // =========================================================================
    initial begin
        $dumpfile("godson2_tb.vcd");
        $dumpvars(0, godson2_tb);
    end

endmodule
