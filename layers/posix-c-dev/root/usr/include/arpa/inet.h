#ifndef _ARPA_INET_H
#define _ARPA_INET_H
#include <inttypes.h>
#include <sys/types.h>
typedef uint16_t in_port_t;
typedef uint32_t in_addr_t;
typedef unsigned socklen_t;
struct in_addr { in_addr_t s_addr; };
struct in6_addr { uint8_t s6_addr[16]; };
#define INET_ADDRSTRLEN 16
#define INET6_ADDRSTRLEN 46
// here as there's no <sys/socket.h> yet
#define AF_INET 2
#define AF_INET6 10
uint32_t htonl(uint32_t), ntohl(uint32_t);
uint16_t htons(uint16_t), ntohs(uint16_t);
const char *inet_ntop(int, const void *restrict, char *restrict, socklen_t);
int inet_pton(int, const char *restrict, void *restrict);
#endif
