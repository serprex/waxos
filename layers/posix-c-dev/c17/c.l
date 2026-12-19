%{
// The scanner. It makes the preprocessor's tokens, with the parser's code for each operator
#include "c17.h"
#include "y.tab.h"
#define yylex scan
#define yywrap() 1
#define YY_INPUT(b, n, max) n = text(b, max)

static char *src, *file;
static Tok *cur;
static int line;
static bool bol, space;

static int text(char *b, int max) {
	int n = 0;
	while (n < max && *src) b[n++] = *src++;
	return n;
}
static void lines(void) { for (char *s = yytext; *s; s++) line += *s == '\n'; }

static void put(int kind, int op, int v) {
	Tok *t = cur = cur->next = mk(sizeof *t);
	Name *n = intern(yytext, yyleng);
	*t = (Tok){ .kind = kind, .op = op, .v = v, .s = n->s, .name = kind == T_ID ? n : NULL, .file = file, .line = line, .bol = bol, .space = space };
	bol = space = false;
}
#define P(op, v) put(T_PUNCT, op, v)
// A digraph is as what it stands for
#define D(text) P(text[0], 0); cur->s = text
%}
ID	[A-Za-z_\x80-\xff]
%%
\n	line++; bol = true; space = false;
[ \t\f\v\r]+|"//".*	space = true;
"/*"([^*]|\*+[^*/])*\*+"/"	lines(); space = true;
"/*"	P(0, 0); die(cur, "comment has no end");
(u8|[LuU])?\"([^"\\\n]|\\.)*\"	put(T_STR, 0, 0);
[LuU]?'([^'\\\n]|\\.)*'	put(T_CHAR, 0, 0);
(u8|[LuU])?\"([^"\\\n]|\\.)*	|
[LuU]?'([^'\\\n]|\\.)*	P(0, 0); /* fine in text that's skipped, so it's an error only when used */
\.?[0-9]([eEpP][+-]|[0-9.]|{ID})*	put(T_PPNUM, 0, 0);
{ID}([0-9]|{ID})*	put(T_ID, 0, 0);
"%:%:"	D("##");
"<:"	D("[");
":>"	D("]");
"<%"	D("{");
"%>"	D("}");
"%:"	D("#");
"##"	P(0, 0);
"..."	P(ELLIPSIS, 0);
"->"	P(ARROW, 0);
"++"	P(INCDEC, N_ADD);
"--"	P(INCDEC, N_SUB);
"+="	P(ASSIGN, N_ADD);
"-="	P(ASSIGN, N_SUB);
"*="	P(ASSIGN, N_MUL);
"/="	P(ASSIGN, N_DIV);
"%="	P(ASSIGN, N_MOD);
"&="	P(ASSIGN, N_AND);
"|="	P(ASSIGN, N_OR);
"^="	P(ASSIGN, N_XOR);
"<<="	P(ASSIGN, N_SHL);
">>="	P(ASSIGN, N_SHR);
"||"	P(OROR, N_LOR);
"&&"	P(ANDAND, N_LAND);
"=="	P(EQ, N_EQ);
"!="	P(EQ, N_NE);
"<"	P(REL, N_LT);
"<="	P(REL, N_LE);
">"	P(REL, N_GT);
">="	P(REL, N_GE);
"<<"	P(SHIFT, N_SHL);
">>"	P(SHIFT, N_SHR);
"|"	P('|', N_OR);
"^"	P('^', N_XOR);
"&"	P('&', N_AND);
"+"	P('+', N_ADD);
"-"	P('-', N_SUB);
"*"	P('*', N_MUL);
"/"	P(DIV, N_DIV);
"%"	P(DIV, N_MOD);
.	P((unsigned char)yytext[0], 0);
%%
Tok *tokenize(char *p, char *f) {
	Tok head = {0};
	src = p;
	file = f;
	cur = &head;
	line = 1;
	bol = true;
	space = false;
	yylex();
	bol = true;
	put(T_EOF, 0, 0);
	return head.next;
}
