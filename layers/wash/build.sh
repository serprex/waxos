# Run by run.sh from the top dir: $1 is the root being made, $2 the extension tools get in /bin
set -e
cp "$1/bin/wash$2" "$1/bin/sh$2"
