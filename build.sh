#!/bin/bash
set -eu
for file in zig.sh; do
  { echo "fn ${file%.*}_script() -> String {"; sed "s/^/  #|/" "$file"; echo "}"; } > "native/${file%.*}_generated.mbt"
done
g++ -std=c++17 -O2 -Wall -Wextra -Werror manifest.cpp -o cago-manifest
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
