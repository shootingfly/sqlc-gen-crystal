#!/bin/sh
set -eu

# 3.35.0 is the first release supporting RETURNING. The source digest is from
# https://www.sqlite.org/releaselog/3_35_0.html (SHA3-256 of sqlite3.c).
output=$1
mkdir -p "$output"
curl --fail --location --retry 3 --output "$output/source.zip" https://www.sqlite.org/2021/sqlite-amalgamation-3350000.zip
unzip -oq "$output/source.zip" -d "$output"
source_file="$output/sqlite-amalgamation-3350000/sqlite3.c"
python3 - "$source_file" <<'PY'
import hashlib, pathlib, sys
expected = "73a740d881735bef9de7f7bce8c9e6b9e57fe3e77fa7d76a6e8fc5c262fbaedf"
actual = hashlib.sha3_256(pathlib.Path(sys.argv[1]).read_bytes()).hexdigest()
if actual != expected:
    raise SystemExit("SQLite minimum-version source digest mismatch")
PY
if [ "$(uname -s)" = Darwin ]; then
  cc -O2 -DSQLITE_ENABLE_JSON1 -DSQLITE_ENABLE_COLUMN_METADATA -DSQLITE_THREADSAFE=1 -DHAVE_USLEEP=1 -dynamiclib "$source_file" -o "$output/libsqlite3.dylib" -install_name "$output/libsqlite3.dylib"
else
  cc -O2 -DSQLITE_ENABLE_JSON1 -DSQLITE_ENABLE_COLUMN_METADATA -DSQLITE_THREADSAFE=1 -DHAVE_USLEEP=1 -fPIC -shared "$source_file" -o "$output/libsqlite3.so" -ldl -lpthread -lm
  ln -sf libsqlite3.so "$output/libsqlite3.so.0"
fi
