# what k1 says of modules that are wrong in all sorts of ways, & of some that are fine. module.txt has them
awk '
/^== / {
	hex = $2 ~ /=x:$/
	n = $2
	sub(/(=x)?:$/, "", n)
	f = n (hex ? ".hex" : ".wa")
	sub(/^== [^ ]* /, "")
	print n ": " $0 >"list"
	printf "" >f
	next
}
/^#/ { next }
!hex { print >f; next }
# as printf takes bytes
{
	gsub(/module/, "00 61 73 6d 01 00 00 00")
	for (i = 1; i <= NF; i++) printf "\\%03o", (index("0123456789abcdef", substr($i, 1, 1)) - 1) * 16 + index("0123456789abcdef", substr($i, 2, 1)) - 1 >f
}' /test/module.txt
for f in *.hex; do printf "$(cat $f)" >${f%.hex}.wasm; done
ok 0 '' sh -c 'for f in *.wa; do wa $f ${f%.wa}.wasm || echo $f; done'
/test/module $(sed 's/:.*//' list) >said 2>&1
ok 0 '' diff list said
