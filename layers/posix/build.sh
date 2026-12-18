# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
set -e
# [ is test, wanting a ] at the end
cp "$1/bin/test$2" "$1/bin/[$2"
# the tests, to run once there's a sh: sh /test/run.sh
mkdir -p "$1/test"
cp layers/posix/test/*.sh "$1/test/"
# retest tries lib/bre.wa & lib/ere.wa for test/re.sh, wasitest tries WASI calls for test/wasi.sh, badcall wrong ones
for t in retest wasitest badcall; do
	LC_ALL=C awk -f wawk/rt/make.awk layers/posix/test/$t.wa "$1/test/$t"
	rm -f "$1/test/$t.d"
done
# awk tools: awk/NAME, with each "#include FILE" line replaced by awk/lib/FILE
for f in layers/posix/awk/*; do
	[ -f "$f" ] || continue
	awk -v lib=layers/posix/awk/lib '/^#include /{ f = lib "/" $2; while ((getline l < f) > 0) print l; close(f); next } 1' "$f" >"$1/bin/${f##*/}"
done
