Packages for waxwing. Each dir has a recipe, `candle.sh`, & what goes with it, as patches & headers.

Only core candles are here, those a waxwing has by default: `fetch` & `btget`. All others are in [chandlery](https://github.com/serprex/chandlery).

```
./run.sh -l fetch              sh, in waxwing with fetch in it. If a candle has a run, it starts that instead, & -- sh gives sh
./build.sh fetch               only builds. The candle is out/candles/NAME-VERSION-KEY.tar.gz
./candles/test.sh fetch ..     builds & tests them
```

These also take recipes from another dir, such as a clone's, if `CANDLES` is set to its whole path.

In waxwing:

```
wick run sqlite                starts SQLite's prompt, as that's its run
wick refresh                   gets the index of each chandlery
wick chandlery main            lists the candles in that of main
wick add sqlite                gets one from a chandlery, with those it needs, & installs it. It's how to update it too
wick add sqlite-*.tar.gz       installs one that's a file
wick build sqlite              builds it from its recipe in /src/candles, & prints the file it made
wick test lua                  builds & tests it
wick unbox perl                has it run without a box, for one that's there to work on all of waxwing. wick box perl undoes it
```

A chandlery is a site with an index of built candles. `/etc/wick/chandleries` has a line for each: its name, the URL of its index, & the public key that index is signed with. The first that has a candle is the one it comes from. By default there's one:

```
main https://serprex.github.io/chandlery/index e764fb8fd559f510aa112848d9b54224e764e81b4c45d46222c3a9824215cc26
```

The candles themselves come from BitTorrent peers, on the local network or found by DHT. `wick refresh` needs `fetch`, & `wick add` with a name needs `btget`.

`wick refresh` only takes an index with a good signature, & none older than the one it has. The index has a hash of each candle, so its signature is for them too, whoever they're from. A candle that's added as a file isn't checked.

- [docs/candle.md](docs/candle.md): what a recipe sets, how it's built, & what its box lets it reach
- [docs/build.md](docs/build.md): where builds get their sources, & put what they make
- [docs/test.md](docs/test.md): how to write a candle's test
