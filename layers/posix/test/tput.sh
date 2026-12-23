ok 0 '\033[H\033[2J' tput clear
ok 0 '\033c' tput -T xterm reset
ok 0 '\033[0m\033[?7h\033[?25h\033[H\033[2J' tput init clear
bad 4 '\033[H\033[2J' tput nope clear
bad 2 '' tput
bad 2 '' tput -Z clear
