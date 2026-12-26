# ops on tables, segments & refs. Those that go too far end the program
ok 0 '' /test/table
stops() { ok 1 "/test/table: wasm trap: $1\n" sh -c '/test/table $0 2>&1' $2; }
for i in 1 2 3 4 5 6 7 8; do stops 'out of bounds table access' $i; done
stops 'undefined element' 9
stops 'uninitialized element' 10
for i in 11 12; do stops 'out of bounds memory access' $i; done
stops 'out of bounds table access' 13
for i in 14 15 16; do stops 'out of bounds array access' $i; done
for i in 17 18; do stops 'null reference' $i; done
