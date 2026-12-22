# stdout isn't a terminal here, so it copies. term has the rest
printf 'a\n\n\nb\n' >f
printf 'c' >g
ok 0 'a\n\n\nb\nc' more f g
ok 0 'a\n\n\nb\n' more -s f
printf 'x\n' | ok 0 'x\n' more
printf 'x\n' | ok 0 'cx\n' more g -
bad 1 'c' more nosuch g
bad 2 '' more -n 0 f
