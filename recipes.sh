#!/usr/bin/env bash
set -euo pipefail
cli="$PWD/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
"$cli" new example
cd example
"$cli" add spdlog --version '^1.15.0'
cat > src/main.cpp <<'CPP'
#include <spdlog/spdlog.h>

int main() { spdlog::info("standalone {}", 42); }
CPP
"$cli" run --locked | grep 'standalone 42'
"$cli" add fmt --version '^11.0.0'
"$cli" add nlohmann_json
"$cli" add doctest
export CAGO_OFFLINE=1
cat > src/main.cpp <<'CPP'
#include <fmt/format.h>
#include <nlohmann/json.hpp>
#include <spdlog/spdlog.h>

int main() {
  const auto data = nlohmann::json::parse(R"({"answer":42})");
  const auto message = fmt::format("answer={}", data.at("answer").get<int>());
  spdlog::info("{}", message);
  return message == "answer=42" ? 0 : 1;
}
CPP
"$cli" fmt
"$cli" run --locked | grep 'answer=42'
grep -q -- '-DFMT_HEADER_ONLY' compile_commands.json
grep -q -- '-DSPDLOG_FMT_EXTERNAL' compile_commands.json
mkdir tests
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
sed -i 's|headers = "include"|headers = "../escape"|g' Cago.toml
if "$cli" check; then exit 1; fi
