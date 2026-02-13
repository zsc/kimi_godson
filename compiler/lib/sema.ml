(* Semantic analysis for MiniC64 *)

open Ast

exception SemanticError of string

type env = {
  vars: (string, int) Hashtbl.t;  (* variable name -> stack offset *)
  mutable stack_offset: int;
}

let create_env () = {
  vars = Hashtbl.create 16;
  stack_offset = 0;
}

let add_var env name =
  if Hashtbl.mem env.vars name then
    raise (SemanticError ("Variable already declared: " ^ name));
  env.stack_offset <- env.stack_offset + 8;
  Hashtbl.add env.vars name (env.stack_offset - 8)

let get_var env name =
  try Hashtbl.find env.vars name
  with Not_found -> raise (SemanticError ("Undefined variable: " ^ name))

let rec analyze_expr env = function
  | EInt _ -> ()
  | EVar name -> ignore (get_var env name)
  | EBin (_, e1, e2) -> analyze_expr env e1; analyze_expr env e2
  | EUn (_, e) -> analyze_expr env e

let rec analyze_stmt env = function
  | SDecl (name, init) ->
      add_var env name;
      (match init with Some e -> analyze_expr env e | None -> ())
  | SAssign (name, e) ->
      ignore (get_var env name);
      analyze_expr env e
  | SIf (cond, then_, else_) ->
      analyze_expr env cond;
      analyze_stmt env then_;
      (match else_ with Some s -> analyze_stmt env s | None -> ())
  | SWhile (cond, body) ->
      analyze_expr env cond;
      analyze_stmt env body
  | SBlock stmts ->
      let new_env = { 
        vars = Hashtbl.copy env.vars; 
        stack_offset = env.stack_offset 
      } in
      List.iter (analyze_stmt new_env) stmts
  | SReturn e ->
      analyze_expr env e

let analyze_program prog =
  let env = create_env () in
  List.iter (analyze_stmt env) prog.main;
  env.stack_offset  (* return total stack size needed *)
