#!/usr/bin/env bash
set -euo pipefail
cli="$PWD/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
"$cli" new example
cd example
rm tests/example.cpp
"$cli" add spdlog --version '^1.15.0'
cat > src/main.cpp <<'CPP'
#include <spdlog/spdlog.h>

int main() { spdlog::info("standalone {}", 42); }
CPP
"$cli" run --locked | tee "$work/standalone.log"
grep 'standalone 42' "$work/standalone.log"
"$cli" add fmt --version '^11.0.0'
"$cli" add nlohmann_json
"$cli" add doctest
export CAGO_OFFLINE=1
cat > src/main.cpp <<'CPP'
#include <fmt/format.h>
#include <nlohmann/json.hpp>
#include <spdlog/spdlog.h>

int main() {
  try {
    const auto data = nlohmann::json::parse(R"({"answer":42})");
    const auto message = fmt::format("answer={}", data.at("answer").get<int>());
    spdlog::info("{}", message);
    return message == "answer=42" ? 0 : 1;
  } catch (...) {
    return 1;
  }
}
CPP
"$cli" fmt
"$cli" run --locked | tee "$work/combined.log"
grep 'answer=42' "$work/combined.log"
grep -q -- '-DFMT_HEADER_ONLY' compile_commands.json
grep -q -- '-DSPDLOG_FMT_EXTERNAL' compile_commands.json
mkdir -p tests
cat > tests/sum.cpp <<'CPP'
#define DOCTEST_CONFIG_IMPLEMENT_WITH_MAIN
#include <doctest/doctest.h>

TEST_CASE("sum") { CHECK(20 + 22 == 42); }
CPP
"$cli" fmt
"$cli" test --locked
"$cli" clangd --check=src/main.cpp --compile-commands-dir=.
for dep in target/git/*; do
  test -z "$(git -C "$dep" status --porcelain --ignored)"
done
echo 'int main(){return 0;}' > src/main.cpp
if "$cli" build --locked; then exit 1; fi
echo 'int main() { int unused; }' > src/main.cpp
"$cli" fmt
if "$cli" lint --locked; then exit 1; fi
"$cli" remove fmt
url=https://github.com/fmtlib/fmt.git
rev=123913715afeb8a437e6388b4473fcc4753e1c9a
sha256sum Cago.toml Cago.lock > "$work/checksums"
reject_add() {
    if "$cli" add fmt --git "$url" --rev "$rev" --headers "$1"; then exit 1; fi
    sha256sum -c "$work/checksums"
}
reject_add ../escape
reject_add /tmp
reject_add missing
reject_add 'include -Wno-error'
"$cli" add fmt --git "$url" --rev "$rev" --headers include
grep -F 'headers = "include"' Cago.lock
