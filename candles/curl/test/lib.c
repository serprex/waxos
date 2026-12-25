// lib SOCKET URL: writes what's there to stdout, with libcurl
#include <curl/curl.h>

int main(int argc, char **argv) {
	CURL *c;
	if (argc < 3 || curl_global_init(CURL_GLOBAL_DEFAULT) || !(c = curl_easy_init())) return 2;
	curl_easy_setopt(c, CURLOPT_UNIX_SOCKET_PATH, argv[1]);
	curl_easy_setopt(c, CURLOPT_URL, argv[2]);
	CURLcode e = curl_easy_perform(c);
	if (e) fprintf(stderr, "lib: %s\n", curl_easy_strerror(e));
	curl_easy_cleanup(c);
	curl_global_cleanup();
	return e != 0;
}
