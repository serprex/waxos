#!/bin/sh
# The redis candle's server & redis-cli, both in one waxos: types, scripts, snapshots, threads, & a replica
#   sh candles/redis/test/run.sh     after ./run.sh -n -l redis, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
CPU=${CPU:-linux} timeout 120 ./run.sh -q -l redis -r "$tmp" -- sh -ec '
	is() { [ "$1" = "$2" ] || { echo "wanted $2, got $1"; cat log*; exit 1; }; }
	# start PORT FLAGS..
	start() {
		p=$1
		shift
		redis-server --port $p --bind 127.0.0.1 "$@" >>log.$p 2>&1 &
		n=0
		until [ "$(redis-cli -p $p ping 2>/dev/null)" = PONG ]; do
			n=$((n + 1))
			[ $n -lt 200 ] || { cat log.$p; exit 1; }
			sleep 0.1
		done
	}
	r() { redis-cli -p 7001 "$@"; }
	# until_is WANT COMMAND..   waits for it to print that
	until_is() {
		want=$1 n=0
		shift
		until [ "$("$@" | tr -d "\r")" = "$want" ]; do
			n=$((n + 1))
			[ $n -lt 100 ] || is "$("$@")" "$want"
			sleep 0.1
		done
	}
	info() { redis-cli -p $1 info | tr -d "\r" | sed -n "s/^$2://p"; }

	start 7001 --save "" --enable-module-command yes --repl-diskless-sync-delay 0
	is "$(r set a hello)" OK
	is "$(r get a)" hello
	r rpush l c a b >/dev/null
	is "$(r sort l alpha | xargs)" "a b c"
	r zadd z 2.25 two 1.5 one >/dev/null
	is "$(r zrange z 0 -1 withscores | xargs)" "one 1.5 two 2.25"
	r hset h f v g w >/dev/null
	is "$(r hget h g)" w
	is "$(r pfadd p a b c)$(r pfcount p)" 13
	is "$(r xadd s 1-1 k v)" 1-1
	is "$(r eval "return redis.call(\"get\", KEYS[1]) .. ARGV[1]" 1 a !)" "hello!"
	is "$(r eval "return cjson.encode({1, 2.5, \"x\"})" 0)" "[1,2.5,\"x\"]"
	is "$(r incrbyfloat x 0.5)" 0.5
	# strings with each size of header
	for n in 20 200 70000; do is "$(r eval "redis.call(\"set\", KEYS[1], string.rep(\"x\", ARGV[1])) return redis.call(\"strlen\", KEYS[1])" 1 long$n $n)" $n; done
	is "$(r eval "for i = 1, 20000 do redis.call(\"set\", \"k\" .. i, i) end return redis.call(\"get\", \"k12345\")" 0)" 12345
	r set gone 1 px 50 >/dev/null
	until_is "" r get gone
	# one waits for what another sends
	r blpop q 10 >got &
	waits=$!
	until_is 1 info 7001 blocked_clients
	r rpush q x >/dev/null
	wait $waits
	is "$(xargs <got)" "q x"
	# what it cannot do says so
	r module load /none.so 2>&1 | grep -q "^ERR Error loading"
	! redis-server --port 7009 --syslog-enabled yes >log.x 2>&1

	# a replica gets a snapshot, which a fork writes, & then what changes
	start 7002 --save "" --dbfilename two.rdb --replicaof "127.0.0.1 7001"
	until_is up info 7002 master_link_status
	is "$(redis-cli -p 7002 get k777)" 777
	r set later 1 >/dev/null
	until_is 1 redis-cli -p 7002 get later
	redis-cli -p 7002 shutdown nosave

	# back from a snapshot, & from a log of what was written
	size=$(r dbsize)
	# not until the fork for the replica is gone
	until_is "Background saving started" r bgsave
	until_is 0 info 7001 rdb_bgsave_in_progress
	is "$(info 7001 rdb_last_bgsave_status)" ok
	r shutdown nosave
	start 7001 --save ""
	is "$(r dbsize)" "$size"
	is "$(r strlen long70000)$(r hget h f)$(r lindex l 1)" 70000va
	r config set appendonly yes >/dev/null
	until_is 0 info 7001 aof_rewrite_in_progress
	r set last 2 >/dev/null
	r shutdown nosave
	rm dump.rdb
	start 7001 --save "" --appendonly yes --io-threads 4
	is "$(r get last)$(r dbsize)" "2$((size + 1))"

	# many at once, with threads for what they send
	redis-benchmark -p 7001 -c 40 -n 20000 -P 8 -q -t set,get,lpush,zadd >bench 2>&1
	is "$(tr "\r" "\n" <bench | grep -c "requests per second")" 4
	r flushall async >/dev/null
	is "$(r dbsize)" 0
	r shutdown nosave
	wait
	! grep -q "BUG REPORT" log*
	cat bench | tr "\r" "\n" | grep "per second" >speed
'
cat "$tmp/speed"
echo ok
