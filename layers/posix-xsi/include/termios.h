#ifdef _XOPEN_SOURCE
// tcsetattr leaves these out, as terminals here have none of them. tcgetattr tells
#define ONLCR 2
#define OCRNL 4
#define ONOCR 010
#define ONLRET 020
#define OFILL 040
#define OFDEL 0100
#define NLDLY 0200
#define NL0 0
#define NL1 0200
#define CRDLY 01400
#define CR0 0
#define CR1 0400
#define CR2 01000
#define CR3 01400
#define TABDLY 06000
#define TAB0 0
#define TAB1 02000
#define TAB2 04000
#define TAB3 06000
#define BSDLY 010000
#define BS0 0
#define BS1 010000
#define VTDLY 020000
#define VT0 0
#define VT1 020000
#define FFDLY 040000
#define FF0 0
#define FF1 040000
#endif
