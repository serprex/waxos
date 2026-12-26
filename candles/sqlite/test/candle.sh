# sqlite3 keeps tables in a file, which two can have open
tools="$tools posix-xsi" source=
build() {
	sqlite3 a.db "create table birds(id integer primary key, name text, n int); create index by_n on birds(n);
		insert into birds(name, n) values('waxwing', 6), ('robin', 2), ('café', 40)"
	is "$(sqlite3 a.db 'select name, n * 7 from birds where n < 10 order by n')" "robin|14
waxwing|42"
	sqlite3 a.db 'explain query plan select * from birds where n = 6' | grep -q 'USING INDEX by_n'
	sqlite3 a.db 'begin; delete from birds; insert into birds(name) values(1); rollback'
	is "$(sqlite3 a.db 'select count(*), sum(n) from birds')" "3|48"
	# enough for a few pages, which are written over & some freed
	sqlite3 a.db "with recursive k(i) as (select 1 union all select i + 1 from k where i < 20000) insert into birds(name, n) select 'bird ' || i, i from k;
		update birds set name = name || name where n % 3 = 0; delete from birds where n % 7 = 0; vacuum"
	is "$(sqlite3 a.db 'pragma integrity_check')" ok
	sqlite3 a.db .dump | sqlite3 b.db
	sqlite3 a.db .dump >a.sql
	sqlite3 b.db .dump | cmp a.sql -

	# while one writes another can read what was there before, but not write
	mkfifo keys
	sqlite3 a.db <keys >said &
	exec 3>keys
	echo "begin immediate; insert into birds(name) values('new'); select 'begun';" >&3
	n=0
	until grep -q begun said; do n=$((n + 1)); [ $n -lt 100 ]; sleep 0.1; done
	is "$(sqlite3 a.db "select count(*) from birds where name = 'new'")" 0
	if sqlite3 a.db "insert into birds(name) values('other')" 2>err; then echo "two wrote at once"; exit 1; fi
	grep -q 'database is locked' err
	# one that waits for it gets its turn
	sqlite3 -cmd '.timeout 20000' a.db "insert into birds(name) values('other')" &
	sleep .3
	echo 'commit;' >&3
	exec 3>&-
	wait $!
	wait
	is "$(sqlite3 a.db "select count(*) from birds where name in ('new', 'other')")" 2
	is "$(sqlite3 a.db 'pragma integrity_check')" ok
}
is() { [ "$1" = "$2" ] || { echo "it gave: $1"; echo "not: $2"; exit 1; }; }
