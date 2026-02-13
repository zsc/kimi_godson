(* RV64I/M instruction encoding *)

open Int64

(* Opcodes *)
let opcode_load = 0x03L
let opcode_load_fp = 0x07L
let opcode_misc_mem = 0x0fL
let opcode_op_imm = 0x13L
let opcode_auipc = 0x17L
let opcode_op_imm_32 = 0x1bL
let opcode_store = 0x23L
let opcode_store_fp = 0x27L
let opcode_amo = 0x2fL
let opcode_op = 0x33L
let opcode_lui = 0x37L
let opcode_op_32 = 0x3bL
let opcode_madd = 0x43L
let opcode_msub = 0x47L
let opcode_nmsub = 0x4bL
let opcode_nmadd = 0x4fL
let opcode_op_fp = 0x53L
let opcode_branch = 0x63L
let opcode_jalr = 0x67L
let opcode_jal = 0x6fL
let opcode_system = 0x73L

(* Funct3 *)
let funct3_add = 0L
let funct3_sll = 1L
let funct3_slt = 2L
let funct3_sltu = 3L
let funct3_xor = 4L
let funct3_srl = 5L
let funct3_or = 6L
let funct3_and = 7L

let funct3_lb = 0L
let funct3_lh = 1L
let funct3_lw = 2L
let funct3_ld = 3L
let funct3_lbu = 4L
let funct3_lhu = 5L
let funct3_lwu = 6L

let funct3_sb = 0L
let funct3_sh = 1L
let funct3_sw = 2L
let funct3_sd = 3L

let funct3_beq = 0L
let funct3_bne = 1L
let funct3_blt = 4L
let funct3_bge = 5L
let funct3_bltu = 6L
let funct3_bgeu = 7L

(* Funct7 *)
let funct7_add = 0x00L
let funct7_sub = 0x20L
let funct7_sll = 0x00L
let funct7_slt = 0x00L
let funct7_sltu = 0x00L
let funct7_xor = 0x00L
let funct7_srl = 0x00L
let funct7_sra = 0x20L
let funct7_or = 0x00L
let funct7_and = 0x00L
let funct7_mul = 0x01L

(* Register numbers *)
let x0 = 0L   (* zero *)
let x1 = 1L   (* ra *)
let x2 = 2L   (* sp *)
let x3 = 3L   (* gp *)
let x4 = 4L   (* tp *)
let x5 = 5L   (* t0 *)
let x6 = 6L   (* t1 *)
let x7 = 7L   (* t2 *)
let x8 = 8L   (* s0/fp *)
let x9 = 9L   (* s1 *)
let x10 = 10L (* a0 *)
let x11 = 11L (* a1 *)
let x12 = 12L (* a2 *)
let x13 = 13L (* a3 *)
let x14 = 14L (* a4 *)
let x15 = 15L (* a5 *)
let x16 = 16L (* a6 *)
let x17 = 17L (* a7 *)

let bits n lo hi =
  let mask = shift_left 1L (hi - lo + 1) |> pred in
  logand (shift_right_logical n lo) mask

let make_rtype funct7 rs2 rs1 funct3 rd opcode =
  logor (shift_left funct7 25)
    (logor (shift_left rs2 20)
      (logor (shift_left rs1 15)
        (logor (shift_left funct3 12)
          (logor (shift_left rd 7) opcode))))

let make_itype imm rs1 funct3 rd opcode =
  logor (shift_left (bits imm 0 11) 20)
    (logor (shift_left rs1 15)
      (logor (shift_left funct3 12)
        (logor (shift_left rd 7) opcode)))

let make_stype imm rs2 rs1 funct3 opcode =
  let imm_lo = bits imm 0 4 in
  let imm_hi = bits imm 5 11 in
  logor (shift_left imm_hi 25)
    (logor (shift_left rs2 20)
      (logor (shift_left rs1 15)
        (logor (shift_left funct3 12)
          (logor (shift_left imm_lo 7) opcode))))

let make_btype imm rs2 rs1 funct3 opcode =
  let imm_12 = bits imm 12 12 in
  let imm_10_5 = bits imm 5 10 in
  let imm_4_1 = bits imm 1 4 in
  let imm_11 = bits imm 11 11 in
  let b0 = logor (shift_left imm_11 7) opcode in
  let b1 = logor (shift_left imm_4_1 8) b0 in
  let b2 = logor (shift_left funct3 12) b1 in
  let b3 = logor (shift_left rs1 15) b2 in
  let b4 = logor (shift_left rs2 20) b3 in
  let b5 = logor (shift_left imm_10_5 25) b4 in
  logor (shift_left imm_12 31) b5

let make_utype imm rd opcode =
  logor (shift_left (bits imm 12 31) 12)
    (logor (shift_left rd 7) opcode)

