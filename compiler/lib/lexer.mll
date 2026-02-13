{
  open Parser

  exception Error of string

  let keyword_table = Hashtbl.create 16
  let () =
    List.iter (fun (k, t) -> Hashtbl.add keyword_table k t)
      [
        "long", LONG;
        "int", LONG;  (* treat int as long for simplicity *)
        "if", IF;
        "else", ELSE;
        "while", WHILE;
        "return", RETURN;
        "main", MAIN;
      ]
}

let digit = ['0'-'9']
let hexdigit = ['0'-'9' 'a'-'f' 'A'-'F']
let alpha = ['a'-'z' 'A'-'Z' '_']
let alnum = alpha | digit
let ident = alpha alnum*
let hexnum = "0x" hexdigit+
let decnum = digit+

rule token = parse
  | [' ' '\t' '\r' '\n']+ { token lexbuf }
  | "//" [^'\n']* { token lexbuf }
  | "/*" { comment lexbuf }
  | hexnum as s { INT (Int64.of_string s) }
  | decnum as s { INT (Int64.of_string s) }
  | ident as s { 
      try Hashtbl.find keyword_table s 
      with Not_found -> IDENT s 
    }
  | "+" { PLUS }
  | "-" { MINUS }
  | "*" { STAR }
  | "/" { SLASH }
  | "%" { PERCENT }
  | "&" { AMPERSAND }
  | "|" { PIPE }
  | "^" { CARET }
  | "~" { TILDE }
  | "<<" { LSHIFT }
  | ">>" { RSHIFT }
  | "==" { EQ }
  | "!=" { NE }
  | "<" { LT }
  | "<=" { LE }
  | ">" { GT }
  | ">=" { GE }
  | "=" { ASSIGN }
  | "(" { LPAREN }
  | ")" { RPAREN }
  | "{" { LBRACE }
  | "}" { RBRACE }
  | ";" { SEMI }
  | "," { COMMA }
  | "!" { BANG }
  | "&&" { AND }
  | "||" { OR }
  | eof { EOF }
  | _ { raise (Error ("Unknown character: " ^ Lexing.lexeme lexbuf)) }

and comment = parse
  | "*/" { token lexbuf }
  | eof { failwith "Unterminated comment" }
  | _ { comment lexbuf }
