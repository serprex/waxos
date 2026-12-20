printf 'a\303\251\n' >u; printf 'a\377b\n' >bad; printf 'ab\303' >cut
ok 0 'a\303\251\n' iconv -f UTF-8 -t utf8 u
printf 'a\303\251\n' | ok 0 'a?\n' iconv -t ASCII
printf 'a\303\251\n' | ok 0 'a?\na?\n' iconv -t ASCII - u
ok 0 'a\n' iconv -c -f UTF-8 -t ASCII u
ok 0 'a\n' iconv -t ASCII//NON_IDENTICAL_DISCARD u
ok 0 'ab\n' iconv -c bad
bad 1 'a' iconv bad
ok 1 'a' iconv -s bad
bad 1 'a' iconv -f ASCII u
bad 1 'ab' iconv cut
ok 0 'ab' iconv -c cut
bad 1 '' iconv nosuch
bad 1 '' iconv -f nosuch u
bad 2 '' iconv -x
ok 0 'ASCII\nUTF-8\n' iconv -l
# characters across the ends of reads, with ASCII that's long enough to be done 16 at a time
x awk 'BEGIN { for (i = 0; i < 20000; i++) printf "%s", i % 100 ? "x\303\251\342\202\254\360\237\230\200" : "some plain text, which goes on\n" }' >long
x iconv long >out1
ok 0 '' cmp long out1
x iconv -t ASCII long >out1
x awk 'BEGIN { for (i = 0; i < 20000; i++) printf "%s", i % 100 ? "x???" : "some plain text, which goes on\n" }' >long
ok 0 '' cmp long out1
