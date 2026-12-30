// Finds where declarations start: a keyword in column 1. Takes up no text
#include "tree_sitter/parser.h"

static const char *const words[] = {
	"const", "custom", "data", "dataspan", "elem", "export", "func", "global", "header", "import", "include", "layout",
	"macro", "memory", "object", "ops", "rec", "reserve", "start", "string", "table", "tag", "type", "when",
};

static bool blank(int c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; }

void *tree_sitter_wa_external_scanner_create(void) { return 0; }
void tree_sitter_wa_external_scanner_destroy(void *p) { (void)p; }
unsigned tree_sitter_wa_external_scanner_serialize(void *p, char *buf) { (void)p; (void)buf; return 0; }
void tree_sitter_wa_external_scanner_deserialize(void *p, const char *buf, unsigned n) { (void)p; (void)buf; (void)n; }

bool tree_sitter_wa_external_scanner_scan(void *p, TSLexer *lexer, const bool *valid) {
	(void)p;
	if (!valid[0]) return false;
	while (blank(lexer->lookahead)) lexer->advance(lexer, true);
	if (lexer->eof(lexer) || lexer->get_column(lexer)) return false;
	lexer->mark_end(lexer);
	char w[9];
	int n = 0;
	for (; lexer->lookahead >= 'a' && lexer->lookahead <= 'z' && n < 8; n++) {
		w[n] = lexer->lookahead;
		lexer->advance(lexer, false);
	}
	w[n] = 0;
	// const?
	if (lexer->lookahead == '?' && n == 5 && w[4] == 't') lexer->advance(lexer, false);
	if (!lexer->eof(lexer) && !blank(lexer->lookahead) && lexer->lookahead != '#') return false;
	for (unsigned i = 0; i < sizeof words / sizeof *words; i++) {
		int j = 0;
		while (w[j] && w[j] == words[i][j]) j++;
		if (w[j] == words[i][j]) {
			lexer->result_symbol = 0;
			return true;
		}
	}
	return false;
}
