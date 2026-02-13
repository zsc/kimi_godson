// Godson-2 Core Testbench with HEX file support
// Loads instruction memory from hex file for end-to-end testing

`include "godson2_defines.sv"

module hex_tb (
    output logic test_passed
);

    // =========================================================================
    // Parameters (can be overridden from command line)
    // =========================================================================
    parameter string IMEM_HEX_FILE = "program.hex";
    parameter longint EXPECTED_RESULT = 64'h0;
    parameter int MAX_CYCLES = 10000;
    parameter longint IMEM_BASE = 64'h1000;
    parameter longint DMEM_SIZE = 64'h10000;  // 64KB data memory
    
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
    // Instruction Memory (loaded from hex file)
    // =========================================================================
    localparam IMEM_SIZE = 16384;  // 16K instructions (64KB)
    logic [31:0] imem [0:IMEM_SIZE-1];
    
    // Load hex file at startup
    initial begin
        string hex_file;
        int file;
        string line;
        int addr;
        logic [31:0] data;
        
        // Initialize to NOPs
        for (int i = 0; i < IMEM_SIZE; i++) begin
            imem[i] = 32'h00000013;  // NOP (addi x0, x0, 0)
        end
        
        // Read hex file
        if ($value$plusargs("imem=%s", hex_file)) begin
            $display("Loading instruction memory from: %s", hex_file);
        end else begin
            hex_file = IMEM_HEX_FILE;
            $display("Loading instruction memory from default: %s", hex_file);
        end
        
        file = $fopen(hex_file, "r");
        if (file == 0) begin
            $display("ERROR: Cannot open hex file: %s", hex_file);
            $finish;
        end
        
        addr = 0;
        while (!$feof(file)) begin
            if ($fscanf(file, "%h\n", data) == 1) begin
                imem[addr] = data;
                addr++;
                if (addr >= IMEM_SIZE) begin
                    $display("WARNING: Hex file too large, truncated to %0d instructions", IMEM_SIZE);
                    break;
                end
            end
        end
        $fclose(file);
        $display("Loaded %0d instructions", addr);
    end
    
    // Instruction fetch (fetch 4 instructions per request)
    always @(posedge clk) begin
        if (imem_req_valid) begin
            int word_addr;
            word_addr = int'((imem_req_addr - IMEM_BASE) >> 2);
            if (word_addr >= 0 && word_addr + 3 < IMEM_SIZE) begin
                imem_resp_data <= {imem[word_addr+3], imem[word_addr+2], 
                                   imem[word_addr+1], imem[word_addr]};
            end else begin
                imem_resp_data <= {32'h00000013, 32'h00000013, 32'h00000013, 32'h00000013};
            end
            imem_resp_valid <= 1'b1;
        end else begin
            imem_resp_valid <= 1'b0;
        end
    end
    
    // =========================================================================
    // Data Memory (simple byte-addressable memory)
    // =========================================================================
    logic [7:0] dmem [0:DMEM_SIZE-1];
    
    initial begin
        // Clear data memory
        for (longint i = 0; i < DMEM_SIZE; i++) begin
            dmem[i] = 8'h00;
        end
    end
    
    // Data memory access
    always @(posedge clk) begin
        dmem_resp_valid <= 1'b0;
        
        if (dmem_req_valid) begin
            longint addr;
            addr = dmem_req_addr;
            
            if (addr < DMEM_SIZE - 7) begin
                if (dmem_req_is_store) begin
                    // Store
                    if (dmem_req_strb[0]) dmem[addr]   <= dmem_req_wdata[7:0];
                    if (dmem_req_strb[1]) dmem[addr+1] <= dmem_req_wdata[15:8];
                    if (dmem_req_strb[2]) dmem[addr+2] <= dmem_req_wdata[23:16];
                    if (dmem_req_strb[3]) dmem[addr+3] <= dmem_req_wdata[31:24];
                    if (dmem_req_strb[4]) dmem[addr+4] <= dmem_req_wdata[39:32];
                    if (dmem_req_strb[5]) dmem[addr+5] <= dmem_req_wdata[47:40];
                    if (dmem_req_strb[6]) dmem[addr+6] <= dmem_req_wdata[55:48];
                    if (dmem_req_strb[7]) dmem[addr+7] <= dmem_req_wdata[63:56];
                end else begin
                    // Load - single cycle response
                    dmem_resp_rdata <= {dmem[addr+7], dmem[addr+6], dmem[addr+5], dmem[addr+4],
                                       dmem[addr+3], dmem[addr+2], dmem[addr+1], dmem[addr]};
                    dmem_resp_valid <= 1'b1;
                end
            end
        end
    end
    
    // =========================================================================
    // Test Control
    // =========================================================================
    integer cycle_count;
    logic [63:0] result_value;
    
    // Read expected result from plusarg
    longint expected_val;
    initial begin
        if ($value$plusargs("expect=%d", expected_val)) begin
            $display("Expected result: %0d (0x%h)", expected_val, expected_val);
        end else if ($value$plusargs("expect=%h", expected_val)) begin
            $display("Expected result: %0d (0x%h)", expected_val, expected_val);
        end else begin
            expected_val = EXPECTED_RESULT;
            $display("Expected result (default): %0d (0x%h)", expected_val, expected_val);
        end
    end
    
    initial begin
        $display("============================================");
        $display("Godson-2 OoO Core Testbench (HEX Loader)");
        $display("============================================");
        
        rst_n = 0;
        cycle_count = 0;
        test_passed = 0;
        
        // Release reset
        repeat(5) @(posedge clk);
        rst_n = 1;
        
        // Run until halt or max cycles
        while (cycle_count < MAX_CYCLES && !trace_halt) begin
            @(posedge clk);
            cycle_count++;
            
            // Debug: show first few cycles
            if (cycle_count <= 20) begin
                $display("Cycle %0d: PC=%h imem_req=%b dmem_req=%b halt=%b",
                    cycle_count, debug_pc, imem_req_valid, dmem_req_valid, trace_halt);
            end
            
            // Display commit trace
            for (int i = 0; i < COMMIT_W; i++) begin
                if (trace_valid[i]) begin
                    $display("Cycle %0d: Commit [%0d] PC=%h op=%h rd=%d wdata=%h",
                        cycle_count, i, trace_pc[i], trace_op[i], 
                        trace_ldest[i], trace_wdata[i]);
                end
            end
        end
        
        // Check result at address 0
        result_value = {dmem[7], dmem[6], dmem[5], dmem[4],
                       dmem[3], dmem[2], dmem[1], dmem[0]};
        
        $display("\n=== Test Complete ===");
        $display("Cycles: %0d", cycle_count);
        $display("Result at addr 0: %0d (0x%h)", result_value, result_value);
        $display("Expected: %0d (0x%h)", expected_val, expected_val);
        
        if (result_value == expected_val) begin
            $display("TEST PASSED!");
            test_passed = 1;
        end else begin
            $display("TEST FAILED!");
            test_passed = 0;
        end
        
        $finish;
    end
    
    // Timeout watchdog
    initial begin
        repeat(MAX_CYCLES + 100) @(posedge clk);
        $display("ERROR: Simulation timeout!");
        $finish;
    end
    
    // =========================================================================
    // Waveform Dump
    // =========================================================================
    initial begin
        $dumpfile("hex_tb.vcd");
        $dumpvars(0, hex_tb);
    end

endmodule
