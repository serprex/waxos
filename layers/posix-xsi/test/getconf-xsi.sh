# it can't be all of XSI, so it doesn't say it is
ok 0 'undefined\n' getconf _XOPEN_VERSION
ok 0 '202405\n' getconf _POSIX_THREAD_PROCESS_SHARED
