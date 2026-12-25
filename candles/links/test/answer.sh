# One answer over http: next.html, packed. What it was asked goes to the file asked
cr=$(printf '\r')
while IFS= read -r l && [ "$l" != "$cr" ]; do printf '%s\n' "${l%"$cr"}"; done >asked
printf 'HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Encoding: gzip\r\nConnection: close\r\n\r\n'
cat next.html.gz
