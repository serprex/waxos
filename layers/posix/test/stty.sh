# without a terminal. layers/posix-upe/test/term has the rest
bad 1 '' sh -c 'stty </dev/null'
bad 1 '' sh -c 'stty -a </dev/null'
bad 1 '' sh -c 'echo x | stty -echo'
