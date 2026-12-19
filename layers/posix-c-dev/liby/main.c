// The main of a program that has none, which only parses
#include <locale.h>

int yyparse(void);

int main(void) {
	setlocale(LC_ALL, "");
	return yyparse();
}
