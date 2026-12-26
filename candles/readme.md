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
wants=cwd                      what it can reach outside its box: cwd net screen sound, & keep for a /var that stays.
                               /etc/resolv.conf or another whole path is that file or dir, read only, or with rw: before it to write too
run=sqlite3                    what `wick run` starts in its box, followed by what else that's given. With no command, run.sh & the page start it too
build() { }                    puts its files in $root. It starts in /build, which has the sources & all that's in the recipe's dir
```

- `build` runs in a box with only `tools` & what they need. There's no network, so all it uses is in `source`
- A layer in `tools` has to be one waxwing has. Its files are as they are in waxwing, so `echo` is that of posix-xsi
- Its programs go in `$root/bin`. Each gets a script in waxwing's `/bin`, which starts it in its box
- What it `needs` becomes part of it. What it `starts` keeps a box of its own, inside this one's: it has its own files, & this one's `/tmp`.
  It can't want what this one doesn't, nor `keep`, & this one needs sh, as `wash` has. `wick add` is given both
- It can't write to its root, & each run has a new `/tmp`. What it wants to keep goes in `/var`, with `wants=keep`, which is its `$HOME` too
- A path in `wants` is seen at the same place in the box. If it isn't there, the candle starts without it. What looks up names wants `/etc/resolv.conf`, as `net` doesn't bring it.
  The candle can't have files of its own there, & none of these paths can be in another
- `build` can only write to `/build`, `$root` & `/tmp`
- A candle has plain files only. Those in `bin` are 755, all others 644
- It isn't built again until its dir, its sources or the files of its tools change. Its `test/` doesn't count, & `build` can't see it
- Source stays as upstream has it. Settings go in `-D` or a header next to the recipe
- A library is a candle of its own, with no programs, as only builds need it: `libcurl` is one, & `curl` has the program. It goes in `$root/usr/lib` & its headers in `$root/usr/include`. A candle that has it in `tools` finds them with `c17 -l`, as sqlite does with zlib. What it's built into needs nothing of it to run
- A commit on GitHub can be a source, as https://github.com/OWNER/REPO/archive/COMMIT.tar.gz

A candle's test is a recipe too, `test/candle.sh`. `wick test NAME` builds NAME, then runs the test's `build` in a box as above:

```
sh candles/test.sh lua ..      builds & tests them from here, with CPU=linux, or CPU=wasm if that's set
wick test lua                  in waxwing
```

- Its `tools` are NAME, unless it says otherwise. `tools="$tools posix-xsi"` has more. NAME's files are merged with those of its tools, so it doesn't show whether `needs` has all that NAME needs
- `version` & `source` are NAME's too. `source=` is for a test that doesn't use it
- `/build` has all of NAME's dir & its sources. The test starts in `/build/test`
- `wants` can have `net`, which 127.0.0.1 takes too, `screen`, `sound`, & whole paths, which are read only
- It runs each time, & fails if `build` does. If it puts files in `$root`, as a report, they're packed as NAME-test, & its file is printed

What needs a terminal or looks at the screen is run by one of these, from waxwing:

```
pty -s 24x80 kilo a.c <keys >shown          types what comes from keys, & puts what the terminal shows in shown
headless -g a.ppm -a a.wav pix a.png <do    has its last picture & what it played. Lines of do are events: key 16 1, text 113, move 10 20, ..
```
