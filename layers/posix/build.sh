# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
set -e
# [ is test, wanting a ] at the end
cp "$1/bin/test$2" "$1/bin/[$2"
# the tests, to run once there's a sh: sh /test/run.sh
mkdir -p "$1/test"
cp layers/posix/test/*.sh "$1/test/"
