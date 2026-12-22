cat >calc.y <<'X'
%{
#include <ctype.h>
#include <stdio.h>
%}
%union { double d; int i; }
%token <d> NUM
%token END.OF 300 AFTER
%type <d> e
%left '+' '-'
%left '*' '/'
%nonassoc '<'
%right UMINUS
%start list
%%
list: | list '\n' | list e '\n' { printf("%g\n", $2); }
	| list error '\n' { yyerrok; printf("bad %d\n", YYRECOVERING()); } ;
e: NUM | e '+' e { $$ = $1 + $3; /* not $9 or } */ } | e '-' e { $$ = $1 - $3; }
	| e '*' e { $$ = $1 * $3; } | e '/' e { if ($3 == 0) YYERROR; $$ = $1 / $3; }
	| e '<' e { $$ = $1 < $3; } | '-' e %prec UMINUS { $$ = -$2; }
	| '(' { $<i>$ = 7; } e ')' { $$ = $3 + $<i>2 - 7; }
	| NUM { $<d>$ = $<d>0; } '!' { $$ = $1; }
%%
int yylex(void) {
	int c = getchar();
	if (c == EOF) return -1;
	if (!isdigit(c)) return c;
	yylval.d = c - '0';
	return NUM;
}
X
ok 0 '' yacc -d -v calc.y
ok 0 '' grep -q 'Summary' y.output
ok 0 '#define NUM 257\n#define UMINUS 259\n' grep -E 'NUM|UMINUS|END' y.tab.h
ok 0 '' c17 -o calc y.tab.c -l y
printf '1+2*3\n1-2-3\n(8/2)/2\n-2*-3\n((((1))))\n4!\n' | ok 0 '7\n-4\n2\n6\n1\n4\n' ./calc
printf '1<2<3\n5\n1/0\n6\n' | bad 0 'bad 0\n5\nbad 0\n6\n' ./calc
printf '1+' | bad 1 '' ./calc
bad 1 '' yacc nosuch.y
bad 2 '' yacc

# no %union, names & files of its own, $0, %prec with a literal, the same token from a number & a literal
cat >two.y <<'X'
%{
#include <stdio.h>
int yyerror(char *);
static int yylex(void);
%}
%token X 'q' 400
%%
s: X pair 'q' { printf("%d\n", $2); } ;
pair: X X { $$ = $0 * 100 + $1 * 10 + $2; } ;
%%
static int yylex(void) { static int n; yylval = ++n; return n < 4 ? X : n == 4 ? 400 : 0; }
int yyerror(char *s) { puts(s); return 0; }
int main(void) { return twoparse(); }
X
ok 0 '' yacc -l -b out -p two two.y
ok 1 '' grep '^#line' out.tab.c
ok 0 '' c17 -o two out.tab.c
ok 0 '123\n' ./two

# conflicts are told, but aren't errors
echo '%token I E X
%%
s: I s | I s E s | X ;' >else.y
bad 0 '' yacc -v else.y
ok 0 '    1 shift/reduce conflicts\n' grep shift/reduce.conflicts y.output

# -t
printf '%%%%\ns: "a" ;' >no.y; bad 1 '' yacc no.y
printf '%s\n' '%{
#include <stdio.h>
%}
%%
s: ;
%%
int yylex(void) { return 0; }
extern int yydebug;
int main(void) { yydebug = 1; return yyparse(); }' >t.y
ok 0 '' yacc -t t.y
ok 0 '' c17 -o t y.tab.c -l y
bad 0 '' ./t

# a long right recursion makes the stacks grow
printf '%s\n' '%{
#include <stdio.h>
%}
%%
s: r { printf("%d\n", $1); } ; r: { $$ = 0; } | 1x r { $$ = $2 + 1; } ;' | sed "s/1x/'x'/" >deep.y
printf '%s\n' '%%
int yylex(void) { static int n; return n++ < 5000 ? 120 : 0; }' >>deep.y
ok 0 '' yacc deep.y
ok 0 '' c17 -o deep y.tab.c -l y
ok 0 '5000\n' ./deep

# mistakes
for g in 's: t ;' 's: A { $$ = $2; } ;' 's: A' '%token A 5 B 5' "s: 'ab' ;" 's: A { ;' 'A: ;' ''; do
	case $g in %*) printf '%%token A\n%s\n%%%%\ns: A B;\n' "$g" ;; *) printf '%%token A\n%%%%\n%s\n' "$g" ;; esac >no.y
	case $g in 's: A') ok 0 '' yacc no.y ;; *) bad 1 '' yacc no.y ;; esac
done

# its own message for a syntax error
printf '%s\n' '%{
#include <stdio.h>
#define YYSYNTAX(state) printf("token %d\n", yychar)
%}
%%
s: ;
%%
int yylex(void) { return 65; }' >own.y
ok 0 '' yacc own.y
ok 0 '' c17 -o own y.tab.c -l y
ok 1 'token 65\n' ./own
