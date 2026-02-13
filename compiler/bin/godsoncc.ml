(* Godson C Compiler - Main *)

open Godsoncc_lib

let usage = "godsoncc <input.c> [-o output.hex] [options]"

let main () =
  let input_file = ref "" in
  let output_file = ref "program.hex" in
  let dump_ast = ref false in
  let dump_asm = ref false in
  let stack_top = ref 0x400L in  (* 1024, within ADDI range *)
  let result_addr = ref 0L in
  
  let args = [
    ("-o", Arg.Set_string output_file, "Output hex file");
    ("--dump-ast", Arg.Set dump_ast, "Dump AST");
    ("--dump-asm", Arg.Set dump_asm, "Dump assembly");
    ("--stack-top", Arg.String (fun s -> stack_top := Int64.of_string s), "Stack top address");
    ("--result-addr", Arg.String (fun s -> result_addr := Int64.of_string s), "Result address");
  ] in
  
  Arg.parse args (fun f -> input_file := f) usage;
  
  if !input_file = "" then begin
    Printf.eprintf "Error: No input file specified\n";
    Arg.usage args usage;
    exit 1
  end;
  
  (* Read input file *)
  let ic = open_in !input_file in
  let content = really_input_string ic (in_channel_length ic) in
  close_in ic;
  
  (* Lex and parse *)
  let lexbuf = Lexing.from_string content in
  let prog =
    try Parser.program Lexer.token lexbuf
    with 
    | Lexer.Error msg ->
        Printf.eprintf "Lexer error at %d:%d: %s\n" 
          lexbuf.lex_curr_p.pos_lnum 
          (lexbuf.lex_curr_p.pos_cnum - lexbuf.lex_curr_p.pos_bol)
          msg;
        exit 1
    | Parser.Error ->
        Printf.eprintf "Parser error at %d:%d\n" 
          lexbuf.lex_curr_p.pos_lnum 
          (lexbuf.lex_curr_p.pos_cnum - lexbuf.lex_curr_p.pos_bol);
        exit 1
  in
  
  (* Compile *)
  try
    Emitter.compile_program prog 
      ~output:!output_file 
      ~dump_ast:!dump_ast 
      ~dump_asm:!dump_asm
      ~stack_top:!stack_top
      ~result_addr:!result_addr
  with
  | Sema.SemanticError msg ->
      Printf.eprintf "Semantic error: %s\n" msg;
      exit 1
  | Codegen.CodeGenError msg ->
      Printf.eprintf "Code generation error: %s\n" msg;
      exit 1
  | e ->
      Printf.eprintf "Error: %s\n" (Printexc.to_string e);
      exit 1

let () = main ()
