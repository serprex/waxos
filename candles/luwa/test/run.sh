#!/bin/sh
# luwa builds itself: the runtime it makes must be the same as the one Lua made
#   sh boot/k1.sh sh candles/luwa/test/run.sh     from the top dir, after ./build.sh luwa
set -e
cd "$(dirname "$0")/../../.."
top=$PWD
. candles/luwa/candle.sh
# /bin, /lib & /tmp are only in this waxos
made=out/waxos/luwa/root/candles/luwa/root
cp $made/bin/luwa /bin/
cp $made/lib/luwa.wasm /lib/
wa candles/luwa/luac.wa /bin/luac
wa layers/waxwing/user/inflate.wa /bin/inflate
chmod +x /bin/luwa /bin/luac /bin/inflate
mkdir /tmp/luwa
cd /tmp/luwa
inflate "$top/out/src/${source##* }" | pax -r
cd "luwa-$commit"
export LUAC='luac /tmp/luwa/comp.wasm' LUWA_NOJIT=1
luwa rt/mkcomp.lua /tmp/luwa/comp.wasm
luwa rt/mkrt.lua /tmp/luwa/luwa.wasm
cmp /tmp/luwa/luwa.wasm "$top/$made/lib/luwa.wasm"
echo 'luwa builds itself: same bytes'
