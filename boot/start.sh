# Runs a command where k1.sh's tape ends, in a waxos with the posix layer in it
#   sh boot/start.sh CMD [ARG ..]
set -e
# what the next k1 is built with
sh kernel/ops/hex.sh "$PWD/boot/waxrun" /
sh boot/seed/k0.sh "$PWD/boot/waxrun" /
"$@"
