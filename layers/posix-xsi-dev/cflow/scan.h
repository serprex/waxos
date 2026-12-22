// Reads C as c17 -E gives it, & tells a tool where each name is declared & used
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <ctype.h>

typedef enum { FUNC, DATA, TYPE, CONST } Kind;           // CONST: a name in an enum
typedef enum { GLOBAL, STATIC, AUTO, EXTERN } Store;     // GLOBAL has a definition here, EXTERN is only declared

typedef struct Decl {
	struct Decl *next;       // in the same scope
	char *name, *type;       // type as in char *(), for FUNC & DATA
	Kind kind;
	Store store;
	char *file, *in;         // in: the function it's in, or NULL
	int line;
	bool body;               // a function's definition
} Decl;

// What a tool has to have. d is NULL when a name isn't declared, & called is whether a ( comes after it
void declared(Decl *d);
void used(Decl *d, char *name, char *file, int line, char *in, bool called);
// The function in has its } here
void funcend(char *in, char *file, int line);

// Reads all of f
void scan(FILE *f, char *file);
// c17 -E with these options, ready for sh, on path. NULL with a message when it fails
void preprocess(char *opts, char *path);
bool ended(FILE *f);

extern char *tool;
_Noreturn void fail(const char *a, const char *b);
void *grow(void *p, size_t n);
char *fmt(const char *, ...);
char *quote(const char *);
bool ends(const char *s, const char *end);
