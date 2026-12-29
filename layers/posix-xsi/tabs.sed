# adds the lists XSI has for assembler, COBOL, FORTRAN, PL/1 & SNOBOL
/^# tabs \[-n]/s/-n/-n | -a | -a2 | -c | -c2 | -c3 | -f | -p | -s | -u/
/usage: tabs/s/-n/-n|-a|-a2|-c|-c2|-c3|-f|-p|-s|-u/
/^#   n,/a\
#   -a ..   the lists XSI has for assembler, COBOL, FORTRAN, PL/1 & SNOBOL
s/^every=$/every= preset=/
/^	-\[0-9])/a\
	-a) preset=1,10,16,36,72 ;;\
	-a2) preset=1,10,16,40,72 ;;\
	-c) preset=1,8,12,16,20,55 ;;\
	-c2) preset=1,6,10,14,49 ;;\
	-c3) preset=1,6,10,14,18,22,26,30,34,38,42,46,50,54,58,62,67 ;;\
	-f) preset=1,7,11,15,19,23 ;;\
	-p) preset=1,5,9,13,17,21,25,29,33,37,41,45,49,53,57,61 ;;\
	-s) preset=1,10,55 ;;\
	-u) preset=1,12,20,44 ;;
# as if the list was given
/^if \[ \$# -gt 0/i\
[ -z "$preset" ] || set -- "$preset" "$@"
