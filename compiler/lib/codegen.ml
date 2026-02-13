(* Code generation: AST -> RV64 assembly (with labels) *)

open Ast
open Encode_rv64

exception CodeGenError of string

type asm_inst =
  | ALabel of string
  | AComment of string
  | AInst of int64
  | ALi of int * int64  (* rd, imm - load immediate *)
  | AAddi of int * int * int64  (* rd, rs1, imm *)
  | AAdd of int * int * int    (* rd, rs1, rs2 *)
  | ASub of int * int * int
  | AMul of int * int * int
  | AAnd of int * int * int
  | AOr of int * int * int
  | AXor of int * int * int
  | ASll of int * int * int
  | ASrl of int * int * int
  | ASra of int * int * int
  | ASlli of int * int * int
  | ASrli of int * int * int
  | ASrai of int * int * int
  | ALd of int * int * int64   (* rd, rs1, offset *)
  | ASd of int * int * int64   (* rs2, rs1, offset *)
  | ABeq of int * int * string
  | ABne of int * int * string
  | ABlt of int * int * string
  | ABge of int * int * string
  | ASlt of int * int * int    (* rd, rs1, rs2 *)
  | AXori of int * int * int64 (* rd, rs1, imm *)
  | AJal of int * string       (* rd, label *)
  | AJalr of int * int * int64 (* rd, rs1, offset *)
  | AEbreak

let string_of_asm = function
  | ALabel s -> s ^ ":"
  | AComment s -> "# " ^ s
  | AInst w -> Encode_rv64.to_hex w
  | ALi (rd, imm) -> Printf.sprintf "li x%d, %Ld" rd imm
  | AAddi (rd, rs1, imm) -> Printf.sprintf "addi x%d, x%d, %Ld" rd rs1 imm
  | AAdd (rd, rs1, rs2) -> Printf.sprintf "add x%d, x%d, x%d" rd rs1 rs2
  | ASub (rd, rs1, rs2) -> Printf.sprintf "sub x%d, x%d, x%d" rd rs1 rs2
  | AMul (rd, rs1, rs2) -> Printf.sprintf "mul x%d, x%d, x%d" rd rs1 rs2
  | AAnd (rd, rs1, rs2) -> Printf.sprintf "and x%d, x%d, x%d" rd rs1 rs2
  | AOr (rd, rs1, rs2) -> Printf.sprintf "or x%d, x%d, x%d" rd rs1 rs2
  | AXor (rd, rs1, rs2) -> Printf.sprintf "xor x%d, x%d, x%d" rd rs1 rs2
  | ASll (rd, rs1, rs2) -> Printf.sprintf "sll x%d, x%d, x%d" rd rs1 rs2
  | ASrl (rd, rs1, rs2) -> Printf.sprintf "srl x%d, x%d, x%d" rd rs1 rs2
  | ASra (rd, rs1, rs2) -> Printf.sprintf "sra x%d, x%d, x%d" rd rs1 rs2
  | ASlli (rd, rs1, sh) -> Printf.sprintf "slli x%d, x%d, %d" rd rs1 sh
  | ASrli (rd, rs1, sh) -> Printf.sprintf "srli x%d, x%d, %d" rd rs1 sh
  | ASrai (rd, rs1, sh) -> Printf.sprintf "srai x%d, x%d, %d" rd rs1 sh
  | ALd (rd, rs1, off) -> Printf.sprintf "ld x%d, %Ld(x%d)" rd off rs1
  | ASd (rs2, rs1, off) -> Printf.sprintf "sd x%d, %Ld(x%d)" rs2 off rs1
  | ABeq (rs1, rs2, lab) -> Printf.sprintf "beq x%d, x%d, %s" rs1 rs2 lab
  | ABne (rs1, rs2, lab) -> Printf.sprintf "bne x%d, x%d, %s" rs1 rs2 lab
  | ABlt (rs1, rs2, lab) -> Printf.sprintf "blt x%d, x%d, %s" rs1 rs2 lab
  | ABge (rs1, rs2, lab) -> Printf.sprintf "bge x%d, x%d, %s" rs1 rs2 lab
  | ASlt (rd, rs1, rs2) -> Printf.sprintf "slt x%d, x%d, x%d" rd rs1 rs2
  | AXori (rd, rs1, imm) -> Printf.sprintf "xori x%d, x%d, %Ld" rd rs1 imm
  | AJal (rd, lab) -> Printf.sprintf "jal x%d, %s" rd lab
  | AJalr (rd, rs1, off) -> Printf.sprintf "jalr x%d, %Ld(x%d)" rd off rs1
  | AEbreak -> "ebreak"

type codegen_ctx = {
  mutable label_counter: int;
  var_offset: (string, int) Hashtbl.t;
  mutable code: asm_inst list;
  stack_size: int;
  mutable current_sp_offset: int;  (* for tracking sp relative addresses *)
}

let create_ctx stack_size = {
  label_counter = 0;
  var_offset = Hashtbl.create 16;
  code = [];
  stack_size;
  current_sp_offset = 0;
}

