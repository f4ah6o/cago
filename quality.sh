#!/usr/bin/env bash
set -euo pipefail
if [[ $(uname) == Darwin ]]; then sha256sum() { shasum -a 256 "$@"; }; fi
cli=$PWD/cago
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
reject() {
  if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi
}
mkdir inited
(
  cd inited
  "$cli" init
  "$cli" test
  grep -q '"source":"tests/example.cpp"' target/reports/results.json
  grep -q 'file="tests/example.cpp"' target/reports/junit.xml
)
"$cli" new trial
cd trial
rm tests/example.cpp
mkdir -p properties fuzz corpus tests
cat > properties/example.c <<'C'
#include <stdio.h>
#include <stdlib.h>

int main(void) {
  char value[64];
  if (fgets(value, 64, stdin) == NULL) {
    return 2;
  }
  return strtol(value, NULL, 10) > 9 ? 1 : 0;
}
C
cat > fuzz/example.c <<'C'
#include <stdio.h>

int main(void) { return getchar() == 'X' ? 1 : 0; }
C
printf 'XYZ' > corpus/first
echo 'int equal(int a, int b) { return a == b; }' > src/equal.c
cat > tests/check.c <<'C'
int equal(int a, int b);
int main(void) { return equal(3, 3) ? 0 : 1; }
C
"$cli" fmt
"$cli" pbt --cases 3 --seed 13
reject "$cli" pbt --seed 13 --cases 5
test "$(cat target/pbt/test0-13-3.input)" = 10
reject "$cli" pbt --replay target/pbt/test0-13-3.input
reject "$cli" fuzz --cases 4 --seed 7
test "$(cat target/fuzz/test0-7-0.input)" = X
reject "$cli" fuzz --replay target/fuzz/test0-7-0.input
rm corpus/first
"$cli" fuzz --cases 1
rm -rf corpus target/fuzz
cat > fuzz/example.c <<'C'
#include <stdio.h>

int main(void) {
  int count = 0;
  while (getchar() != EOF) {
    ++count;
  }
  return count > 16 ? 1 : 0;
}
C
"$cli" fmt
"$cli" fuzz --cases 1
reject "$cli" fuzz --cases 40 --seed 7
fuzz_out=$(ls target/fuzz/test0-7-*.input | head -n 1)
test "$(wc -c < "$fuzz_out")" -gt 16
rm -rf target/pbt
cat > properties/example.c <<'C'
#include <stdio.h>
#include <stdlib.h>

int main(void) {
  char value[64];
  if (fgets(value, 64, stdin) == NULL) {
    return 2;
  }
  return strtol(value, NULL, 10) < -9 ? 1 : 0;
}
C
"$cli" fmt
reject "$cli" pbt --seed 13 --cases 5
test "$(cat target/pbt/test0-13-4.input)" = -10
rm -rf target/pbt
cat > properties/example.c <<'C'
#include <stdio.h>
#include <stdlib.h>

int main(void) {
  char value[64];
  if (fgets(value, 64, stdin) == NULL) {
    return 2;
  }
  return strtol(value, NULL, 10) == 0 ? 1 : 0;
}
C
"$cli" fmt
reject "$cli" pbt --seed 13 --cases 2
test "$(cat target/pbt/test0-13-0.input)" = 0
sha256sum src/equal.c > "$work/expected"
CAGO_PRIVATE_TOOLS="" "$cli" mutate --limit 1
grep 'killed=1 survived=0' target/mutation.txt
if [[ $(uname) == Linux ]]; then
  CAGO_FORCE_TOOLS=1 "$cli" mutate --limit 1
  grep 'killed=1 survived=0' target/mutation.txt
fi
sha256sum -c "$work/expected"
echo 'int main(void) { return 0; }' > tests/check.c
reject "$cli" mutate
grep 'killed=0 survived=1' target/mutation.txt
sha256sum -c "$work/expected"
echo 'int main(void) { return 1; }' > tests/check.c
reject "$cli" mutate
grep 'baseline failed' target/mutation.txt
cat > properties/example.c <<'C'
#include <unistd.h>

int main(void) {
  sleep(3);
  return 0;
}
C
"$cli" fmt
if "$cli" pbt --cases 1 --timeout 1 > "$work/timed" 2>&1; then exit 1; fi
grep 'exit=124' "$work/timed"
