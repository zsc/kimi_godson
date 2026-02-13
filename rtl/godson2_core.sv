/* verilator lint_off UNOPTFLAT */
// Godson-2 Out-of-Order Processor Core
// 4-wide fetch/rename/dispatch, grouped reservation stations, in-order commit

`include "godson2_defines.sv"

module godson2_core (
    input  logic        clk,
    input  logic        rst_n,
    
    // Instruction Memory Interface
    output logic        imem_req_valid,
    output logic [63:0] imem_req_addr,
    input  logic        imem_resp_valid,
    input  logic [127:0] imem_resp_data,
    
    // Data Memory Interface
    output logic        dmem_req_valid,
    output logic        dmem_req_is_store,
    output logic [63:0] dmem_req_addr,
    output logic [63:0] dmem_req_wdata,
    output logic [7:0]  dmem_req_strb,
    input  logic        dmem_resp_valid,
    input  logic [63:0] dmem_resp_rdata,
    
    // Commit Trace (for verification)
    output logic [COMMIT_W-1:0] trace_valid,
    output logic [63:0]         trace_pc [COMMIT_W],
    output logic [7:0]          trace_op [COMMIT_W],
    output logic [4:0]          trace_ldest [COMMIT_W],
    output logic [PREG_W-1:0]   trace_pdest [COMMIT_W],
    output logic [XLEN-1:0]     trace_wdata [COMMIT_W],
    output logic                trace_halt,
    
    // Debug
    output logic [63:0]         debug_pc,
    output logic [ROQ_W:0]      debug_roq_count
);

    // =========================================================================
    // Internal Signals
    // =========================================================================
    
    // Fetch -> Decode
    decoded_inst_t decoded0, decoded1, decoded2, decoded3;
    logic          decoded_valid0, decoded_valid1, decoded_valid2, decoded_valid3;
    decoded_inst_t decoded [FETCH_W];
    logic          decoded_valid [FETCH_W];
    logic [63:0]   fetch_pc;
    
    // Rename <-> Map Table
    logic [LREG_W-1:0] rename_lsrc1 [FETCH_W];
    logic [LREG_W-1:0] rename_lsrc2 [FETCH_W];
    logic [LREG_W-1:0] rename_ldest [FETCH_W];
    logic              rename_writes_rd [FETCH_W];
    logic [BRQ_W-1:0]  rename_brqid [FETCH_W];
    logic [PREG_W-1:0] rename_psrc1 [FETCH_W];
    logic [PREG_W-1:0] rename_psrc2 [FETCH_W];
    logic              rename_prdy1 [FETCH_W];
    logic              rename_prdy2 [FETCH_W];
    logic [PREG_W-1:0] rename_pdest [FETCH_W];
    logic [PREG_W-1:0] rename_pdest_old [FETCH_W];
    logic              rename_ready;
    
    // Dispatch signals
    uop_t              dispatch_uop [FETCH_W];
    logic              dispatch_valid [FETCH_W];
    logic [ROQ_W-1:0]  dispatch_roqid [FETCH_W];
    logic              dispatch_roq_ready;
    logic              dispatch_fire;
    
    // Issue Queue signals
    logic              iq_int_dispatch_ready;
    logic              iq_fp_dispatch_ready;
    
    // Issue signals (from IQ to FUs)
    logic              issue_valid [NUM_FU];
    uop_t              issue_uop [NUM_FU];
    logic              issue_ack [NUM_FU];
    
    // Regfile read
    logic [XLEN-1:0]   reg_rdata1, reg_rdata2, reg_rdata3, reg_rdata4;
    logic [XLEN-1:0]   op1_data, op2_data;
    
    // Writeback buses
    wb_bus_t           wb_bus [NUM_FU];

    // Derived writeback selection (avoid struct field selects in instance ports)
    logic              map_wb_valid;
    logic [PREG_W-1:0] map_wb_pdest;
    logic              roq_wb_valid;
    logic [ROQ_W-1:0]  roq_wb_roqid;
    logic              roq_wb_is_branch;
    logic              roq_wb_ex;
    logic [5:0]        roq_wb_excode;
    logic [XLEN-1:0]   roq_wb_value;
    
    // Commit
    commit_t           commit [COMMIT_W];
    logic              commit_ex;
    logic [5:0]        commit_excode;
    logic [63:0]       commit_ex_pc;
    
    // Branch/Flush
    /* verilator lint_off BLKANDNBLK */
    br_bus_t           br_bus;
    /* verilator lint_on BLKANDNBLK */
    logic              flush_valid;
    logic [BRQ_SIZE-1:0] flush_brmask;
    logic [BRQ_W-1:0]  flush_brqid_bound;
    logic [63:0]       redirect_pc;
    logic              redirect_valid;
    
    // BRQ current brqid
    logic [BRQ_W-1:0]  current_brqid;

    // BRQ allocation (one branch per cycle)
    logic              br_alloc_valid;
    logic [63:0]       br_alloc_pc;
    logic [63:0]       br_alloc_target;
    logic              br_alloc_pred_taken;

    // PRF derived signals (avoid struct field selects in instance ports)
    logic [PREG_W-1:0] prf_raddr1, prf_raddr2, prf_raddr3, prf_raddr4;
    logic              prf_bypass_valid [NUM_FU];
    logic [PREG_W-1:0] prf_bypass_pdest [NUM_FU];
    logic [XLEN-1:0]   prf_bypass_value [NUM_FU];
    logic              prf_wen1, prf_wen2, prf_wen3, prf_wen4, prf_wen5;
    logic [PREG_W-1:0] prf_waddr1, prf_waddr2, prf_waddr3, prf_waddr4, prf_waddr5;
    logic [XLEN-1:0]   prf_wdata1, prf_wdata2, prf_wdata3, prf_wdata4, prf_wdata5;
    
    // Exception
    logic              exception_valid;
    
    // Map table commit signals
    logic              mt_commit_valid [COMMIT_W];
    logic [PREG_W-1:0] mt_commit_pdest [COMMIT_W];
    logic [PREG_W-1:0] mt_commit_pdest_old [COMMIT_W];
    
    // =========================================================================
    // Fetch/Decode Stage
    // =========================================================================
    fetch_decode u_fetch_decode (
        .clk(clk),
        .rst_n(rst_n),
        .stall(1'b0),
        .flush(flush_valid),
        .redirect_pc(redirect_pc),
        .redirect_valid(redirect_valid),
        .imem_req_valid(imem_req_valid),
        .imem_req_addr(imem_req_addr),
        .imem_resp_valid(imem_resp_valid),
        .imem_resp_data(imem_resp_data),
        .decoded0(decoded0),
        .decoded1(decoded1),
        .decoded2(decoded2),
        .decoded3(decoded3),
        .decoded_valid0(decoded_valid0),
        .decoded_valid1(decoded_valid1),
        .decoded_valid2(decoded_valid2),
        .decoded_valid3(decoded_valid3),
        .rename_ready(dispatch_fire),
        .fetch_pc(fetch_pc)
    );
    
    // Pack decoded signals for internal use
    assign decoded[0] = decoded0;
    assign decoded[1] = decoded1;
    assign decoded[2] = decoded2;
    assign decoded[3] = decoded3;
    assign decoded_valid[0] = decoded_valid0;
    assign decoded_valid[1] = decoded_valid1;
    assign decoded_valid[2] = decoded_valid2;
    assign decoded_valid[3] = decoded_valid3;
    
    assign debug_pc = fetch_pc;
    
    // =========================================================================
    // Rename Stage
    // =========================================================================
    
    // Prepare rename inputs from decoded instructions
    always_comb begin
        for (int i = 0; i < FETCH_W; i++) begin
            rename_lsrc1[i] = decoded[i].lsrc1;
            rename_lsrc2[i] = decoded[i].lsrc2;
            rename_ldest[i] = decoded[i].ldest;
            rename_writes_rd[i] = decoded[i].writes_rd;
            rename_brqid[i] = decoded[i].is_branch ? current_brqid : current_brqid;
        end
    end
    
    // Build uops for dispatch
    always_comb begin
        for (int i = 0; i < FETCH_W; i++) begin
            dispatch_uop[i].pc = decoded[i].pc;
            dispatch_uop[i].op = decoded[i].op;
            dispatch_uop[i].fu = decoded[i].fu;
            dispatch_uop[i].is_branch = decoded[i].is_branch;
            dispatch_uop[i].is_load = decoded[i].is_load;
            dispatch_uop[i].is_store = decoded[i].is_store;
            dispatch_uop[i].is_fp = decoded[i].is_fp;
            dispatch_uop[i].writes_rd = decoded[i].writes_rd;
            dispatch_uop[i].ldest = decoded[i].ldest;
            dispatch_uop[i].lsrc1 = decoded[i].lsrc1;
            dispatch_uop[i].lsrc2 = decoded[i].lsrc2;
            dispatch_uop[i].imm = decoded[i].imm;
            dispatch_uop[i].fmt = decoded[i].fmt;
            dispatch_uop[i].psrc1 = rename_psrc1[i];
            dispatch_uop[i].psrc2 = rename_psrc2[i];
            dispatch_uop[i].prdy1 = rename_prdy1[i];
            dispatch_uop[i].prdy2 = rename_prdy2[i];
            dispatch_uop[i].pdest = rename_pdest[i];
            dispatch_uop[i].pdest_old = rename_pdest_old[i];
            dispatch_uop[i].roqid = dispatch_roqid[i];
            dispatch_uop[i].brqid = current_brqid;
            dispatch_uop[i].issue_barrier_before = decoded[i].issue_barrier_before;
            dispatch_uop[i].issue_barrier_after = decoded[i].issue_barrier_after;
            dispatch_uop[i].fetch_barrier = decoded[i].fetch_barrier;
            dispatch_uop[i].pred_taken = decoded[i].pred_taken;
            dispatch_uop[i].pred_target = decoded[i].pred_target;
            
            dispatch_valid[i] = decoded_valid[i] && rename_ready;
        end
    end

    // =========================================================================
    // Derived / Helper Signals (Icarus workaround: avoid struct field selects in
    // module instance port expressions)
    // =========================================================================
    always_comb begin
        // Default: no selected writeback
        map_wb_valid = 1'b0;
        map_wb_pdest = '0;
        roq_wb_valid = 1'b0;
        roq_wb_roqid = '0;
        roq_wb_is_branch = 1'b0;
        roq_wb_ex = 1'b0;
        roq_wb_excode = EXC_NONE;
        roq_wb_value = '0;

        // Priority select: ALU1 > ALU2 > AGU
        if (wb_bus[0].valid) begin
            map_wb_valid = 1'b1;
            map_wb_pdest = wb_bus[0].pdest;
            roq_wb_valid = 1'b1;
            roq_wb_roqid = wb_bus[0].roqid;
            roq_wb_is_branch = wb_bus[0].is_branch;
            roq_wb_ex = wb_bus[0].ex;
            roq_wb_excode = wb_bus[0].excode;
            roq_wb_value = wb_bus[0].value;
        end else if (wb_bus[1].valid) begin
            map_wb_valid = 1'b1;
            map_wb_pdest = wb_bus[1].pdest;
            roq_wb_valid = 1'b1;
            roq_wb_roqid = wb_bus[1].roqid;
            roq_wb_is_branch = wb_bus[1].is_branch;
            roq_wb_ex = wb_bus[1].ex;
            roq_wb_excode = wb_bus[1].excode;
            roq_wb_value = wb_bus[1].value;
        end else if (wb_bus[2].valid) begin
            map_wb_valid = 1'b1;
            map_wb_pdest = wb_bus[2].pdest;
            roq_wb_valid = 1'b1;
            roq_wb_roqid = wb_bus[2].roqid;
            roq_wb_is_branch = wb_bus[2].is_branch;
            roq_wb_ex = wb_bus[2].ex;
            roq_wb_excode = wb_bus[2].excode;
            roq_wb_value = wb_bus[2].value;
        end
    end

    always_comb begin
        br_alloc_valid = 1'b0;
        br_alloc_pc = '0;
        br_alloc_target = '0;
        br_alloc_pred_taken = 1'b0;

        if (decoded_valid[0] && decoded[0].is_branch) begin
            br_alloc_valid = 1'b1;
            br_alloc_pc = decoded[0].pc;
            br_alloc_target = decoded[0].pred_target;
            br_alloc_pred_taken = decoded[0].pred_taken;
        end else if (decoded_valid[1] && decoded[1].is_branch) begin
            br_alloc_valid = 1'b1;
            br_alloc_pc = decoded[1].pc;
            br_alloc_target = decoded[1].pred_target;
            br_alloc_pred_taken = decoded[1].pred_taken;
        end else if (decoded_valid[2] && decoded[2].is_branch) begin
            br_alloc_valid = 1'b1;
            br_alloc_pc = decoded[2].pc;
            br_alloc_target = decoded[2].pred_target;
            br_alloc_pred_taken = decoded[2].pred_taken;
        end else if (decoded_valid[3] && decoded[3].is_branch) begin
            br_alloc_valid = 1'b1;
            br_alloc_pc = decoded[3].pc;
            br_alloc_target = decoded[3].pred_target;
            br_alloc_pred_taken = decoded[3].pred_taken;
        end

        // Only allocate BRQ when this dispatch group is accepted
        if (!dispatch_fire) begin
            br_alloc_valid = 1'b0;
        end
    end

    always_comb begin
        dispatch_fire = rename_ready && dispatch_roq_ready && iq_int_dispatch_ready;
    end

    always_comb begin
        // FPU stubs (no implementation)
        wb_bus[3] = '0;
        wb_bus[4] = '0;
        issue_ack[3] = 1'b0;
        issue_ack[4] = 1'b0;

        prf_raddr1 = issue_uop[0].psrc1;
        prf_raddr2 = issue_uop[0].psrc2;
        prf_raddr3 = issue_uop[1].psrc1;
        prf_raddr4 = issue_uop[1].psrc2;

        for (int f = 0; f < NUM_FU; f++) begin
            prf_bypass_valid[f] = wb_bus[f].valid;
            prf_bypass_pdest[f] = wb_bus[f].pdest;
            prf_bypass_value[f] = wb_bus[f].value;
        end

        prf_wen1 = wb_bus[0].valid;
        prf_wen2 = wb_bus[1].valid;
        prf_wen3 = wb_bus[2].valid;
        prf_wen4 = wb_bus[3].valid;
        prf_wen5 = wb_bus[4].valid;

        prf_waddr1 = wb_bus[0].pdest;
        prf_waddr2 = wb_bus[1].pdest;
        prf_waddr3 = wb_bus[2].pdest;
        prf_waddr4 = wb_bus[3].pdest;
        prf_waddr5 = wb_bus[4].pdest;

        prf_wdata1 = wb_bus[0].value;
        prf_wdata2 = wb_bus[1].value;
        prf_wdata3 = wb_bus[2].value;
        prf_wdata4 = wb_bus[3].value;
        prf_wdata5 = wb_bus[4].value;

        // Flush/redirect
        flush_valid = (br_bus.valid && br_bus.mispredict) || exception_valid;
        redirect_valid = flush_valid;
        redirect_pc = exception_valid ? commit_ex_pc : br_bus.redirect_pc;

        // Trace outputs
        for (int i = 0; i < COMMIT_W; i++) begin
            trace_valid[i] = commit[i].valid;
        end
        trace_halt = commit[0].valid && ((commit[0].op == OP_HALT) || (commit[0].op == OP_EBREAK));
    end
    
    // =========================================================================
    // CAM Map Table
    // =========================================================================
    cam_map_table u_map_table (
        .clk(clk),
        .rst_n(rst_n),
        .rename_valid(decoded_valid),
        .rename_lsrc1(rename_lsrc1),
        .rename_lsrc2(rename_lsrc2),
        .rename_ldest(rename_ldest),
        .rename_writes_rd(rename_writes_rd),
        .rename_brqid(rename_brqid),
        .rename_psrc1(rename_psrc1),
        .rename_psrc2(rename_psrc2),
        .rename_prdy1(rename_prdy1),
        .rename_prdy2(rename_prdy2),
        .rename_pdest(rename_pdest),
        .rename_pdest_old(rename_pdest_old),
        .rename_ready(rename_ready),
        .rename_fire(dispatch_fire),
        .wb_valid(map_wb_valid),
        .wb_pdest(map_wb_pdest),
        .commit_valid(mt_commit_valid),
        .commit_pdest(mt_commit_pdest),
        .commit_pdest_old(mt_commit_pdest_old),
        .flush_valid(flush_valid),
        .flush_brmask(flush_brmask),
        .flush_brqid_bound(flush_brqid_bound),
        .flush_done(),
        .free_list_cnt()
    );
    
    // =========================================================================
    // ROQ
    // =========================================================================
    roq u_roq (
        .clk(clk),
        .rst_n(rst_n),
        .dispatch_valid(dispatch_valid),
        .dispatch_uop(dispatch_uop),
        .dispatch_roqid(dispatch_roqid),
        .dispatch_ready(dispatch_roq_ready),
        .dispatch_fire(dispatch_fire),
        .wb_valid(roq_wb_valid),
        .wb_roqid(roq_wb_roqid),
        .wb_is_branch(roq_wb_is_branch),
        .wb_ex(roq_wb_ex),
        .wb_excode(roq_wb_excode),
        .wb_value(roq_wb_value),
        .brbus_valid(br_bus.valid),
        .brbus_roqid(br_bus.roqid),
        .brbus_brqid(br_bus.brqid),
        .commit(commit),
        .commit_ex(commit_ex),
        .commit_excode(commit_excode),
        .commit_ex_pc(commit_ex_pc),
        .exception_valid(exception_valid),
        .exception_pc(),
        .flush_valid(flush_valid),
        .flush_brmask(flush_brmask),
        .flush_brqid_bound(flush_brqid_bound),
        .roq_head(),
        .roq_tail(),
        .roq_count(debug_roq_count)
    );
    
    // =========================================================================
    // BRQ
    // =========================================================================
    brq u_brq (
        .clk(clk),
        .rst_n(rst_n),
        .br_alloc_valid(br_alloc_valid),
        .br_alloc_pc(br_alloc_pc),
        .br_alloc_target(br_alloc_target),
        .br_alloc_pred_taken(br_alloc_pred_taken),
        .br_alloc_roqid(dispatch_roqid[0]),
        .br_alloc_brqid(),
        .br_alloc_ready(),
        .current_brqid(current_brqid),
        .br_resolve_valid(br_bus.valid && br_bus.mispredict),
        .br_resolve_brqid(br_bus.brqid),
        .br_resolve_mispredict(br_bus.mispredict),
        .br_resolve_actual_taken(br_bus.correct_taken),
        .br_resolve_actual_target(br_bus.correct_target),
        .br_bus(br_bus),
        .flush_valid(flush_valid),
        .flush_brmask(flush_brmask),
        .flush_brqid_bound(flush_brqid_bound)
    );
    
    // =========================================================================
    // Integer Issue Queue
    // =========================================================================
    issue_queue #(.IQ_SIZE(IQ_INT_SIZE), .IQ_TYPE(0)) u_iq_int (
        .clk(clk),
        .rst_n(rst_n),
        .dispatch_valid(dispatch_valid),
        .dispatch_uop(dispatch_uop),
        .dispatch_ready(iq_int_dispatch_ready),
        .dispatch_fire(dispatch_fire),
        .issue_valid(issue_valid),
        .issue_uop(issue_uop),
        .issue_ack(issue_ack),
        .wb_bus(wb_bus),
        .barrier_before_active(1'b0),
        .barrier_roqid_limit('0),
        .flush_valid(flush_valid),
        .flush_brmask(flush_brmask),
        .flush_brqid_bound(flush_brqid_bound)
    );
    
    // =========================================================================
    // Physical Register File
    // =========================================================================
    physical_regfile u_prf (
        .clk(clk),
        .rst_n(rst_n),
        .raddr1(prf_raddr1),
        .raddr2(prf_raddr2),
        .raddr3(prf_raddr3),
        .raddr4(prf_raddr4),
        .rdata1(reg_rdata1),
        .rdata2(reg_rdata2),
        .rdata3(reg_rdata3),
        .rdata4(reg_rdata4),
        .bypass_valid(prf_bypass_valid),
        .bypass_pdest(prf_bypass_pdest),
        .bypass_value(prf_bypass_value),
        .wen1(prf_wen1),
        .wen2(prf_wen2),
        .wen3(prf_wen3),
        .wen4(prf_wen4),
        .wen5(prf_wen5),
        .waddr1(prf_waddr1),
        .waddr2(prf_waddr2),
        .waddr3(prf_waddr3),
        .waddr4(prf_waddr4),
        .waddr5(prf_waddr5),
        .wdata1(prf_wdata1),
        .wdata2(prf_wdata2),
        .wdata3(prf_wdata3),
        .wdata4(prf_wdata4),
        .wdata5(prf_wdata5)
    );
    
    // =========================================================================
    // ALU1
    // =========================================================================
    alu u_alu1 (
        .clk(clk),
        .rst_n(rst_n),
        .issue_valid(issue_valid[0]),
        .issue_uop(issue_uop[0]),
        .op1_data(reg_rdata1),
        .op2_data(reg_rdata2),
        .issue_ready(issue_ack[0]),
        .wb_bus_out(wb_bus[0])
    );
    
    // =========================================================================
    // ALU2
    // =========================================================================
    alu u_alu2 (
        .clk(clk),
        .rst_n(rst_n),
        .issue_valid(issue_valid[1]),
        .issue_uop(issue_uop[1]),
        .op1_data(reg_rdata3),
        .op2_data(reg_rdata4),
        .issue_ready(issue_ack[1]),
        .wb_bus_out(wb_bus[1])
    );
    
    // =========================================================================
    // AGU
    // =========================================================================
    agu u_agu (
        .clk(clk),
        .rst_n(rst_n),
        .issue_valid(issue_valid[2]),
        .issue_uop(issue_uop[2]),
        .op1_data(reg_rdata1),
        .op2_data(reg_rdata2),
        .issue_ready(issue_ack[2]),
        .dmem_req_valid(dmem_req_valid),
        .dmem_req_is_store(dmem_req_is_store),
        .dmem_req_addr(dmem_req_addr),
        .dmem_req_wdata(dmem_req_wdata),
        .dmem_req_strb(dmem_req_strb),
        .dmem_resp_valid(dmem_resp_valid),
        .dmem_resp_rdata(dmem_resp_rdata),
        .wb_bus_out(wb_bus[2])
    );
    
    // =========================================================================
    // Commit to Map Table
    // =========================================================================
    always_comb begin
        for (int i = 0; i < COMMIT_W; i++) begin
            mt_commit_valid[i] = commit[i].valid;
            mt_commit_pdest[i] = commit[i].pdest;
            mt_commit_pdest_old[i] = commit[i].pdest;  // Should come from ROQ entry
        end
    end
    
    // =========================================================================
    // Trace Output
    // =========================================================================
    always_comb begin
        for (int i = 0; i < COMMIT_W; i++) begin
            trace_pc[i] = '0;  // Would need to store PC in commit
            trace_op[i] = commit[i].op;
            trace_ldest[i] = '0;  // Would need to store logical dest
            trace_pdest[i] = commit[i].pdest;
            trace_wdata[i] = commit[i].wdata;
        end
    end
    
    // Halt detection

	endmodule