let emit ctx inst = ctx.code <- inst :: ctx.code

let new_label ctx prefix =
  let n = ctx.label_counter in
  ctx.label_counter <- n + 1;
  Printf.sprintf "%s_%d" prefix n

(* Temporary registers for expression evaluation *)
let t0 = 5
let t1 = 6
let t2 = 7
let a0 = 10
let sp = 2
let zero = 0

let rec gen_expr ctx dst = function
  | EInt i ->
      if i >= -2048L && i <= 2047L then
        emit ctx (AAddi (dst, zero, i))
      else if i >= 0L && i <= 0x7ffffffL then
        emit ctx (ALi (dst, i))
      else
        let hi = Int64.shift_right_logical i 12 in
        let lo = Int64.logand i 0xfffL in
        let lo = if lo >= 0x800L then Int64.sub lo 0x1000L else lo in
        emit ctx (ALi (dst, Int64.shift_left hi 12));
        emit ctx (AAddi (dst, dst, lo))
  | EVar name ->
      let offset = Hashtbl.find ctx.var_offset name in
      emit ctx (ALd (dst, sp, Int64.of_int offset))
  | EBin (op, e1, e2) ->
      gen_expr ctx t0 e1;
      gen_expr ctx t1 e2;
      (match op with
       | Add -> emit ctx (AAdd (dst, t0, t1))
       | Sub -> emit ctx (ASub (dst, t0, t1))
       | Mul -> emit ctx (AMul (dst, t0, t1))
       | And -> emit ctx (AAnd (dst, t0, t1))
       | Or -> emit ctx (AOr (dst, t0, t1))
       | Xor -> emit ctx (AXor (dst, t0, t1))
       | Shl -> emit ctx (ASll (dst, t0, t1))
       | Shr -> emit ctx (ASrl (dst, t0, t1))
       | Sar -> emit ctx (ASra (dst, t0, t1))
       | Eq -> 
           emit ctx (AXor (dst, t0, t1));
           let l1 = new_label ctx "eq" in
           let l2 = new_label ctx "eq" in
           emit ctx (ABeq (dst, zero, l1));
           emit ctx (AAddi (dst, zero, 0L));
           emit ctx (AJal (zero, l2));
           emit ctx (ALabel l1);
           emit ctx (AAddi (dst, zero, 1L));
           emit ctx (ALabel l2)
       | Ne ->
           emit ctx (AXor (dst, t0, t1));
           let l1 = new_label ctx "ne" in
           let l2 = new_label ctx "ne" in
           emit ctx (ABne (dst, zero, l1));
           emit ctx (AAddi (dst, zero, 0L));
           emit ctx (AJal (zero, l2));
           emit ctx (ALabel l1);
           emit ctx (AAddi (dst, zero, 1L));
           emit ctx (ALabel l2)
       | Lt ->
           emit ctx (ASlt (dst, t0, t1))
       | Le ->
           emit ctx (ASlt (dst, t1, t0));
           emit ctx (AXori (dst, dst, 1L))
       | Gt ->
           emit ctx (ASlt (dst, t1, t0))
       | Ge ->
           emit ctx (ASlt (dst, t0, t1));
           emit ctx (AXori (dst, dst, 1L)))
  | EUn (Neg, e) ->
      gen_expr ctx t0 e;
      emit ctx (ASub (dst, zero, t0))
  | EUn (Not, e) ->
      gen_expr ctx t0 e;
      emit ctx (AXori (dst, t0, 1L))

let rec gen_stmt ctx = function
  | SDecl (name, init) ->
      let offset = ctx.current_sp_offset in
      ctx.current_sp_offset <- offset + 8;
      Hashtbl.add ctx.var_offset name offset;
      (match init with
       | Some e ->
           gen_expr ctx t0 e;
           emit ctx (ASd (t0, sp, Int64.of_int offset))
       | None -> ())
  | SAssign (name, e) ->
      let offset = Hashtbl.find ctx.var_offset name in
      gen_expr ctx t0 e;
      emit ctx (ASd (t0, sp, Int64.of_int offset))
  | SIf (cond, then_, else_) ->
      let else_label = new_label ctx "else" in
      let end_label = new_label ctx "endif" in
      gen_expr ctx t0 cond;
      emit ctx (ABeq (t0, zero, else_label));
      gen_stmt ctx then_;
      (match else_ with
       | Some e ->
           emit ctx (AJal (zero, end_label));
           emit ctx (ALabel else_label);
           gen_stmt ctx e;
           emit ctx (ALabel end_label)
       | None ->
           emit ctx (ALabel else_label))
  | SWhile (cond, body) ->
      let start_label = new_label ctx "while" in
      let end_label = new_label ctx "endwhile" in
      emit ctx (ALabel start_label);
      gen_expr ctx t0 cond;
      emit ctx (ABeq (t0, zero, end_label));
      gen_stmt ctx body;
      emit ctx (AJal (zero, start_label));
      emit ctx (ALabel end_label)
  | SBlock stmts ->
      List.iter (gen_stmt ctx) stmts
  | SReturn e ->
      gen_expr ctx a0 e

