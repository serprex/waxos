Packages for waxwing. Each dir has a recipe, `candle.sh`, & what goes with it, as patches & headers.

```
./run.sh -l sqlite             SQLite's prompt, as that's its run
./run.sh -l sqlite -- sh       sh, in waxwing with SQLite in it
./build.sh sqlite              only builds. The candle is out/candles/NAME-VERSION-KEY.tar.gz
./candles/test.sh lua ..       builds & tests them
```

In waxwing:

```
wick run sqlite                the same as the first
wick add sqlite-*.tar.gz       installs one
wick build sqlite              builds it from its recipe in /src/candles, & prints the file it made
wick test lua                  builds & tests it
wick unbox perl                has it run without a box, for one that's there to work on all of waxwing. wick box perl undoes it
```

- [docs/candle.md](docs/candle.md): what a recipe sets, how it's built, & what its box lets it reach
- [docs/build.md](docs/build.md): where builds get their sources, & put what they make
- [docs/test.md](docs/test.md): how to write a candle's test
