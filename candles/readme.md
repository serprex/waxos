Packages for waxwing. Each dir has a recipe, `candle.sh`, & what goes with it, as patches & headers.

```
./run.sh -l sqlite             SQLite's prompt, as that's its run
./run.sh -l sqlite -- sh       sh, in waxwing with SQLite in it
wick run sqlite                in waxwing, the same as the first
./build.sh sqlite              only builds. The candle is out/candles/NAME-VERSION-KEY.tar
wick add sqlite-3.51.2-*.tar   in waxwing, installs one
wick build sqlite              in waxwing, builds it from its recipe in /src/candles, & prints the file it made
```

`build.sh` has `wick build` do it too, so both make the same file. In waxwing `fetch` gets the sources, over https, & they stay in `/var/wick`, each named by its SHA-256.
QEMU & the page have no network yet, so there they have to be put there.
With `CPU=linux ./run.sh -r .` it's `wick build -c candles -s out/src -o out/candles sqlite`, which keeps what it builds.

`candle.sh` sets:

```
version=3.51.2
source='https://.. SHA256'     one a line. A .tar.gz is unpacked in /build, others are put there
needs='base wash'              the layers & candles it runs with
tools=posix-xsi                the layers & candles it's built with. With base, .wa files can include ../../layers/base/*.wa
wants=cwd                      what it can reach outside its box: cwd net screen sound
run=sqlite3                    what `wick run` starts in its box, followed by what else that's given. With no command, run.sh & the page start it too
build() { }                    puts its files in $root. It starts in /build, which has the sources & all that's in the recipe's dir
```

- `build` runs in a box with only `tools` & what they need. There's no network, so all it uses is in `source`
- A layer in `tools` has to be one waxwing has. Its files are as they are in waxwing, so `echo` is that of posix-xsi
- Its programs go in `$root/bin`. Each gets a script in waxwing's `/bin`, which starts it in its box
- A candle has plain files only. Those in `bin` are 755, all others 644
- It isn't built again until its dir, its sources or the files of its tools change.
- Source stays as upstream has it. Settings go in `-D` or a header next to the recipe
- A library goes in `$root/usr/lib` & its headers in `$root/usr/include`. A candle that has it in `tools` finds them with `c17 -l`, as sqlite does with zlib
- A commit on GitHub can be a source, as https://github.com/OWNER/REPO/archive/COMMIT.tar.gz

Tests are in a candle's `test/`:

```
CPU=linux ./run.sh -n -l lua && sh candles/lua/test/run.sh              Lua's own tests
./build.sh luwa && sh boot/k1.sh sh candles/luwa/test/run.sh            luwa builds itself to the same bytes
CPU=linux ./run.sh -n -l lz4 && sh candles/lz4/test/run.sh              lz4 packs & unpacks files, & this computer's lz4 reads them
CPU=linux ./run.sh -n && sh candles/fetch/test/run.sh                   waxwing gets sources itself, from GitHub & sqlite.org
CPU=linux ./run.sh -n -l ii && sh candles/ii/test/run.sh                ii talks to an IRC server made of a script
CPU=linux ./run.sh -n -l doom && sh candles/doom/test/run.sh            Doom plays a demo, & is seen & heard
```
