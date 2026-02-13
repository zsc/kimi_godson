%{
  open Ast
%}

%token <int64> INT
%token <string> IDENT
%token LONG IF ELSE WHILE RETURN MAIN
%token PLUS MINUS STAR SLASH PERCENT
%token AMPERSAND PIPE CARET TILDE
%token LSHIFT RSHIFT
%token EQ NE LT LE GT GE
%token ASSIGN
%token LPAREN RPAREN LBRACE RBRACE
%token SEMI COMMA
%token BANG AND OR
%token EOF

%left OR
%left AND
%left PIPE
%left CARET
%left AMPERSAND
%left EQ NE
%left LT LE GT GE
%left LSHIFT RSHIFT
%left PLUS MINUS
%left STAR SLASH PERCENT
%right TILDE BANG NEG
%left LPAREN RPAREN

%start program
%type <Ast.program> program

%%

program:
  | func_decl EOF { $1 }
  ;

func_decl:
  | LONG MAIN LPAREN RPAREN LBRACE stmt_list RBRACE { { main = $6 } }
  | LONG MAIN LPAREN VOID RPAREN LBRACE stmt_list RBRACE { { main = $7 } }
  ;

VOID:
  | LONG { }
  ;

stmt_list:
  | { [] }
  | stmt stmt_list { $1 :: $2 }
  ;

stmt:
  | LONG IDENT SEMI { SDecl ($2, None) }
  | LONG IDENT ASSIGN expr SEMI { SDecl ($2, Some $4) }
  | IDENT ASSIGN expr SEMI { SAssign ($1, $3) }
  | IF LPAREN expr RPAREN stmt { SIf ($3, $5, None) }
  | IF LPAREN expr RPAREN stmt ELSE stmt { SIf ($3, $5, Some $7) }
  | WHILE LPAREN expr RPAREN stmt { SWhile ($3, $5) }
  | LBRACE stmt_list RBRACE { SBlock $2 }
  | RETURN expr SEMI { SReturn $2 }
  | SEMI { SBlock [] }
  ;

expr:
  | INT { EInt $1 }
  | IDENT { EVar $1 }
  | expr PLUS expr { EBin (Add, $1, $3) }
  | expr MINUS expr { EBin (Sub, $1, $3) }
  | expr STAR expr { EBin (Mul, $1, $3) }
  | expr AMPERSAND expr { EBin (And, $1, $3) }
  | expr PIPE expr { EBin (Or, $1, $3) }
  | expr CARET expr { EBin (Xor, $1, $3) }
  | expr LSHIFT expr { EBin (Shl, $1, $3) }
  | expr RSHIFT expr { EBin (Shr, $1, $3) }
  | expr EQ expr { EBin (Eq, $1, $3) }
  | expr NE expr { EBin (Ne, $1, $3) }
  | expr LT expr { EBin (Lt, $1, $3) }
  | expr LE expr { EBin (Le, $1, $3) }
  | expr GT expr { EBin (Gt, $1, $3) }
  | expr GE expr { EBin (Ge, $1, $3) }
  | MINUS expr %prec NEG { EUn (Neg, $2) }
  | BANG expr %prec NEG { EUn (Not, $2) }
  | TILDE expr %prec NEG { EUn (Not, $2) }
  | LPAREN expr RPAREN { $2 }
  ;
