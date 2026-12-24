#ifndef _SYS_SOCKET_H
#define _SYS_SOCKET_H
#include <sys/__iovec.h>
typedef unsigned socklen_t;
typedef unsigned short sa_family_t;
struct sockaddr { sa_family_t sa_family; char sa_data[14]; };
struct sockaddr_storage { sa_family_t ss_family; char __pad[6]; unsigned long long __room[15]; };
struct msghdr { void *msg_name; socklen_t msg_namelen; struct iovec *msg_iov; int msg_iovlen; void *msg_control; socklen_t msg_controllen; int msg_flags; };
struct cmsghdr { socklen_t cmsg_len; int cmsg_level, cmsg_type; };
struct linger { int l_onoff, l_linger; };
#define SCM_RIGHTS 1
#define __CMSG(n) (((n) + 3) & ~3u)
#define CMSG_DATA(c) ((unsigned char *)((c) + 1))
#define CMSG_LEN(n) (sizeof(struct cmsghdr) + (n))
#define CMSG_SPACE(n) (sizeof(struct cmsghdr) + __CMSG(n))
#define CMSG_FIRSTHDR(m) ((m)->msg_controllen >= sizeof(struct cmsghdr) ? (struct cmsghdr *)(m)->msg_control : (struct cmsghdr *)0)
#define __CMSG_LEFT(m, c) ((char *)(m)->msg_control + (m)->msg_controllen - (char *)(c))
#define CMSG_NXTHDR(m, c) (!(c) ? CMSG_FIRSTHDR(m) : \
	__CMSG_LEFT(m, c) < (long)(__CMSG((c)->cmsg_len) + sizeof(struct cmsghdr)) ? (struct cmsghdr *)0 : (struct cmsghdr *)((char *)(c) + __CMSG((c)->cmsg_len)))
#define SOCK_STREAM 1
#define SOCK_DGRAM 2
#define SOCK_RAW 3
#define SOCK_SEQPACKET 5
// as O_NONBLOCK, O_CLOEXEC & O_CLOFORK
#define SOCK_NONBLOCK 04000
#define SOCK_CLOEXEC 02000000
#define SOCK_CLOFORK 04000000
#define AF_UNSPEC 0
#define AF_UNIX 1
#define AF_INET 2
#define AF_INET6 10
#define SOL_SOCKET 1
#define SO_DEBUG 1
#define SO_REUSEADDR 2
#define SO_TYPE 3
#define SO_ERROR 4
#define SO_DONTROUTE 5
#define SO_BROADCAST 6
#define SO_SNDBUF 7
#define SO_RCVBUF 8
#define SO_KEEPALIVE 9
#define SO_OOBINLINE 10
#define SO_LINGER 13
#define SO_RCVLOWAT 18
#define SO_SNDLOWAT 19
#define SO_RCVTIMEO 20
#define SO_SNDTIMEO 21
#define SO_ACCEPTCONN 30
#define SO_PROTOCOL 38
#define SO_DOMAIN 39
#define SOMAXCONN 128
#define MSG_OOB 1
#define MSG_PEEK 2
#define MSG_DONTROUTE 4
#define MSG_CTRUNC 8
#define MSG_TRUNC 0x20
#define MSG_DONTWAIT 0x40
#define MSG_EOR 0x80
#define MSG_WAITALL 0x100
#define MSG_NOSIGNAL 0x4000
#define MSG_CMSG_CLOFORK 0x20000000
#define MSG_CMSG_CLOEXEC 0x40000000
#define SHUT_RD 0
#define SHUT_WR 1
#define SHUT_RDWR 2
int socket(int, int, int), socketpair(int, int, int, int *);
int bind(int, const struct sockaddr *, socklen_t), connect(int, const struct sockaddr *, socklen_t), listen(int, int);
int accept(int, struct sockaddr *restrict, socklen_t *restrict), accept4(int, struct sockaddr *restrict, socklen_t *restrict, int);
int getsockname(int, struct sockaddr *restrict, socklen_t *restrict), getpeername(int, struct sockaddr *restrict, socklen_t *restrict);
int getsockopt(int, int, int, void *restrict, socklen_t *restrict), setsockopt(int, int, int, const void *, socklen_t);
int shutdown(int, int), sockatmark(int);
ssize_t send(int, const void *, size_t, int), recv(int, void *, size_t, int);
ssize_t sendto(int, const void *, size_t, int, const struct sockaddr *, socklen_t);
ssize_t recvfrom(int, void *restrict, size_t, int, struct sockaddr *restrict, socklen_t *restrict);
ssize_t sendmsg(int, const struct msghdr *, int), recvmsg(int, struct msghdr *, int);
#endif
