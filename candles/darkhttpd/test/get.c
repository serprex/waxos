// get PORT METHOD PATH [HEADER ..]: asks 127.0.0.1 for it, & writes the whole answer to stdout
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

int main(int argc, char **argv) {
	if (argc < 4) return 2;
	struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(atoi(argv[1])) };
	a.sin_addr.s_addr = inet_addr("127.0.0.1");
	int s = socket(AF_INET, SOCK_STREAM, 0);
	if (s < 0 || connect(s, (struct sockaddr *)&a, sizeof a)) return perror("get"), 1;
	char b[4096];
	int n = snprintf(b, sizeof b, "%s %s HTTP/1.1\r\nConnection: close\r\n", argv[2], argv[3]);
	for (int i = 4; i < argc; i++) n += snprintf(b + n, sizeof b - n, "%s\r\n", argv[i]);
	n += snprintf(b + n, sizeof b - n, "\r\n");
	if (write(s, b, n) != n) return perror("get"), 1;
	ssize_t r;
	while ((r = read(s, b, sizeof b)) > 0) fwrite(b, 1, r, stdout);
	return r < 0 ? perror("get"), 1 : 0;
}
