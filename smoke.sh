#!/usr/bin/env bash
set -euo pipefail
original="$(pwd)/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$original" "$work/cago"
cli="$work/cago"
cd "$work"
reject() {
    if "$@"; then echo "unexpected success: $*" >&2; exit 1; fi
}
reject "$cli" new ../escape
"$cli" --version | grep '^cago 0\.2\.0$'
reject "$cli" --version extra
"$cli" new hello
cd hello
reject "$cli" init
"$cli" fmt --check
"$cli" check
"$cli" run | grep 'Hello, Cago!'
"$cli" build --release
"$cli" test
rm tests/example.cpp
reject "$cli" test
mkdir -p tests
echo 'int main(){return 0;}' > tests/pass.cpp
reject "$cli" build
"$cli" fmt
"$cli" fmt --check
"$cli" test
echo 'int main() { return 7; }' > tests/pass.cpp
status=0
"$cli" test || status=$?
test "$status" = 7
grep '"source":"tests/pass.cpp"' target/reports/results.json
grep '"exit":7' target/reports/results.json
grep 'failures="1"' target/reports/junit.xml
grep 'file="tests/pass.cpp"' target/reports/junit.xml
test -z "$(find target/reports -maxdepth 1 -name '*.tmp')"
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
sed -i '1i#pragma once' vendor/math/include/answer.hpp
printf '#include "answer.hpp"\nint answer() { return 1; }\n' > vendor/math/src/math.cpp
printf '#include "answer.hpp"\nint main() { return answer() - 1; }\n' > src/main.cpp
"$cli" fmt
"$cli" run
export CAGO_OFFLINE=1
"$cli" build > "$work/repeat"
grep 'no work to do' "$work/repeat"
rm -f target/debug/hello
sleep 1
printf '#pragma once\nint answer();\ninline int *bad_ptr() { return 0; }\n' > vendor/math/include/answer.hpp
"$cli" fmt
if "$cli" build > "$work/tidy_fail" 2>&1; then echo "unexpected success: header lint" >&2; exit 1; fi
grep 'modernize-use-nullptr' "$work/tidy_fail"
test ! -e target/debug/hello
reject "$cli" build
test ! -e target/debug/hello
printf '#pragma once\nint answer();\n' > vendor/math/include/answer.hpp
"$cli" build
sleep 1
echo '// changed' >> vendor/math/include/answer.hpp
"$cli" build > "$work/rebuilt"
grep 'math.cpp' "$work/rebuilt"
grep 'main.cpp' "$work/rebuilt"
printf 'int equal(int a, int b) { return a == b; }\n' > src/equal.cpp
printf 'int extra() { return 42; }\n' > src/extra.cpp
printf '#include "answer.hpp"\nint equal(int a, int b);\nint extra();\nint main() { return (equal(answer(), 1) && extra() == 42) ? 0 : 1; }\n' > tests/reuse.cpp
"$cli" fmt
"$cli" test
"$cli" mutate --limit 1 > "$work/mutate_out" 2>&1
grep 'killed=1 survived=0' target/mutation.txt
grep 'case0' "$work/mutate_out"
if grep -E 'math\.cpp|extra\.cpp' "$work/mutate_out"; then
  echo "unexpected recompile during mutate" >&2
  exit 1
fi
rm src/equal.cpp src/extra.cpp tests/reuse.cpp
"$cli" tree --locked > "$work/tree"
grep '^hello (c++20)$' "$work/tree"
grep 'math (path: vendor/math)' "$work/tree"
cat > src/main.cpp <<'CPP'
#include "answer.hpp"
#include <cstdio>

int main(int argc, char **argv) {
  if (argc == 3) {
    std::printf("%s %s\n", argv[1], argv[2]);
  }
  return answer() - 1;
}
CPP
"$cli" fmt
"$cli" run -- --workspace hello | grep '^--workspace hello$'
printf '#include "answer.hpp"\nint main() { return answer() - 1; }\n' > src/main.cpp
"$cli" fmt
mkdir -p examples
cat > examples/demo.cpp <<'CPP'
#include "answer.hpp"
#include <cstdio>
int main(int argc,char **argv){std::printf("demo:%s:%d\n",argc>1?argv[1]:"",answer());return 0;}
CPP
reject "$cli" build --examples
"$cli" fmt
"$cli" build --examples
test -x target/debug/examples/demo
"$cli" run --example demo -- hi | grep '^demo:hi:1$'
reject "$cli" run --example missing
rm -rf examples
printf 'int main() { return 0; }\n' > tests/alpha.cpp
printf 'int main() { return 0; }\n' > tests/beta.cpp
"$cli" fmt
"$cli" test --filter alpha
grep 'tests/alpha.cpp' target/reports/results.json
if grep 'tests/beta.cpp' target/reports/results.json; then
  echo "unexpected beta in filtered test report" >&2
  exit 1
fi
reject "$cli" test --filter nonexistent
rm tests/alpha.cpp tests/beta.cpp
reject "$cli" clean extra
"$cli" clean
test ! -e target
"$cli" clean
ln -s "$work" target
reject "$cli" clean
rm target
"$cli" build --locked
reject "$cli" run --target aarch64-linux-musl
reject "$cli" build --target x86_64-macos
reject "$cli" test --no-run --target x86_64-macos
reject "$cli" pbt --no-run --target x86_64-macos
"$cli" build --locked --target aarch64-linux-musl
readelf -h target/aarch64-linux-musl/debug/hello | grep AArch64
printf '\n[dependencies]\nhello={path="../.."}\n' >> vendor/math/Cago.toml
reject "$cli" check

