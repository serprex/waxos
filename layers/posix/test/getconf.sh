ok 0 '4096\n' getconf PATH_MAX /
ok 0 '2048\n' getconf LINE_MAX
ok 0 '32\n' getconf NSIG_MAX
ok 0 '202405\n' getconf _POSIX2_VERSION
ok 0 'undefined\n' getconf POSIX2_FORT_RUN
bad 1 '' getconf NOSUCH
ok 0 '2048\n' getconf -v POSIX_V7_ILP32_OFF32 LINE_MAX
bad 2 '' getconf -x LINE_MAX
ok 0 '/bin\n' getconf PATH
ok 0 'undefined\n' getconf _POSIX_ASYNCHRONOUS_IO
ok 0 '64\n' getconf _POSIX_THREAD_THREADS_MAX
ok 0 '99\n' getconf POSIX2_BC_BASE_MAX
# as each layer has it
ok 0 "$(getconf _POSIX2_C_DEV)\n" getconf POSIX2_C_DEV
# a start or an end of a name isn't one, nor is one of a path without it
bad 1 '' getconf LINE_MA
bad 1 '' getconf INE_MAX
bad 1 '' getconf PATH_MAX
bad 1 '' getconf LINE_MAX /
bad 2 '' getconf
bad 2 '' getconf LINE_MAX / /
n=$(getconf NPROCESSORS_ONLN)
ok 0 '' test "$n" -ge 1
ok 0 "$n\n" getconf NPROCESSORS_CONF
