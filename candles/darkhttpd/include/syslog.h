// candle.sh takes --syslog out, so this is never called
#define LOG_INFO 6
#define syslog(...) abort()
