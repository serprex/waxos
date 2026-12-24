// serve FILE CMD [ARG ..]: listens on a free port of 127.0.0.1, writes its number to FILE, & runs CMD with the first connection as stdin & stdout
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdio.h>
#include <sys/socket.h>
#include <unistd.h>

int main(int argc, char **argv) {
	struct sockaddr_in a = { .sin_family = AF_INET };
	socklen_t n = sizeof a;
	a.sin_addr.s_addr = inet_addr("127.0.0.1");
	int s = socket(AF_INET, SOCK_STREAM, 0);
	if (argc < 3 || s < 0 || bind(s, (struct sockaddr *)&a, n) || listen(s, 1) || getsockname(s, (struct sockaddr *)&a, &n)) return perror("serve"), 1;
	FILE *f = fopen(argv[1], "w");
	if (!f || fprintf(f, "%d\n", ntohs(a.sin_port)) < 0 || fclose(f)) return perror(argv[1]), 1;
	int c = accept(s, 0, 0);
	if (c < 0 || dup2(c, 0) < 0 || dup2(c, 1) < 0) return perror("accept"), 1;
	close(c);
	close(s);
	execvp(argv[2], argv + 2);
	return perror(argv[2]), 1;
}
