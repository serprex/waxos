// gethostbyname & gethostbyaddr. What they give is only good till the next call
#include <netdb.h>
#include <netinet/in.h>
#include <string.h>
#include <sys/socket.h>
enum { MOST = 16 };
static struct in_addr addrs[MOST];
static char name[256], *list[MOST + 1], *none[1];
static struct hostent host = { name, none, AF_INET, sizeof *addrs, list };
struct hostent *gethostbyname(const char *n) {
	struct addrinfo hint = { .ai_family = AF_INET, .ai_socktype = SOCK_STREAM, .ai_flags = AI_CANONNAME }, *all;
	if (getaddrinfo(n, NULL, &hint, &all)) return NULL;
	int i = 0;
	for (struct addrinfo *a = all; a && i < MOST; a = a->ai_next, i++) {
		addrs[i] = ((struct sockaddr_in *)a->ai_addr)->sin_addr;
		list[i] = (char *)&addrs[i];
	}
	list[i] = NULL;
	strlcpy(name, all->ai_canonname ? all->ai_canonname : n, sizeof name);
	freeaddrinfo(all);
	return i ? &host : NULL;
}
struct hostent *gethostbyaddr(const void *a, unsigned len, int family) {
	struct sockaddr_in s = { .sin_family = AF_INET };
	if (family != AF_INET || len != sizeof s.sin_addr) return NULL;
	memcpy(&s.sin_addr, a, len);
	if (getnameinfo((struct sockaddr *)&s, sizeof s, name, sizeof name, NULL, 0, NI_NAMEREQD)) return NULL;
	addrs[0] = s.sin_addr;
	list[0] = (char *)addrs;
	list[1] = NULL;
	return &host;
}
