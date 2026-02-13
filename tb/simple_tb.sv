`include "godson2_defines.sv"

module simple_tb;
    logic clk = 0;
    logic rst_n;
    
    always #5 clk = ~clk;
    
    // Simple test - just reset and run a few cycles
    initial begin
        $dumpfile("simple.vcd");
        $dumpvars(0, simple_tb);
        
        rst_n = 0;
        #20;
        rst_n = 1;
        
        #100;
        $finish;
    end
    
    // DUT signals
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
    
    // DUT instantiation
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
        .trace_pc(),
        .trace_op(),
        .trace_ldest(),
        .trace_pdest(),
        .trace_wdata(),
        .trace_halt(),
        .debug_pc(),
        .debug_roq_count()
    );
    
    // Simple memory model
    always @(posedge clk) begin
        imem_resp_valid <= imem_req_valid;
        if (imem_req_valid) begin
            imem_resp_data <= {32'h00000013, 32'h00000013, 32'h00000013, 32'h00000013}; // NOPs
        end
        dmem_resp_valid <= 1'b0;
    end

endmodule