let generate_program prog stack_size ~stack_top ~result_addr =
  let ctx = create_ctx stack_size in
  
  (* Prologue: setup stack pointer - use ADDI for small values *)
  emit ctx (AComment "Prologue: setup stack pointer");
  if stack_top >= -2048L && stack_top <= 2047L then
    emit ctx (AAddi (sp, zero, stack_top))
  else
    emit ctx (ALi (sp, stack_top));
  
  (* Generate main function body *)
  List.iter (gen_stmt ctx) prog.main;
  
  (* Epilogue: store result and ebreak *)
  emit ctx (AComment "Epilogue: store result and halt");
  emit ctx (ASd (a0, zero, result_addr));  (* sd x10, result_addr(x0) *)
  emit ctx AEbreak;
  
  List.rev ctx.code

(* Resolve labels and encode to machine code *)
type resolved_code = {
  instructions: (string option * int64) list;  (* optional label, encoded word *)
  label_addresses: (string, int) Hashtbl.t;
}

let resolve_labels asm_list =
  let label_addrs = Hashtbl.create 16 in
  let addr = ref 0 in
  
  (* First pass: collect labels *)
  List.iter (function
    | ALabel lab -> Hashtbl.add label_addrs lab !addr
    | AComment _ -> ()
    | _ -> addr := !addr + 4
  ) asm_list;
  
  (* Second pass: encode with label resolution *)
  addr := 0;
  let insts = ref [] in
  List.iter (fun asm ->
    match asm with
    | ALabel _ -> ()
    | AComment _ -> ()
    | _ ->
        let enc = match asm with
          | AInst w -> w
          | ALi (rd, imm) ->
              if imm >= -2048L && imm <= 2047L then
                addi (Int64.of_int rd) (Int64.of_int zero) imm
              else
                let hi = Int64.shift_right_logical (Int64.add imm 0x800L) 12 in
                lui (Int64.of_int rd) hi
          | AAddi (rd, rs1, imm) -> 
              addi (Int64.of_int rd) (Int64.of_int rs1) imm
          | AAdd (rd, rs1, rs2) -> 
              add (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | ASub (rd, rs1, rs2) -> 
              sub (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | AMul (rd, rs1, rs2) -> 
              mul (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | AAnd (rd, rs1, rs2) -> 
              and_ (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | AOr (rd, rs1, rs2) -> 
              or_ (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | AXor (rd, rs1, rs2) -> 
              xor (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | ASll (rd, rs1, rs2) -> 
              sll (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | ASrl (rd, rs1, rs2) -> 
              srl (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | ASra (rd, rs1, rs2) -> 
              sra (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | ASlli (rd, rs1, sh) -> 
              slli (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int sh)
          | ASrli (rd, rs1, sh) -> 
              srli (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int sh)
          | ASrai (rd, rs1, sh) -> 
              srai (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int sh)
          | ASlt (rd, rs1, rs2) -> 
              slt (Int64.of_int rd) (Int64.of_int rs1) (Int64.of_int rs2)
          | AXori (rd, rs1, imm) -> 
              xori (Int64.of_int rd) (Int64.of_int rs1) imm
          | ALd (rd, rs1, off) -> 
              ld (Int64.of_int rd) (Int64.of_int rs1) off
          | ASd (rs2, rs1, off) -> 
              sd (Int64.of_int rs2) (Int64.of_int rs1) off
          | ABeq (rs1, rs2, lab) ->
              let target = Hashtbl.find label_addrs lab in
              let offset = target - !addr in
              beq (Int64.of_int rs1) (Int64.of_int rs2) (Int64.of_int offset)
          | ABne (rs1, rs2, lab) ->
              let target = Hashtbl.find label_addrs lab in
              let offset = target - !addr in
              bne (Int64.of_int rs1) (Int64.of_int rs2) (Int64.of_int offset)
          | ABlt (rs1, rs2, lab) ->
              let target = Hashtbl.find label_addrs lab in
              let offset = target - !addr in
              blt (Int64.of_int rs1) (Int64.of_int rs2) (Int64.of_int offset)
          | ABge (rs1, rs2, lab) ->
              let target = Hashtbl.find label_addrs lab in
              let offset = target - !addr in
              bge (Int64.of_int rs1) (Int64.of_int rs2) (Int64.of_int offset)
          | AJal (rd, lab) ->
              let target = Hashtbl.find label_addrs lab in
              let offset = target - !addr in
              jal (Int64.of_int rd) (Int64.of_int offset)
          | AJalr (rd, rs1, off) -> 
              jalr (Int64.of_int rd) (Int64.of_int rs1) off
          | AEbreak -> ebreak
          | _ -> failwith "unhandled instruction"
        in
        insts := (None, enc) :: !insts;
        addr := !addr + 4
  ) asm_list;
  
  { instructions = List.rev !insts; label_addresses = label_addrs }

let emit_hex resolved =
  List.map (fun (_, w) -> Encode_rv64.to_hex w) resolved.instructions
