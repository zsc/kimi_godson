/* verilator lint_off UNOPTFLAT */
// Address Generation Unit (AGU)
// Handles load/store address calculation and memory access
// 2-cycle latency: cycle 0=address calc, cycle 1=memory access

`include "godson2_defines.sv"

module agu (
    input  logic        clk,
    input  logic        rst_n,
    
    // Issue interface
    input  logic        issue_valid,
    input  uop_t        issue_uop,
    input  logic [XLEN-1:0] op1_data,  // Base address
    input  logic [XLEN-1:0] op2_data,  // Store data (for stores)
    output logic        issue_ready,
    
    // Memory interface
    output logic        dmem_req_valid,
    output logic        dmem_req_is_store,
    output logic [63:0] dmem_req_addr,
    output logic [XLEN-1:0] dmem_req_wdata,
    output logic [7:0]  dmem_req_strb,
    input  logic        dmem_resp_valid,
    input  logic [XLEN-1:0] dmem_resp_rdata,
    
    // Writeback output (full wb_bus)
    output wb_bus_t     wb_bus_out
);

    // =========================================================================
    // Pipeline Stage 0: Address Calculation
    // =========================================================================
    logic [63:0] calc_addr;
    logic [63:0] addr_s0;
    logic [XLEN-1:0] store_data_s0;
    logic is_store_s0;
    uop_t uop_s0;
    logic valid_s0;
    
    always_comb begin
        // Base + sign-extended offset
        calc_addr = op1_data + {{48{issue_uop.imm[15]}}, issue_uop.imm};
    end
    
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            valid_s0 <= 1'b0;
            addr_s0 <= '0;
        end else begin
            if (issue_valid) begin
                valid_s0 <= 1'b1;
                uop_s0 <= issue_uop;
                addr_s0 <= calc_addr;
                store_data_s0 <= op2_data;
                is_store_s0 <= issue_uop.is_store;
            end else begin
                valid_s0 <= 1'b0;
            end
        end
    end
    
    // =========================================================================
    // Memory Request (Stage 0 -> Stage 1)
    // =========================================================================
    assign dmem_req_valid = valid_s0;
    assign dmem_req_is_store = is_store_s0;
    assign dmem_req_addr = addr_s0;
    assign dmem_req_wdata = store_data_s0;
    
    // Byte strobe based on operation
    always_comb begin
        case (uop_s0.op)
            OP_SW:  dmem_req_strb = 8'b00001111;  // 4 bytes
            OP_SD:  dmem_req_strb = 8'b11111111;  // 8 bytes
            default: dmem_req_strb = 8'b11111111;
        endcase
    end
    
    // =========================================================================
    // Pipeline Stage 1: Memory Response / Writeback
    // =========================================================================
    logic [XLEN-1:0] load_result;
    logic mem_ex;
    
    // For stores, we don't need memory response, just mark as complete
    // For loads, we wait for dmem_resp_valid
    
    always_comb begin
        // Default result
        load_result = dmem_resp_rdata;
        
        // Sign extend for word loads
        if (uop_s0.op == OP_LW) begin
            load_result = {{32{dmem_resp_rdata[31]}}, dmem_resp_rdata[31:0]};
        end
        
        mem_ex = 1'b0;  // Could add address alignment checks here
    end
    
    // Output assignment
    assign issue_ready = 1'b1;  // Always ready
    
    // Writeback on cycle 2 (for loads) or cycle 1 (for stores, when addr calculated)
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            wb_bus_out <= '0;
        end else begin
            // Defaults
            wb_bus_out.valid <= 1'b0;
            wb_bus_out.is_branch <= 1'b0;
            wb_bus_out.taken <= 1'b0;
            wb_bus_out.target <= '0;
            wb_bus_out.next_valid <= 1'b0;
            wb_bus_out.next_pdest <= '0;
            wb_bus_out.ex <= 1'b0;
            wb_bus_out.excode <= EXC_NONE;

            // For loads: wait for memory response
            // For stores: complete immediately (but don't writeback data to PRF)
            if (valid_s0 && !is_store_s0 && dmem_resp_valid) begin
                wb_bus_out.valid <= 1'b1;
                wb_bus_out.roqid <= uop_s0.roqid;
                wb_bus_out.pdest <= uop_s0.pdest;
                wb_bus_out.value <= load_result;
                wb_bus_out.ex <= mem_ex;
                wb_bus_out.excode <= mem_ex ? EXC_ILLEGAL : EXC_NONE;
            end else if (valid_s0 && is_store_s0) begin
                // Stores complete but don't write to PRF (go to store buffer)
                // Still need to signal writeback to ROQ
                wb_bus_out.valid <= 1'b1;
                wb_bus_out.roqid <= uop_s0.roqid;
                wb_bus_out.pdest <= uop_s0.pdest;
                wb_bus_out.value <= addr_s0;  // Store the address for commit
            end
        end
    end

endmodule