cd "$work"
"$cli" new consumer
cd consumer
git init -q "$work/upstream"
cp -r ../hello/vendor/math/{src,include} "$work/upstream"
printf '[package]\nname="math"\nedition="c++20"\n' > "$work/upstream/Cago.toml"
git -C "$work/upstream" add .
git -C "$work/upstream" -c user.name=Test -c user.email=test@example.org commit -qm fixture
rev=$(git -C "$work/upstream" rev-parse HEAD)
printf '\n[dependencies]\nmath={git="https://example.org/math.git",rev="%s"}\n' "$rev" >> Cago.toml
cp ../hello/src/main.cpp src/
reject "$cli" build
# Restrict the transport substitution to this fixture process.
mkdir "$work/bin"
export REAL_GIT=$(command -v git)
export FIXTURE="$work/upstream"
cat > "$work/bin/git" <<'SCRIPT'
#!/bin/bash
if [[ "$3" == fetch ]]; then
  export GIT_ALLOW_PROTOCOL=file
  exec "$REAL_GIT" -c "url.file://$FIXTURE.insteadOf=https://example.org/math.git" "$@"
fi
exec "$REAL_GIT" "$@"
SCRIPT
chmod +x "$work/bin/git"
PATH="$work/bin:$PATH" CAGO_OFFLINE=0 "$cli" run
grep "$rev" Cago.lock
"$cli" run --locked
echo '# stale' >> Cago.lock
reject "$cli" check --locked
"$cli" check
echo '// dirty' >> "target/git/math-$rev/include/answer.hpp"
reject "$cli" build --locked

git -C "target/git/math-$rev" restore include/answer.hpp
"$cli" remove math
"$cli" add math --git https://example.org/math.git --rev "$rev"
"$cli" run --locked
echo '// v2' >> "$work/upstream/include/answer.hpp"
git -C "$work/upstream" add .
git -C "$work/upstream" -c user.name=Test -c user.email=test@example.org commit -qm v2
rev2=$(git -C "$work/upstream" rev-parse HEAD)
PATH="$work/bin:$PATH" CAGO_OFFLINE=0 "$cli" update math --rev "$rev2"
grep "$rev2" Cago.lock
"$cli" run --locked
"$cli" remove math
cat > Cago.registry.toml <<INDEX
[math]
latest = "1.0.1"
"1.0.0" = {git="https://example.org/math.git", rev="$rev"}
"1.0.1" = {git="https://example.org/math.git", rev="$rev"}
INDEX
CAGO_REGISTRY="" "$cli" add math --version 1.0.0
grep 'version = "1.0.0"' Cago.lock
CAGO_REGISTRY="" "$cli" update math
grep 'version = "1.0.1"' Cago.lock
"$cli" run --locked
CAGO_OFFLINE=0 "$cli" add scope_exit --version '^1.0.0'
"$cli" remove scope_exit
sha256sum Cago.toml Cago.lock > "$work/expected"
reject "$cli" add math
reject "$cli" update math --version 9.9.9
reject "$cli" update math --path missing
sha256sum -c "$work/expected"
"$cli" remove math
cp -r "$work/upstream" math
"$cli" add math --path math
"$cli" run --locked
reject "$cli" update math --rev "$rev2"

cd "$work"
"$cli" new second
printf '[workspace]\nmembers=["consumer","second"]\n' > Cago.toml
"$cli" build --workspace
test -x consumer/target/debug/consumer
test -x second/target/debug/second
"$cli" check --workspace --locked
echo 'int main(){return 0;}' > second/src/main.cpp
reject "$cli" fmt --workspace --check
"$cli" fmt --workspace
"$cli" fmt --workspace --check
"$cli" verify --workspace --locked
reject "$cli" verify --workspace --workspace
printf '[workspace]\nmembers=["second","second"]\n' > Cago.toml
reject "$cli" build --workspace
printf '[workspace]\nmembers=[".."]\n' > Cago.toml
reject "$cli" build --workspace

cd "$work/consumer"
"$cli" remove math
for v in 0.0.1 0.0.2 0.2.1 0.2.9 0.3.0 1.0.10 1.9.0 1.10.0 2.0.0 3.0.0-rc.1; do
  printf '"%s" = {git="https://example.org/math.git", rev="%s"}\n' "$v" "$rev" >> Cago.registry.toml
done
"$cli" add math --version '^1.0.0'
grep 'version = "1.10.0"' Cago.lock
"$cli" update math
grep 'version = "1.10.0"' Cago.lock
"$cli" update math --version '~1.0.0'
grep 'version = "1.0.10"' Cago.lock
"$cli" update math --version '^0.2.0'
grep 'version = "0.2.9"' Cago.lock
"$cli" update math --version '^0.0.1'
grep 'version = "0.0.1"' Cago.lock
"$cli" update math --version '*'
grep 'version = "2.0.0"' Cago.lock
reject "$cli" update math --version '^3.0.0'
reject "$cli" update math --version '~01.0.0'
"$cli" compdb --locked
grep 'clang++ .*src/main.cpp' compile_commands.json
grep 'math.cpp' compile_commands.json
"$cli" clangd --check=src/main.cpp --compile-commands-dir=.

cd "$work"
"$cli" new guard
cd guard
CAGO_OFFLINE=0 "$cli" add scope_exit --version '^1.0.0'
cat > src/main.cpp <<'CPP'
#include "scope_exit.hpp"

int main() {
  int count = 0;
  {
    cago::ScopeExit guard([&count] { ++count; });
  }
  return count - 1;
}
CPP
"$cli" run --locked
echo '[]' > compile_commands.json
"$cli" build --locked
reject "$cli" compdb --locked
grep -Fx '[]' compile_commands.json
