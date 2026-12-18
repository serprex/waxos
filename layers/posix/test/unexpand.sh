printf '        a       b\n' | ok 0 '\ta       b\n' unexpand
printf '        a       b\n' | ok 0 '\ta\tb\n' unexpand -a
printf '    a   b\n' | ok 0 '\ta\tb\n' unexpand -t 4
printf 'ab  c\n' | ok 0 'ab  c\n' unexpand -a