let make_jtype imm rd opcode =
  let imm_20 = bits imm 20 20 in
  let imm_10_1 = bits imm 1 10 in
  let imm_11 = bits imm 11 11 in
  let imm_19_12 = bits imm 12 19 in
  logor (shift_left imm_20 31)
    (logor (shift_left imm_10_1 21)
      (logor (shift_left imm_11 20)
        (logor (shift_left imm_19_12 12)
          (logor (shift_left rd 7) opcode))))

(* Integer register-register instructions *)
let add rd rs1 rs2 = make_rtype funct7_add rs2 rs1 funct3_add rd opcode_op
let sub rd rs1 rs2 = make_rtype funct7_sub rs2 rs1 funct3_add rd opcode_op
let mul rd rs1 rs2 = make_rtype funct7_mul rs2 rs1 funct3_add rd opcode_op
let and_ rd rs1 rs2 = make_rtype funct7_and rs2 rs1 funct3_and rd opcode_op
let or_ rd rs1 rs2 = make_rtype funct7_or rs2 rs1 funct3_or rd opcode_op
let xor rd rs1 rs2 = make_rtype funct7_xor rs2 rs1 funct3_xor rd opcode_op
let sll rd rs1 rs2 = make_rtype funct7_sll rs2 rs1 funct3_sll rd opcode_op
let srl rd rs1 rs2 = make_rtype funct7_srl rs2 rs1 funct3_srl rd opcode_op
let sra rd rs1 rs2 = make_rtype funct7_sra rs2 rs1 funct3_srl rd opcode_op
let slt rd rs1 rs2 = make_rtype funct7_slt rs2 rs1 funct3_slt rd opcode_op
let sltu rd rs1 rs2 = make_rtype funct7_sltu rs2 rs1 funct3_sltu rd opcode_op

(* Integer register-immediate instructions *)
let addi rd rs1 imm = make_itype imm rs1 funct3_add rd opcode_op_imm
let andi rd rs1 imm = make_itype imm rs1 funct3_and rd opcode_op_imm
let ori rd rs1 imm = make_itype imm rs1 funct3_or rd opcode_op_imm
let xori rd rs1 imm = make_itype imm rs1 funct3_xor rd opcode_op_imm
let _ = xori  (* suppress unused warning *)
let slli rd rs1 shamt = make_itype shamt rs1 funct3_sll rd opcode_op_imm
let srli rd rs1 shamt = make_itype shamt rs1 funct3_srl rd opcode_op_imm
let srai rd rs1 shamt = make_itype (logor 0x400L shamt) rs1 funct3_srl rd opcode_op_imm
let slti rd rs1 imm = make_itype imm rs1 funct3_slt rd opcode_op_imm
let sltiu rd rs1 imm = make_itype imm rs1 funct3_sltu rd opcode_op_imm
let xori rd rs1 imm = make_itype imm rs1 funct3_xor rd opcode_op_imm

(* Load instructions *)
let lb rd rs1 imm = make_itype imm rs1 funct3_lb rd opcode_load
let lh rd rs1 imm = make_itype imm rs1 funct3_lh rd opcode_load
let lw rd rs1 imm = make_itype imm rs1 funct3_lw rd opcode_load
let ld rd rs1 imm = make_itype imm rs1 funct3_ld rd opcode_load
let lbu rd rs1 imm = make_itype imm rs1 funct3_lbu rd opcode_load
let lhu rd rs1 imm = make_itype imm rs1 funct3_lhu rd opcode_load
let lwu rd rs1 imm = make_itype imm rs1 funct3_lwu rd opcode_load

(* Store instructions *)
let sb rs2 rs1 imm = make_stype imm rs2 rs1 funct3_sb opcode_store
let sh rs2 rs1 imm = make_stype imm rs2 rs1 funct3_sh opcode_store
let sw rs2 rs1 imm = make_stype imm rs2 rs1 funct3_sw opcode_store
let sd rs2 rs1 imm = make_stype imm rs2 rs1 funct3_sd opcode_store

(* Branch instructions *)
let beq rs1 rs2 imm = make_btype imm rs2 rs1 funct3_beq opcode_branch
let bne rs1 rs2 imm = make_btype imm rs2 rs1 funct3_bne opcode_branch
let blt rs1 rs2 imm = make_btype imm rs2 rs1 funct3_blt opcode_branch
let bge rs1 rs2 imm = make_btype imm rs2 rs1 funct3_bge opcode_branch
let bltu rs1 rs2 imm = make_btype imm rs2 rs1 funct3_bltu opcode_branch
let bgeu rs1 rs2 imm = make_btype imm rs2 rs1 funct3_bgeu opcode_branch

(* Jump instructions *)
let jal rd imm = make_jtype imm rd opcode_jal
let jalr rd rs1 imm = make_itype imm rs1 0L rd opcode_jalr

(* Upper immediate instructions *)
let lui rd imm = make_utype imm rd opcode_lui
let auipc rd imm = make_utype imm rd opcode_auipc

(* System instructions *)
let ecall = 0x00000073L
let ebreak = 0x00100073L

(* Encoding helper *)
let to_hex w =
  Printf.sprintf "%08Lx" w
