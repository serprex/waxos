# each command has its own umask, which those it runs start with
ok 0 '0077\n0077\n' sh -c 'umask 77; umask; sh -c umask'
ok 0 '0022\n' sh -c 'umask 22; sh -c "umask 77"; umask'
ok 0 '0022\n' sh -c 'umask 22; (umask 77); umask'
ok 0 '0022\n' sh -c 'umask 22; { umask 77; : >um.o; } & wait; umask'
filt='cut -c1-10'
ok 0 '-rw-------\ndrwx------\nprw-------\n' sh -c 'umask 77; : >um.a; mkdir um.b; mkfifo um.c; ls -ld um.a um.b um.c'
ok 0 '-rw-rw-rw-\ndrwxrwxrwx\n' sh -c 'umask 0; : >um.d; mkdir um.e; ls -ld um.d um.e'
filt=
