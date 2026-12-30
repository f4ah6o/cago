#!/usr/bin/env bash
set -euo pipefail
cli="$(pwd)/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
reject() {
    if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi
}
reject "$cli" new ../escape
"$cli" new hello
cd hello
reject "$cli" init
"$cli" fmt --check
"$cli" check
"$cli" run | grep 'Hello, Cago!'
"$cli" build --release
reject "$cli" test
mkdir tests
echo 'int main(){return 0;}' > tests/pass.cpp
reject "$cli" build
"$cli" fmt
"$cli" fmt --check
"$cli" test
echo 'int main() { return 7; }' > tests/pass.cpp
status=0
"$cli" test || status=$?
test "$status" = 7
echo 'int main() { return 0; } // NOLINT' > tests/pass.cpp
reject "$cli" check
echo 'int main() { int unused; }' > tests/pass.cpp
"$cli" fmt
reject "$cli" lint
echo 'int *ptr() { return 0; }' > tests/pass.cpp
"$cli" fmt
reject "$cli" lint
rm tests/pass.cpp
mkdir -p vendor/math/{src,include}
printf '[package]\nname="math"\nedition="c++20"\n' > vendor/math/Cago.toml
printf '\n[dependencies]\nmath={path="vendor/math"}\n' >> Cago.toml
echo 'int answer();' > vendor/math/include/answer.hpp
printf '#include "answer.hpp"\nint answer() { return 1; }\n' > vendor/math/src/math.cpp
printf '#include "answer.hpp"\nint main() { return answer() - 1; }\n' > src/main.cpp
"$cli" fmt
"$cli" run
export CAGO_OFFLINE=1
"$cli" build > "$work/repeat"
grep 'no work to do' "$work/repeat"
sleep 1
echo '// changed' >> vendor/math/include/answer.hpp
"$cli" build > "$work/rebuilt"
grep 'math.cpp' "$work/rebuilt"
grep 'main.cpp' "$work/rebuilt"
"$cli" build --locked
reject "$cli" run --target aarch64-linux-musl
"$cli" build --locked --target aarch64-linux-musl
readelf -h target/aarch64-linux-musl/debug/hello | grep AArch64
printf '\n[dependencies]\nhello={path="../.."}\n' >> vendor/math/Cago.toml
reject "$cli" check
