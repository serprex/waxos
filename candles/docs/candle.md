# candle.sh

The recipe of a candle. `wick build` runs it in waxwing, & `build.sh` has it do that. It sets:

```
version=3.51.2
source='https://.. SHA256'     one a line. .tar.gz unpacked in /build, others are put there
from=libcurl                   has the version & source of that recipe, but for one it sets itself. build() has it as $version
needs='base wash'              layers & candles it runs with
tools=posix-xsi                layers & candles it's built with. With base, .wa files can include ../../layers/base/*.wa,
                               with waxwing ../../layers/waxwing/lib/*.wa,
                               & with posix-c-dev the linker, ../../layers/posix-c-dev/ld/*.wa. c17's source is in
                               /layers/posix-c-dev/c17, & what it takes from libc next to that
run=sqlite3                    what run.sh & the page start when they're given no command. Its words are split at spaces, as no sh reads it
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

- A candle has plain files only. Those in a dir named `bin` are 755, all others 644
- Its files go in `/` as they are in `$root`, so programs are in `$root/bin`. They see all of waxwing
- One that `needs` a layer that waxwing doesn't have goes on that instead, as `plan9` does on `p9`. It's still built in waxwing
- `wick add` refuses a candle with a file that waxwing or another candle has already. So what isn't a program or a library is best in a dir with the candle's name
- What it keeps goes in `$HOME`. `wick rm` leaves that there
- A library is a candle of its own, with no programs, as only builds need it: `libcurl` is one, & `curl` has the program. It goes in `$root/usr/lib` & its headers in `$root/usr/include`. A candle that has it in `tools` finds them with `c17 -l`, as sqlite does with zlib. What it's built into needs nothing of it to run
