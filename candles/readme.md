Packages for waxwing. Each dir has a recipe, `candle.sh`, & what goes with it, as patches & headers.

```
./run.sh -l sqlite             SQLite's prompt, as that's its run
./run.sh -l sqlite -- sh       sh, in waxwing with SQLite in it
wick run sqlite                in waxwing, the same as the first
./build.sh sqlite              only builds. The candle is out/candles/NAME-VERSION-KEY.tar.gz
wick add sqlite-*.tar.gz       in waxwing, installs one
wick unbox perl                in waxwing, has it run without a box, for one that's there to work on all of waxwing. wick box perl undoes it
wick build sqlite              in waxwing, builds it from its recipe in /src/candles, & prints the file it made
```

`build.sh` has `wick build` do it too, so both make the same file. In waxwing `fetch` gets the sources, over https, if it was added, as with `./run.sh -l fetch`, or in a dir that `seed.sh` made. They stay in `/var/wick`, each named by its SHA-256.
The page has no network yet, so there they have to be put there.
With `CPU=linux ./run.sh -r .` it's `wick build -c candles -s out/src -o out/candles sqlite`, which keeps what it builds.

`candle.sh` sets:

```
version=3.51.2
source='https://.. SHA256'     one a line. .tar.gz unpacked in /build, others are put there
needs='base wash'              layers & candles it runs with
starts=kilo                    candles whose programs it starts
tools=posix-xsi                layers & candles it's built with. With base, .wa files can include ../../layers/base/*.wa
wants=cwd                      what it can reach outside its box: cwd net screen sound, & keep for a /var that stays
run=sqlite3                    what `wick run` starts in its box, followed by what else that's given. With no command, run.sh & the page start it too
build() { }                    puts its files in $root. It starts in /build, which has the sources & all that's in the recipe's dir
```

- `build` runs in a box with only `tools` & what they need. There's no network, so all it uses is in `source`
- A layer in `tools` has to be one waxwing has. Its files are as they are in waxwing, so `echo` is that of posix-xsi
- Its programs go in `$root/bin`. Each gets a script in waxwing's `/bin`, which starts it in its box
- What it `needs` becomes part of it. What it `starts` keeps a box of its own, inside this one's: it has its own files, & this one's `/tmp`.
  It can't want what this one doesn't, nor `keep`, & this one needs sh, as `wash` has. `wick add` is given both
- It can't write to its root, & each run has a new `/tmp`. What it wants to keep goes in `/var`, with `wants=keep`, which is its `$HOME` too
- `build` can only write to `/build`, `$root` & `/tmp`
- A candle has plain files only. Those in `bin` are 755, all others 644
- It isn't built again until its dir, its sources or the files of its tools change. Its `test/` doesn't count, & `build` can't see it
- Source stays as upstream has it. Settings go in `-D` or a header next to the recipe
- A library is a candle of its own, with no programs, as only builds need it: `libcurl` is one, & `curl` has the program. It goes in `$root/usr/lib` & its headers in `$root/usr/include`. A candle that has it in `tools` finds them with `c17 -l`, as sqlite does with zlib. What it's built into needs nothing of it to run
- A commit on GitHub can be a source, as https://github.com/OWNER/REPO/archive/COMMIT.tar.gz

Tests are in a candle's `test/`. The top of its `run.sh` says what it does & how to start it, for most:

```
CPU=linux ./run.sh -n -l NAME && sh candles/NAME/test/run.sh
```
