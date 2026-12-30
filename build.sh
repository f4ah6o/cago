#!/bin/bash
set -eu
for file in manifest.py zig.sh; do
  { echo "fn ${file%.*}_script() -> String {"; sed "s/^/  #|/" "$file"; echo "}"; } > "native/${file%.*}_generated.mbt"
done
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
