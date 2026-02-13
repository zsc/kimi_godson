(* AST definitions for MiniC64 *)

type binop = 
  | Add | Sub | Mul 
  | And | Or | Xor 
  | Shl | Shr | Sar  (* shift left, logical right, arithmetic right *)
  | Eq | Ne | Lt | Le | Gt | Ge
[@@deriving show]

type unop = Neg | Not
[@@deriving show]

type expr =
  | EInt of int64
  | EVar of string
  | EBin of binop * expr * expr
  | EUn of unop * expr
[@@deriving show]

type stmt =
  | SDecl of string * expr option  (* variable declaration with optional init *)
  | SAssign of string * expr       (* assignment *)
  | SIf of expr * stmt * stmt option
  | SWhile of expr * stmt
  | SBlock of stmt list
  | SReturn of expr
[@@deriving show]

type program = {
  main: stmt list;
}
[@@deriving show]
