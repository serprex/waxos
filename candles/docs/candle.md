# candle.sh

The recipe of a candle. `wick build` runs it in waxwing, & `build.sh` has it do that. It sets:

```
version=3.51.2
source='https://.. SHA256'     one a line. .tar.gz unpacked in /build, others are put there
needs='base wash'              layers & candles it runs with
starts=kilo                    candles whose programs it starts
tools=posix-xsi                layers & candles it's built with. With base, .wa files can include ../../layers/base/*.wa,
                               & with waxwing ../../layers/waxwing/lib/*.wa
wants=cwd                      what it can reach outside its box: cwd net screen sound, & keep for a /var that stays.
                               /etc/resolv.conf or another whole path is that file or dir, read only, or with rw: before it to write too
run=sqlite3                    what `wick run` starts in its box, followed by what else that's given. With no command, run.sh & the page start it too
build() { }                    puts its files in $root. It starts in /build, which has the sources & all that's in the recipe's dir
```

## Building

- `build` runs in a box with only `tools` & what they need. There's no network, so all it uses is in `source`
- `build` can only write to `/build`, `$root` & `/tmp`
- A layer in `tools` has to be one waxwing has. Its files are as they are in waxwing, so `echo` is that of posix-xsi
- Source stays as upstream has it. Settings go in `-D` or a header next to the recipe
- A commit on GitHub can be a source, as https://github.com/OWNER/REPO/archive/COMMIT.tar.gz
- It isn't built again until its dir, its sources or the files of its tools change. Its `test/` doesn't count, & `build` can't see it

## What it makes

- A candle has plain files only. Those in `bin` are 755, all others 644
- Its programs go in `$root/bin`. Each gets a script in waxwing's `/bin`, which starts it in its box
- A library is a candle of its own, with no programs, as only builds need it: `libcurl` is one, & `curl` has the program. It goes in `$root/usr/lib` & its headers in `$root/usr/include`. A candle that has it in `tools` finds them with `c17 -l`, as sqlite does with zlib. What it's built into needs nothing of it to run

## Its box

- What it `needs` becomes part of it. What it `starts` keeps a box of its own, inside this one's: it has its own files, & this one's `/tmp`.
  It can't want what this one doesn't, nor `keep`, & this one needs sh, as `wash` has. `wick add` is given both
- It can't write to its root, & each run has a new `/tmp`. What it wants to keep goes in `/var`, with `wants=keep`, which is its `$HOME` too
- A path in `wants` is seen at the same place in the box. If it isn't there, the candle starts without it. What looks up names wants `/etc/resolv.conf`, as `net` doesn't bring it.
  The candle can't have files of its own there, & none of these paths can be in another
