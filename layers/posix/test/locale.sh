# locale & localedef
ok 0 'LANG=x\nLC_CTYPE="x"\nLC_COLLATE=y\nLC_TIME="x"\nLC_NUMERIC="x"\nLC_MONETARY="x"\nLC_MESSAGES="x"\nLC_ALL=\n' env -i PATH="$PATH" LANG=x LC_COLLATE=y locale
ok 0 'LANG=\nLC_CTYPE="C.UTF-8"\nLC_COLLATE="C.UTF-8"\nLC_TIME="C.UTF-8"\nLC_NUMERIC="C.UTF-8"\nLC_MONETARY="C.UTF-8"\nLC_MESSAGES="C.UTF-8"\nLC_ALL=C.UTF-8\n' env -i PATH="$PATH" LC_TIME=y LC_ALL=C.UTF-8 locale
ok 0 'LC_TIME="C"\n' env -i PATH="$PATH" sh -c 'locale | grep TIME'
ok 0 "LANG='a b'\nLC_TIME=\"a b\"\n" env -i PATH="$PATH" LANG='a b' sh -c 'locale | grep "LANG\|TIME"'
ok 0 'C\nC.UTF-8\nPOSIX\n' locale -a
ok 0 'ASCII\nUTF-8\n' locale -m
ok 0 '.\n' locale decimal_point
ok 0 'LC_NUMERIC\ndecimal_point="."\n' locale -ck decimal_point
ok 0 'decimal_point="."\nthousands_sep=""\ngrouping=-1\n' locale -k LC_NUMERIC
ok 0 '^[yY]\n^[nN]\n' locale LC_MESSAGES
ok 0 'abday="Sun;Mon;Tue;Wed;Thu;Fri;Sat"\n' locale -k abday
ok 0 'charmap="ASCII"\n' env LC_ALL=C locale -k charmap
ok 0 'UTF-8\n' env LC_ALL=C.UTF-8 locale charmap
bad 1 '.\n' locale nosuch decimal_point
bad 2 '' locale -a -m
bad 2 '' locale -k
bad 3 '' localedef -f UTF-8 -i /dev/null xx
bad 4 '' localedef
