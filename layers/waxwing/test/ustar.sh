# hdr NAME TYPE SIZE LINK: a header as tars had before POSIX. A dir needs x, or only root can go in it
hdr() {
	case $1 in */) mode=493 ;; *) mode=420 ;; esac
	{
		printf '%s' "$1"; head -c $((100 - ${#1})) /dev/zero
		printf '%06o \0%06o \0%06o \0%011o %011o ' $mode 0 0 "$3" 86400
		printf '        %b%s' "$2" "$4"; head -c $((355 - ${#4})) /dev/zero
	} >h
	s=$(od -An -v -tu1 h | awk '{ for (i = 1; i <= NF; i++) s += $i } END { print s }')
	head -c 148 h
	printf '%06o\0 ' "$s"
	tail -c +157 h
}
zeros() { head -c "$1" /dev/zero; }
{
	hdr d/ '\0' 0
	hdr d/a '\0' 6; echo hello; zeros 506
	hdr d/b 1 6 d/a
	hdr d/c 2 0 a
	hdr d/e 0 512; zeros 511; echo
	zeros 1024
} >v7.tar
bad 1 '' pax -f v7.tar
ok 0 'd/\nd/a\nd/b\nd/c\nd/e\n' sh -c 'ustar v7.tar | pax'
ok 0 '' sh -c 'ustar <v7.tar | pax -r'
ok 0 'hello\n' cat d/b
ok 0 'hello\n' cat d/c
ok 0 '512\n' sh -c 'wc -c <d/e | tr -d " "'
# what pax reads already stays the same
for x in ustar pax; do
	pax -w -x $x d >new.tar
	ok 0 '' sh -c 'ustar new.tar | cmp - new.tar'
done
# cut short, with a wrong sum, & something else
head -c 1200 v7.tar >cut.tar
bad 1 '' ustar cut.tar
sed 1s/d/e/ v7.tar >sum.tar
bad 1 '' ustar sum.tar
printf 'nope' | bad 1 '' ustar
: | bad 1 '' ustar
bad 1 '' ustar nosuch
bad 2 '' ustar v7.tar v7.tar
