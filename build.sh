#!/bin/bash
set -eu
for file in zig.sh tools.sh db.sh; do
  { echo "fn ${file%.*}_script() -> String {"; echo "  let script ="; sed "s/^/    #|/" "$file"; echo "  script"; echo "}"; } > "native/${file%.*}_generated.mbt"
done
mkdir -p target/native
{ echo 'R"INDEX('; cat registry/index.toml; echo ')INDEX"'; } > target/native/index.inc
g++ -std=c++17 -O2 -Wall -Wextra -Werror -fPIC -c manifest.cpp -o target/native/manifest.o
ar rcs target/native/libcagometa.a target/native/manifest.o
export LIBRARY_PATH="$PWD/target/native${LIBRARY_PATH:+:$LIBRARY_PATH}"
moon clean
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
