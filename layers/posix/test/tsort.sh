printf 'a b\nb c\n' | ok 0 'a\nb\nc\n' tsort
printf 'x y z z\n' | ok 0 'x\ny\nz\n' tsort
printf 'a b b a\n' | bad 1 'a\nb\n' tsort
bad 2 '' tsort a b
