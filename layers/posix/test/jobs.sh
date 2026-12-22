# many commands at once, which waxos spreads over its cores
ok 0 '40\n' sh -c 'i=0; while [ $i -lt 40 ]; do i=$((i+1)); echo $i & done | sort -u | wc -l | tr -d " "'
# each job's status gets to its own wait
ok 0 '1 2 3 4 5 6 7 8 \n' sh -c 'p=; for i in 1 2 3 4 5 6 7 8; do (exit $i) & p="$p $!"; done; for k in $p; do wait $k; printf "%d " $?; done; echo'
# long pipes, with more in them than a pipe holds
ok 0 '20000\n' sh -c 'awk "BEGIN { while (i++ < 20000) print i, \"some more text\" }" | cat | sed "s/some/a/" | cat | sort -n | cat | wc -l | tr -d " "'
# files made by many at once
ok 0 '16\n16\n' sh -c 'mkdir jobs.d; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do (echo $i >jobs.d/$i; cat jobs.d/$i >>jobs.d/$i.b; mv jobs.d/$i.b jobs.d/b$i) & done; wait; ls jobs.d | grep -c b; cat jobs.d/b* | sort -u | wc -l | tr -d " "; rm -r jobs.d'
# a fifo between two jobs
ok 0 '5000\n' sh -c 'mkfifo jobs.f; awk "BEGIN { while (i++ < 5000) print i }" >jobs.f & wc -l <jobs.f | tr -d " "; rm jobs.f'
