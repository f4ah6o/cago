#!/bin/bash
set -eu
for file in zig.sh tools.sh db.sh testkit.sh; do
  { echo "fn ${file%.*}_script() -> String {"; echo "  let script ="; sed "s/^/    #|/" "$file"; echo "  script"; echo "}"; } > "native/${file%.*}_generated.mbt"
done
mkdir -p target/native
pin=ae7a13539fb71f270b87eb2e874fbac80bc8dda2
src=target/native/doctest
if ! git -C "$src" cat-file -e "$pin:doctest/doctest.h" 2>/dev/null; then
  git init -q "$src"
  git -C "$src" fetch -q --depth=1 https://github.com/doctest/doctest.git "$pin"
fi
{
  echo 'R"CAGODOC('
  echo '/*'
  git -C "$src" show "$pin:LICENSE.txt"
  echo '*/'
  git -C "$src" show "$pin:doctest/doctest.h"
  echo ')CAGODOC"'
} > target/native/doctest.inc
{ echo 'R"INDEX('; cat registry/index.toml; echo ')INDEX"'; } > target/native/index.inc
g++ -std=c++17 -O2 -Wall -Wextra -Werror -fPIC -c manifest.cpp -o target/native/manifest.o
ar rcs target/native/libcagometa.a target/native/manifest.o
export LIBRARY_PATH="$PWD/target/native${LIBRARY_PATH:+:$LIBRARY_PATH}"
moon clean
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
