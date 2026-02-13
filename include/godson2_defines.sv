// Godson-2 Core Definitions
// Based on AGENTS.md specification

`ifndef GODSON2_DEFINES_SV
`define GODSON2_DEFINES_SV

// ============================================================================
// Global Parameters
// ============================================================================
parameter int XLEN        = 64;       // Data width
parameter int ILEN        = 32;       // Instruction width
parameter int FETCH_W     = 4;        // Max fetch/decode/rename/dispatch per cycle
parameter int COMMIT_W    = 4;        // Max commit per cycle

// ============================================================================
// Physical Register File Parameters
// ============================================================================
parameter int INT_PRF_SIZE = 128;     // Integer physical registers
parameter int FP_PRF_SIZE  = 128;     // FP physical registers
parameter int PREG_W       = 7;       // Physical register index width (log2(128))
parameter int LREG_W       = 5;       // Logical register index width (32 regs)

// ============================================================================
// Queue Sizes
// ============================================================================
parameter int ROQ_SIZE     = 64;      // Reorder queue size
parameter int ROQ_W        = 6;       // ROQ index width (log2(64))
parameter int BRQ_SIZE     = 16;      // Branch queue size
parameter int BRQ_W        = 4;       // Branch queue index width
parameter int IQ_INT_SIZE  = 32;      // Integer issue queue size
parameter int IQ_FP_SIZE   = 32;      // FP issue queue size
parameter int IQ_W         = 5;       // Issue queue index width

// ============================================================================
// Functional Unit Encoding (3-bit)
// ============================================================================
typedef enum logic [2:0] {
    FU_ALU1   = 3'b000,
    FU_ALU2   = 3'b001,
    FU_AGU    = 3'b010,
    FU_FPU1   = 3'b011,
    FU_FPU2   = 3'b100,
    FU_NONE   = 3'b111   // Empty IQ entry
} fu_t;

// Number of functional units
parameter int NUM_FU = 5;

// ============================================================================
// Map Table State
// ============================================================================
typedef enum logic [1:0] {
    MAP_EMPTY     = 2'b00,
    MAP_MAPPED    = 2'b01,
    MAP_WRITEBACK = 2'b10,
    MAP_COMMIT    = 2'b11
} map_state_t;

// ============================================================================
// ROQ State
// ============================================================================
typedef enum logic [1:0] {
    ROQ_EMPTY     = 2'b00,
    ROQ_MAPPED    = 2'b01,
    ROQ_BRWTBK    = 2'b10,   // Branch wait back (ready for brbus)
    ROQ_WRITEBACK = 2'b11
} roq_state_t;

// ============================================================================
// Internal Uop Structure
// ============================================================================
typedef struct packed {
    logic [63:0] pc;
    logic [7:0]  op;
    fu_t         fu;
    logic        is_branch;
    logic        is_load;
    logic        is_store;
    logic        is_fp;
    logic        writes_rd;
    
    // Logical registers
    logic [4:0]  ldest;
    logic [4:0]  lsrc1;
    logic [4:0]  lsrc2;
    
    // Immediate
    logic [15:0] imm;
    logic [4:0]  fmt;
    
    // Renamed registers
    logic [PREG_W-1:0] pdest;
    logic [PREG_W-1:0] psrc1;
    logic              prdy1;
    logic [PREG_W-1:0] psrc2;
    logic              prdy2;
    logic [PREG_W-1:0] pdest_old;  // Old physical dest for freeing
    
    // Queue indices
    logic [ROQ_W-1:0]  roqid;
    logic [BRQ_W-1:0]  brqid;
    
    // Special instruction barriers
    logic        issue_barrier_before;  // WAIT_ISSUE_OP
    logic        issue_barrier_after;   // STALL_ISSUE_OP
    logic        fetch_barrier;         // STALL_FETCH_OP
    
    // Branch prediction info
    logic        pred_taken;
    logic [63:0] pred_target;
} uop_t;

// ============================================================================
// Decode to Rename Interface
// ============================================================================
typedef struct packed {
    logic [63:0] pc;
    logic [7:0]  op;
    fu_t         fu;
    logic        is_branch;
    logic        is_load;
    logic        is_store;
    logic        is_fp;
    logic        writes_rd;
    logic [4:0]  ldest;
    logic [4:0]  lsrc1;
    logic [4:0]  lsrc2;
    logic [15:0] imm;
    logic [4:0]  fmt;
    logic        pred_taken;
    logic [63:0] pred_target;
    logic        issue_barrier_before;
    logic        issue_barrier_after;
    logic        fetch_barrier;
} decoded_inst_t;

// ============================================================================
// Writeback Bus
// ============================================================================
typedef struct packed {
    logic               valid;
    logic [ROQ_W-1:0]   roqid;
    logic [PREG_W-1:0]  pdest;
    logic [XLEN-1:0]    value;
    logic               is_branch;
    logic               taken;
    logic [63:0]        target;
    logic               ex;
    logic [5:0]         excode;
    // Next-cycle prediction (for forwarding)
    logic               next_valid;
    logic [PREG_W-1:0]  next_pdest;
} wb_bus_t;

// ============================================================================
// Commit Bus
// ============================================================================
typedef struct packed {
    logic               valid;
    logic [ROQ_W-1:0]   roqid;
    logic [7:0]         op;
    logic [PREG_W-1:0]  pdest;
    logic [XLEN-1:0]    wdata;
    logic               is_store;
    logic [63:0]        store_addr;
    logic [XLEN-1:0]    store_data;
    logic [7:0]         store_strb;
    logic               ex;
} commit_t;

// ============================================================================
// Branch Bus
// ============================================================================
typedef struct packed {
    logic               valid;
    logic [ROQ_W-1:0]   roqid;
    logic [BRQ_W-1:0]   brqid;
    logic               mispredict;
    logic               correct_taken;
    logic [63:0]        correct_target;
    logic [BRQ_SIZE-1:0] brmask;  // Mask for squashing
    logic [63:0]        redirect_pc;
} br_bus_t;

// ============================================================================
// Internal Operations (subset for testing)
// ============================================================================
typedef enum logic [7:0] {
    OP_NOP    = 8'h00,
    OP_ADD    = 8'h01,
    OP_SUB    = 8'h02,
    OP_AND    = 8'h03,
    OP_OR     = 8'h04,
    OP_XOR    = 8'h05,
    OP_SLT    = 8'h06,  // Set less than
    OP_ADDI   = 8'h11,
    OP_LW     = 8'h21,  // Load word
    OP_LD     = 8'h22,  // Load double
    OP_SW     = 8'h31,  // Store word
    OP_SD     = 8'h32,  // Store double
    OP_BEQ    = 8'h41,
    OP_BNE    = 8'h42,
    OP_JAL    = 8'h51,
    OP_JR     = 8'h52,
    OP_EBREAK = 8'h61,  // Environment break (halt)
    OP_HALT   = 8'hFE,
    OP_ILLEGAL = 8'hFF
} opcode_t;

// ============================================================================
// Exception Codes
// ============================================================================
typedef enum logic [5:0] {
    EXC_NONE    = 6'd0,
    EXC_ILLEGAL = 6'd1,
    EXC_SYSCALL = 6'd2,
    EXC_BREAK   = 6'd3
} excode_t;

`endif // GODSON2_DEFINES_SV
