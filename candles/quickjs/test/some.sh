# Runs each 4th of QuickJS's tests, from $1 on, & says which didn't end as they should
n=0
for f in tests/*.js; do
	n=$((n + 1))
	[ $((n % 4)) = "$1" ] || continue
	want=0
	case ${f#tests/} in
	# not tests by themselves
	fixture_* | assert.js | empty.js | microbench.js | test_worker_module.js) continue ;;
	# Atomics & Worker, which need threads
	atomics-store-leak.js | bug1301.js | bug1302.js | test_worker.js) continue ;;
	# only for run-test262, which has a global qjs, & doesn't mind a promise nobody handles
	bug1661.js | test_builtin.js) continue ;;
	esac
	if grep -q '^negative:' "$f"; then want=1; fi
	st=0
	timeout 20 qjs --std "$f" >out 2>&1 || st=$?
	[ $st = $want ] || { echo "$f ended with $st"; sed 5q out; }
done
