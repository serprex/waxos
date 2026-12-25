// There's no syslog yet, so git daemon --syslog says nothing
#define LOG_PID 1
#define LOG_DAEMON 24
#define LOG_ERR 3
#define LOG_INFO 6
#define openlog(name, how, what) ((void)0)
#define syslog(...) ((void)0)
