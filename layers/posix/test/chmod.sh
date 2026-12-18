: >chmod.a
mkdir -p chmod.d/e
: >chmod.d/e/f
filt='cut -c1-10'
ok 0 '' chmod 640 chmod.a
ok 0 '-rw-r-----\n' ls -l chmod.a
ok 0 '' chmod u+x,g-r,o=w chmod.a
ok 0 '-rwx----w-\n' ls -l chmod.a
ok 0 '' chmod a=rX,u+w chmod.a
ok 0 '-rwxr-xr-x\n' ls -l chmod.a
ok 0 '' chmod g=u,o-x chmod.a
ok 0 '-rwxrwxr--\n' ls -l chmod.a
ok 0 '' chmod 4744 chmod.a
ok 0 '-rwsr--r--\n' ls -l chmod.a
ok 0 '' chmod -- a-x chmod.a
ok 0 '-rwSr--r--\n' ls -l chmod.a
ok 0 '' chmod 644 chmod.d/e/f
ok 0 '' chmod -R go-rwx chmod.d
ok 0 '-rw-------\n' ls -l chmod.d/e/f
filt=
bad 2 '' chmod zz chmod.a
bad 1 '' chmod 644 nosuch
bad 2 '' chmod 644
