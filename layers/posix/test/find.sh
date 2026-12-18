mkdir -p find.d/s/t
: >find.d/a
printf abc >find.d/s/b
ln -s a find.d/l
x chmod 600 find.d/a
x chmod 644 find.d/s/b
x touch -t 200001010000 find.d/a
ok 0 'find.d\nfind.d/a\nfind.d/l\nfind.d/s\nfind.d/s/b\nfind.d/s/t\n' find find.d
ok 0 'find.d/a\nfind.d/s/b\n' find find.d -type f
ok 0 'find.d/l\n' find find.d -type l
ok 0 'find.d/s/b\n' find find.d -name 'b*'
ok 0 'find.d/a\nfind.d/l\n' find find.d -name '[al]'
ok 0 'find.d/s/b\n' find find.d -path '*/s/*' -type f
ok 0 'find.d/s/t\nfind.d/s\nfind.d\n' find find.d -depth -type d
ok 0 'find.d\nfind.d/a\nfind.d/l\n' find find.d -name s -prune -o -print
ok 0 'find.d/a\nfind.d/l\nfind.d/s/b\n' find find.d ! -type d
ok 0 'find.d/a\nfind.d/s/b\n' find find.d '(' -name a -o -name b ')'
ok 0 'find.d/a\nfind.d/l\nfind.d/s/b\n' find -L find.d -type f
ok 0 'find.d/s/b\n' find find.d -size 1 -type f
ok 0 'find.d/s/b\n' find find.d -size 3c
ok 0 'find.d/a\n' find find.d -type f -size -1
ok 0 'find.d/a\n' find find.d -perm 600
ok 0 'find.d/a\nfind.d/s/b\n' find find.d -type f -perm -600
ok 0 'find.d/a\n' find find.d -mtime +1000
ok 0 'find.d/s/b\n' find find.d -type f -newer find.d/a
ok 0 'find.d/s/b\n' find find.d -links 1 -name b
ok 0 'X find.d/a\n' find find.d -name a -exec echo X {} ';'
ok 0 'find.d/a find.d/s/b\n' find find.d -type f -exec echo {} +
ok 0 'find.d/a\n' find find.d -name a -exec true ';' -print
ok 0 '' find find.d -name a -exec false ';' -print
ok 0 'find.d/a\0' find find.d -name a -print0
bad 2 '' find find.d -bad
bad 2 '' find find.d '('
bad 2 '' find find.d -exec echo
bad 1 '' find nosuch
