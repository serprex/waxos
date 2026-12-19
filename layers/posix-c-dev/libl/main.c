// The main of a program that has none, which only scans
int yylex(void);

int main(int argc, char *argv[]) {
	while (yylex()) ;
	return 0;
}
