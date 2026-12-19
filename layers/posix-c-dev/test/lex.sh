# makes a scanner from stdin & then runs it on text $2, which should give $1
lexes() {
	cat >t.l
	ok 0 '' lex t.l
	ok 0 '' c17 -o t lex.yy.c -l l
	printf "$2" | ok 0 "$1" ./t
}
lexes 'a b\nc' 'a b\nc' <<'X'
%%
X
# POSIX's example, shorter
lexes 'K:if I:x1 ? F:3.5 O:+ N:42 ~\nK:then I:iff' 'if x1 = 3.5 + 42 {c}\nthen iff' <<'X'
%{
#include <math.h>
%}
DIGIT    [0-9]
ID       [a-z][a-z0-9]*
%p 5000
%%
{DIGIT}+ {
    printf("N:%d",
        atoi(yytext));
    }
{DIGIT}+"."{DIGIT}*   printf("F:%g", atof(yytext));
if|then|begin  printf("K:%s", yytext);
{ID}    printf("I:%s", yytext);
"+"|"-"|"*"|"/"        printf("O:%s", yytext);
"{"[^}\n]*"}"    putchar('~'); /* a comment */
[ \n]   ECHO;
.  putchar('?');
X
# {m,n} repeats all that's before it
lexes '[abab]ab|[xx]x[y-]\n[0]' 'ababab|xxxy-\nA' <<'X'
%%
ab{2}	printf("[%s]", yytext);
x{2}	printf("[%s]", yytext);
[]y\-]+|\x41{0,1}	printf("[%s]", yytext[0] == 'A' ? "0" : yytext);
X
# start conditions, code at the start of yylex, ^, $ & /
lexes '<>^a-a$\nb.<>b/bc<>(c) ' 'a-a\nb/*a*/bcc ' <<'X'
%s NORMAL
%x COMMENT
	static int calls;
%%
	if (!calls++) BEGIN NORMAL;
	printf("<>");
<NORMAL>"/*"	BEGIN COMMENT;
<COMMENT>"*/"	BEGIN INITIAL; putchar('.'); return 1;
<COMMENT>[^*]	;
^a	printf("^a");
a$	printf("a$");
b/c+	printf("b/"); ECHO; BEGIN 0;
b	ECHO;
<INITIAL>c/c	printf("c"); return 2;
<INITIAL,COMMENT>c	printf("(c)");
X
# a tail & a start that both differ in length
lexes '(xaab)cc(b)c\n' 'xaabccbc\n' <<'X'
%%
x*a*b/c+	printf("(%s)", yytext);
X
lexes 'xyz;xy;z;' 'xyz' <<'X'
%%
xyz	printf("xyz;"); REJECT;
xy	|
z	printf("%s;", yytext);
X
for how in %array %pointer; do
	echo $how >how.l
	cat how.l - <<'X' | lexes 'ab4 [abcd]4 i=e fg <gh>' 'abcdefgXh'
%%
ab	{ printf("ab%d ", yyleng + 2); yymore(); }
cd	printf("[%s]%d ", yytext, yyleng); printf("i=%c ", input());
f.X	yyless(1); printf("f"); yyless(1);
g	if (input() == 'X') { unput('g'); unput('>' - 1 + 1); printf("g <"); } else ECHO;
">"g	yyless(1); printf("g"); BEGIN 0; input(); printf("%c>", input());
X
done
# yywrap, & a match longer than any buffer to start with
cat >wrap.l <<'X'
%%
^a+	printf("%d;", yyleng);
\n	;
%%
int yywrap(void) {
	static int n;
	if (n++) return 1;
	yyin = fopen("in2", "r");
	return 0;
}
X
printf aaa >in2
ok 0 '' lex wrap.l
ok 0 '' c17 -o wrap lex.yy.c -l l
awk 'BEGIN { while (n++ < 20000) printf "a"; print "" }' >in1
ok 0 '20000;3;' ./wrap <in1

# two files, -t, & what -v says
echo '%%' >1.l; echo 'a ;' >2.l
filt='grep -c yylex.void'
ok 0 '2\n' lex -t 1.l 2.l
filt='grep -c states'
ok 0 '1\n' lex -v 1.l 2.l
filt=
ok 0 '' lex -nv 1.l 2.l
printf '%%%%\na\t;\na|b\t;\nb\t;\n' >no.l
bad 0 '' lex no.l
for r in '(a ;' 'a) ;' '[a ;' '"a ;' '{x} ;' '<x>a ;' '*a ;' 'a/b/c ;' 'a {'; do
	printf '%%%%\n%s\n' "$r" >no.l
	bad 1 '' lex no.l
done

# with yacc
cat >w.y <<'X'
%{
#include <stdio.h>
%}
%union { int n; char s[8]; }
%token <n> NUM
%token <s> WORD
%%
all: | all WORD '=' NUM ';' { printf("%s is %d\n", $2, $4); }
	| all error ';' { yyerrok; puts("?"); } ;
X
cat >w.l <<'X'
%{
#include "y.tab.h"
%}
%%
[0-9]+	yylval.n = atoi(yytext); return NUM;
[a-z]+	strcpy(yylval.s, yytext); return WORD;
[ \n]+	;
.	return *yytext;
X
ok 0 '' yacc -d w.y
ok 0 '' lex w.l
ok 0 '' c17 -o w y.tab.c lex.yy.c -l y -l l
echo 'a = 1; b 2; cd=34;' | bad 0 'a is 1\n?\ncd is 34\n' ./w
# text from somewhere other than yyin
cat >mem.l <<'X'
%{
static const char *text = "ab 12\ncd";
static int take(char *b, int max) { int n = 0; while (n < max && n < 2 && *text) b[n++] = *text++; return n; }
#define YY_INPUT(b, n, max) n = take(b, max)
%}
%%
^[a-z]+	printf("<%s>", yytext);
X
ok 0 '' lex mem.l
ok 0 '' c17 -o mem lex.yy.c -l l
ok 0 '<ab> 12\n<cd>' ./mem
