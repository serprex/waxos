ok 0 '4096\n' getconf PATH_MAX /
ok 0 '2048\n' getconf LINE_MAX
ok 0 '32\n' getconf NSIG_MAX
ok 0 '202405\n' getconf _POSIX2_VERSION
ok 0 'undefined\n' getconf POSIX2_FORT_RUN
bad 1 '' getconf NOSUCH
ok 0 '2048\n' getconf -v POSIX_V7_ILP32_OFF32 LINE_MAX
bad 2 '' getconf -x LINE_MAX
