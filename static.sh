#!/usr/bin/env bash
set -euo pipefail
cli="$PWD/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
"$cli" new image
cd image
rm tests/example.cpp
"$cli" add libpng
grep 'name = "zlib"' Cago.lock
"$cli" add sqlite
export CAGO_OFFLINE=1
rm src/main.cpp
mkdir -p include
cat > include/c_only.h <<'C'
#pragma once

#ifndef __STDC_VERSION__
#error Expected C header mode
#endif
C
cat > src/main.c <<'C'
#include <png.h>
#include <sqlite3.h>
#include <stdio.h>
#include <zlib.h>

int main(void) {
  png_image image = {0};
  image.version = PNG_IMAGE_VERSION;
  image.width = 1;
  image.height = 1;
  image.format = PNG_FORMAT_RGBA;
  const unsigned char pixel[4] = {17, 33, 65, 255};
  unsigned char data[512];
  size_t size = sizeof(data);
  if (!png_image_write_to_memory(&image, data, &size, 0, pixel, 0, NULL)) {
    return 1;
  }
  png_image decoded = {0};
  decoded.version = PNG_IMAGE_VERSION;
  if (!png_image_begin_read_from_memory(&decoded, data, size)) {
    return 2;
  }
  decoded.format = PNG_FORMAT_RGBA;
  unsigned char out[4] = {0};
  if (!png_image_finish_read(&decoded, NULL, out, 0, NULL) ||
      crc32(0, pixel, 4) != crc32(0, out, 4)) {
    return 3;
  }
  sqlite3 *db = NULL;
  if (sqlite3_open(":memory:", &db) != SQLITE_OK) {
    sqlite3_close(db);
    return 4;
  }
  sqlite3_stmt *stmt = NULL;
  int ok = sqlite3_prepare_v2(db, "SELECT 6 * 7", -1, &stmt, NULL) == SQLITE_OK &&
           sqlite3_step(stmt) == SQLITE_ROW && sqlite3_column_int(stmt, 0) == 42;
  sqlite3_finalize(stmt);
  sqlite3_close(db);
  if (!ok) {
    return 5;
  }
  printf("png=%s zlib=%s sqlite=%s result=42\n", PNG_LIBPNG_VER_STRING, zlibVersion(), sqlite3_libversion());
  return 0;
}
C
"$cli" fmt
"$cli" run --locked | tee "$work/result"
grep 'png=1.6.54 zlib=1.3.1 sqlite=3.55.0 result=42' "$work/result"
for lib in libz libpng libsqlite3; do
  ar t "target/debug/.objects/$lib.a" > "$work/$lib"
  test -s "$work/$lib"
done
readelf -d target/debug/image > "$work/dynamic"
if grep -E 'NEEDED.*(libz\.|libpng|libsqlite)' "$work/dynamic"; then exit 1; fi
"$cli" build --locked | grep 'no work to do'
"$cli" add zlib
"$cli" build --locked
test "$(grep -c '^build .*libz.a: archive' target/debug/.objects/build.ninja)" = 1
"$cli" remove zlib
"$cli" build --locked
grep 'name = "zlib"' Cago.lock
grep -q 'clang .*src/main.c' compile_commands.json
"$cli" clangd --check=src/main.c --compile-commands-dir=.
rm include/c_only.h
cat > src/extra.cpp <<'CPP'
#include <sqlite3.h>

extern "C" int cago_sqlite_runtime() { return sqlite3_libversion_number(); }
CPP
sed -i '/^int main(void)/i int cago_sqlite_runtime(void);' src/main.c
sed -i '/^int main(void)/a printf("runtime=%d header=%d\\n", cago_sqlite_runtime(), SQLITE_VERSION_NUMBER); if (cago_sqlite_runtime() != SQLITE_VERSION_NUMBER) return 6;' src/main.c
"$cli" fmt
"$cli" run --locked
echo 'int unused(void) { int x; return 1; }' > src/invalid.c
"$cli" fmt
if "$cli" lint --locked; then exit 1; fi
rm src/invalid.c
printf 'corrupt' >> target/amalgamation/*/sqlite3.c
if "$cli" build --locked; then exit 1; fi

cd "$work"
"$cli" new custom
cd custom
git init -q "$work/source"
echo 'int example(void) { return VALUE; }' > "$work/source/sample.c"
git -C "$work/source" add .
git -C "$work/source" -c user.name=Test -c user.email=test@example.org commit -qm library
rev=$(git -C "$work/source" rev-parse HEAD)
dest="target/git/sample-$rev"
mkdir -p target/git
git clone -q "$work/source" "$dest"
git -C "$dest" remote set-url origin https://example.org/sample.git
cat > Cago.registry.toml <<INDEX
[sample]
latest = "1.0.0"
"1.0.0" = {recipe="sample", git="https://example.org/sample.git", rev="$rev"}
[recipes.sample]
output = "libsample"
sources = ["sample.c"]
defines = ["VALUE=42"]
INDEX
echo 'extern "C" int example(); int main() { return example() == 42 ? 0 : 1; }' > src/main.cpp
"$cli" add sample
"$cli" fmt
"$cli" run --locked
test -s target/debug/.objects/libsample.a
sed -i 's/VALUE=42/VALUE=41/' Cago.registry.toml
if "$cli" build --locked; then exit 1; fi
sed -i 's/VALUE=41/VALUE=1;false/' Cago.registry.toml
if "$cli" build; then exit 1; fi
sed -i 's/VALUE=1;false/VALUE=42/' Cago.registry.toml
echo 'dependencies = ["sample"]' >> Cago.registry.toml
if "$cli" build; then exit 1; fi
