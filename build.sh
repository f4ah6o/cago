#!/bin/bash
set -eu
rm -f native/db_generated.mbt
for file in zig.sh tools.sh testkit.sh; do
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
if [[ $(uname) == Darwin || ${1:-} == --headers ]]; then
  [[ ${1:-} == --headers || $(uname -m) == arm64 ]] || { echo "Building Cago on macOS requires Apple Silicon" >&2; exit 1; }
  zig=$(bash zig.sh)
  toml=target/native/toml
  rev=30172438cee64926dc41fdd9c11fb3ba5b2ba9de
  git init -q "$toml"
  if ! git -C "$toml" cat-file -e "$rev^{commit}" 2>/dev/null; then
    git -C "$toml" fetch -q --depth=1 https://github.com/marzer/tomlplusplus.git "$rev"
  fi
  dirty=$(git -C "$toml" status --porcelain --ignored --untracked-files=all)
  test -z "$dirty"
  git -C "$toml" checkout -q --detach "$rev"
  if [[ ${1:-} == --headers ]]; then exit 0; fi
  sdk=$(xcrun --show-sdk-path)
  "$zig" c++ -mmacosx-version-min=15.0 -std=c++17 -O2 -Wall -Wextra -Werror -nostdinc++ -I "$sdk/usr/include/c++/v1" -isystem "$toml/include" -c manifest.cpp -o target/native/manifest.o
  stage=$(mktemp -d target/native/moon.XXXXXX)
  trap 'rm -rf "$stage"' EXIT
  cp moon.mod "$stage/"
  mkdir "$stage/native"
  cp native/*.mbt native/process.c "$stage/native/"
  sed 's/-Wl,--whole-archive .* -lm/manifest.o -lc++/' native/moon.pkg > "$stage/native/moon.pkg"
  cp target/native/manifest.o "$stage/"
  (cd "$stage" && moon build --target native --release)
  cp "$stage/_build/native/release/build/native/native.exe" cago
  exit 0
fi
g++ -std=c++17 -O2 -Wall -Wextra -Werror -fPIC -c manifest.cpp -o target/native/manifest.o
ar rcs target/native/libcagometa.a target/native/manifest.o
export LIBRARY_PATH="$PWD/target/native${LIBRARY_PATH:+:$LIBRARY_PATH}"
moon clean
moon build --target native --release
cp _build/native/release/build/native/native.exe cago
