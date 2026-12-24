#!/bin/sh
# Runs Lua's own tests, then os.lua
#   sh /test/run.sh            in waxos: ./run.sh -l lua -- sh /test/run.sh
# _port skips what isn't the same on all systems: locales, loading C libraries & signals
set -e
cd /test/lua
lua -e '_port=true' all.lua
lua os.lua
