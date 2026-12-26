# wick build

`build.sh` builds candles with `wick build`, so both make the same file.

In waxwing `fetch` gets the sources, over https, if it was added, as with `./run.sh -l fetch`, or in a dir that `seed.sh` made. They stay in `/var/wick`, each named by its SHA-256.
The page has no network yet, so there they have to be put there.
With `CPU=linux ./run.sh -r .` it's `wick build -c candles -s out/src -o out/candles sqlite`, which keeps what it builds.
