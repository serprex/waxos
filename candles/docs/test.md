# Tests

A candle's test is a recipe too, [`test/candle.sh`](candle.md). `wick test NAME` builds NAME, then runs the test's `build` in a box, as it does for a candle:

```
./candles/test.sh lua ..      builds & tests them from here, with CPU=linux, or CPU=wasm if that's set
wick test lua                  in waxwing
```

- Its `tools` are NAME, unless it says otherwise. `tools="$tools posix-xsi"` has more. NAME's files are merged with those of its tools, so it doesn't show whether `needs` has all that NAME needs
- `version` & `source` are NAME's too. `source=` is for a test that doesn't use it
- One of waxos itself, that installs nothing, has only the `test/`. It sets `version`, `source` & `tools`
- `/build` has all of NAME's dir & its sources. The test starts in `/build/test`
- `wants` is what it can reach outside its box: `net`, which 127.0.0.1 takes too, `screen`, `sound`, & whole paths, which are read only
- It runs each time, & fails if `build` does. If it puts files in `$root`, as a report, they're packed as NAME-test, & its file is printed

What needs a terminal or looks at the screen is run by one of these, from waxwing:

```
pty -s 24x80 kilo a.c <keys >shown          types what comes from keys, & puts what the terminal shows in shown
headless -g a.ppm -a a.wav pix a.png <do    has its last picture & what it played. Lines of do are events: key 16 1, text 113, move 10 20, ..
```
