#pragma once

// The embedded header includes the upstream MIT license. Test projects need no Git access.
static const char *doctest_header =
#include "target/native/doctest.inc"
;

void prepare_kit(const string &kit) {
  const Path dir = "target/testkit/include/cago";
  for (Path p : {Path("target/testkit"), Path("target/testkit/include"), dir})
    require(!fs::is_symlink(p), "test toolkit symlink");
  fs::create_directories(dir);
  auto emit = [&](string file, const string &data) {
    auto dest = dir / file;
    require(!fs::is_symlink(dest), "test header symlink");
    if (!fs::exists(dest) || read_file(dest) != data) write_file(dest, data);
  };
  auto dependency = [&](string repo, string rev) {
    auto dest = Path("target/testkit") / rev;
    require(!fs::is_symlink(dest), "unsafe toolkit checkout");
    checkout("https://github.com/" + repo + ".git", rev, dest);
    return "../../" + rev + "/";
  };
  if (kit == "test" || kit == "mock") {
    emit("doctest.h", doctest_header);
    emit("test.hpp", "#pragma once\n#define DOCTEST_CONFIG_IMPLEMENT_WITH_MAIN\n#include \"doctest.h\"\n");
  }
  if (kit == "mock") {
    auto root = dependency("rollbear/trompeloeil", "eaeb89c1ce9d354b0ba7eb921fd5712cdbd78adf");
    emit("mock.hpp", "#pragma once\n#include \"test.hpp\"\n#include <doctest/trompeloeil.hpp>\n");
    (void)root;
  } else if (kit == "catch") {
    auto root = dependency("catchorg/Catch2", "182c910b4b63ff587a3440e08f84f70497e49a81");
    emit("catch.hpp", "#pragma once\n#define CATCH_CONFIG_MAIN\n#include \"" + root + "single_include/catch2/catch.hpp\"\n");
  } else if (kit == "bench") {
    auto root = dependency("martinus/nanobench", "a5a50c2b33eea2ff1fcb355cacdface43eb42b25");
    emit("bench.hpp", "#pragma once\n#define ANKERL_NANOBENCH_IMPLEMENT\n#include \"" + root +
         "src/include/nanobench.h\"\nvoid benchmark(ankerl::nanobench::Bench&);\n"
         "int main() { ankerl::nanobench::Bench bench; benchmark(bench); }\n");
  } else if (kit == "gtest") {
    emit("gtest.hpp", "#pragma once\n#include <gtest/gtest.h>\n#include <gmock/gmock.h>\n");
  } else if (kit == "property") {
    emit("property.hpp", "#pragma once\n#include <rapidcheck.h>\n"
         "#define CAGO_PROPERTY(name, ...) int main() { return rc::check(name, __VA_ARGS__) ? 0 : 1; }\n");
  }
}
