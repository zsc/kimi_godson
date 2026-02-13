(* Emitter: output assembly or hex *)

open Codegen

type output_format = 
  | Asm
  | Hex
  | Both

let emit_asm asm_list =
  String.concat "\n" (List.map string_of_asm asm_list)

let emit_hex resolved =
  List.map (fun (_, w) -> Encode_rv64.to_hex w) resolved.instructions

let write_file filename content =
  let oc = open_out filename in
  output_string oc content;
  close_out oc

let compile_program prog ~output ~dump_ast ~dump_asm ~stack_top ~result_addr =
  (* Semantic analysis *)
  let stack_size = Sema.analyze_program prog in
  
  (* Generate assembly *)
  let asm = generate_program prog stack_size ~stack_top ~result_addr in
  
  (* Dump AST if requested *)
  if dump_ast then begin
    Printf.printf "=== AST ===\n%s\n\n" (Ast.show_program prog)
  end;
  
  (* Dump assembly if requested *)
  if dump_asm then begin
    Printf.printf "=== Assembly ===\n%s\n\n" (emit_asm asm)
  end;
  
  (* Resolve labels and encode *)
  let resolved = resolve_labels asm in
  let hex_lines = emit_hex resolved in
  
  (* Write output *)
  let content = String.concat "\n" hex_lines ^ "\n" in
  write_file output content;
  Printf.printf "Generated: %s (%d instructions)\n" output (List.length hex_lines)
