#!/usr/bin/env bash
set -euo pipefail
cli="$PWD/cago"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
"$cli" new demo
cd demo
case "$1" in
unit)
  "$cli" test
  grep -q '"exit":0' target/reports/results.json
  grep -q 'failures="0"' target/reports/junit.xml
  "$cli" verify --locked
  if grep -q 'testkit' target/debug/.objects/build.ninja; then exit 1; fi
  sed -i 's/== 3/== 4/' tests/example.cpp
  if "$cli" test; then exit 1; fi
  grep -q 'failures="1"' target/reports/junit.xml
  sed -i 's/== 4/== 3/' tests/example.cpp
  "$cli" test --coverage
  grep -q 'tests/example.cpp' target/reports/coverage.lcov
  "$cli" test --sanitize
  grep -q -- "-fsanitize=address,undefined" target/debug/.tests-sanitize/build.ninja
  ;;
cpp)
  cat > tests/example.cpp <<'CPP'
#include <cago/mock.hpp>
struct Mock {
  MAKE_MOCK0(value, int());
};
TEST_CASE("mock") {
  Mock m;
  REQUIRE_CALL(m, value()).RETURN(42);
  CHECK(m.value() == 42);
}
CPP
  echo '#include <cago/catch.hpp>' > tests/catch.cpp
  echo 'TEST_CASE("catch") { REQUIRE((1 < 2)); }' >> tests/catch.cpp
  "$cli" fmt
  "$cli" test
  mkdir benches
  cat > benches/run.cpp <<'CPP'
#include <cago/bench.hpp>
void benchmark(ankerl::nanobench::Bench &bench) {
  bench.run("integer", [] { ankerl::nanobench::doNotOptimizeAway(42); });
}
CPP
  "$cli" fmt
  "$cli" bench --release | tee "$work/out"
  grep integer "$work/out"
  ;;
advanced)
  cat > tests/example.cpp <<'CPP'
#include <cago/gtest.hpp>
TEST(Math, Sum) { EXPECT_EQ(1 + 2, 3); }
CPP
  "$cli" fmt
  "$cli" test
  mkdir properties
  cat > properties/check.cpp <<'CPP'
#include <cago/property.hpp>
CAGO_PROPERTY("identity", [](int x) { RC_ASSERT(x + 0 == x); })
CPP
  "$cli" fmt
  "$cli" pbt --seed 7 --cases 12
  mkdir fuzz
  cat > fuzz/input.cpp <<'CPP'
#include <cstddef>
#include <cstdint>
extern "C" int LLVMFuzzerTestOneInput(const std::uint8_t *data, std::size_t size) {
  if (size > 0 && data[0] == 1) {
    return 0;
  }
  return 0;
}
CPP
  "$cli" fmt
  "$cli" fuzz --seed 7 --cases 20
  ;;
esac
