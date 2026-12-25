#!/bin/sh
# The git candle: history, merges, packs, hooks & submodules, & clones & pushes through a daemon in the same waxos
#   sh candles/git/test/run.sh     after ./run.sh -n -l git, with the same CPU: linux, or wasm
set -e
cd "$(dirname "$0")/../../.."
CPU=${CPU:-linux} timeout 120 ./run.sh -q -l git -- sh -ec '
	is() { [ "$1" = "$2" ] || { echo "wanted $2, got $1"; exit 1; }; }
	mkdir /tmp/t
	cd /tmp/t
	export GIT_AUTHOR_DATE="1000000000 +0000" GIT_COMMITTER_DATE="1000000000 +0000"
	git config --global user.name wax
	git config --global user.email wax@wax.test
	git config --global init.defaultBranch main
	git init -q a
	cd a
	awk "BEGIN { while (n++ < 2000) print n }" >n
	mkdir d
	echo one >d/f
	git add .
	git commit -qm one
	# the same hashes that git has elsewhere
	is "$(echo hello | git hash-object --stdin)" ce013625030ba8dba906f756967f9e9ca394464a
	is "$(git rev-parse HEAD^{tree})" 9f25e02bb586e5d9bb1613aa2aabe50ca44e4808
	is "$(git rev-parse HEAD)" bc28b3b8d40eee30f1b97238e3ab7f5075bd7649

	git checkout -qb other
	sed "s/^5\$/five/" n >new
	mv new n
	is "$(git diff --shortstat | xargs)" "1 file changed, 1 insertion(+), 1 deletion(-)"
	git commit -qam five
	git checkout -q main
	echo last >>n
	git stash -q
	is "$(tail -n 1 n)" 2000
	git stash pop -q
	git commit -qam last
	git merge -q -m both other >/dev/null
	is "$(sed -n "5p; \$p" n | xargs)" "five last"
	is "$(git log --format=%s | sort | xargs)" "both five last one"
	is "$(git blame -s n | grep -vc "^^")" 2
	git checkout -qb clash HEAD~1
	echo mine >>n
	echo "$(sed "s/^5\$/cinq/" n)" >n
	git commit -qam mine
	if git merge main >/dev/null 2>&1; then exit 1; fi
	grep -q "^<<<<<<< HEAD" n
	git merge --abort
	git rebase -q --onto main~1 HEAD~1
	is "$(git log --format=%s | sed 2q | xargs)" "mine last"
	git checkout -q main

	# with an editor, & a hook that says no
	GIT_EDITOR="echo edited >" git commit -q --allow-empty
	is "$(git log -1 --format=%s)" edited
	printf "#!/bin/sh\necho no >&2\nexit 1\n" >.git/hooks/pre-commit
	chmod +x .git/hooks/pre-commit
	if git commit -qm x --allow-empty 2>said; then exit 1; fi
	is "$(cat said)" no
	rm said .git/hooks/pre-commit

	is "$(git grep -h -n "^19[0-9]\$" | wc -l | xargs)" 10
	git gc -q --aggressive --prune=now
	git fsck --strict >/dev/null
	is "$(git count-objects -v | sed -n "s/^packs: //p")" 1
	is "$(git archive HEAD | pax | sort | xargs)" "d/ d/f n"
	cd ..

	git clone -q a local
	git clone -q --bare a srv.git
	git config --file srv.git/config daemon.receivepack true
	git daemon --listen=127.0.0.1 --port=9418 --export-all --reuseaddr --base-path=/tmp/t 2>log &
	n=0
	until git ls-remote git://127.0.0.1/srv.git >/dev/null 2>&1; do
		n=$((n + 1))
		[ $n -lt 100 ] || { cat log; exit 1; }
		sleep 0.1
	done
	git clone -q git://127.0.0.1/srv.git b
	is "$(git -C b rev-parse HEAD)" "$(git -C a rev-parse HEAD)"
	cd b
	# more than fits a pipe or a packet
	awk "BEGIN { srand(1); while (n++ < 60000) print rand() }" >big
	git add big
	git commit -qm big
	git push -q origin HEAD
	cd ../local
	git remote set-url origin git://127.0.0.1/srv.git
	git pull -q
	cmp big ../b/big
	cd ..
	git clone -q --depth 1 git://127.0.0.1/srv.git shallow
	is "$(git -C shallow rev-list --count HEAD)" 1

	cd local
	git submodule --quiet add git://127.0.0.1/srv.git sub
	git commit -qm sub
	cd ..
	git clone -q --recurse-submodules local whole
	cmp whole/sub/big local/big
	kill $!
	# what is not here says so, & this has http
	if git clone -q http://127.0.0.1:1/x no 2>said; then exit 1; fi
	grep -q "unable to access" said
' </dev/null
echo ok
