printf 'id -g; exit 3\n' | ok 3 '0\n' newgrp
printf 'pwd; echo ~\n' | ok 0 '/root\n/root\n' newgrp -l root
printf 'echo $v\n' | ok 0 'x\n' env v=x newgrp 0
printf 'echo "[$v]"\n' | ok 0 '[]\n' env v=x newgrp -l
printf 'umask\n' | ok 0 '0027\n' sh -c 'umask 27; newgrp'
# it can't change to it, but there's a new shell all the same
printf 'echo hi\n' | bad 0 'hi\n' newgrp nosuchgroup
printf 'echo hi\n' | bad 0 'hi\n' newgrp 12
bad 2 '' newgrp a b
bad 2 '' newgrp -x
