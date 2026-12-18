ok 0 '' mkfifo -m 600 mkfifo.p
filt='cut -c1-10'
ok 0 'prw-------\n' ls -l mkfifo.p
filt=
bad 1 '' mkfifo mkfifo.p
bad 2 '' mkfifo -m zz mkfifo.q
