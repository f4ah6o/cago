#pragma once

// The embedded header includes the upstream MIT license. Test projects need no Git access.
static const char *doctest_header =
#include "target/native/doctest.inc"
;

void prepare_kit(const string &kit, ostream &rows) {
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
    dependency("rollbear/trompeloeil", "eaeb89c1ce9d354b0ba7eb921fd5712cdbd78adf");
    emit("mock.hpp", "#pragma once\n#include \"test.hpp\"\n#include <doctest/trompeloeil.hpp>\n");
  } else if (kit == "catch") {
    auto root = dependency("catchorg/Catch2", "182c910b4b63ff587a3440e08f84f70497e49a81");
    emit("catch.hpp", "#pragma once\n#define CATCH_CONFIG_MAIN\n#include \"" + root + "single_include/catch2/catch.hpp\"\n");
  } else if (kit == "bench") {
    auto root = dependency("martinus/nanobench", "a5a50c2b33eea2ff1fcb355cacdface43eb42b25");
    emit("bench.hpp", "#pragma once\n#define ANKERL_NANOBENCH_IMPLEMENT\n#include \"" + root +
         "src/include/nanobench.h\"\nvoid benchmark(ankerl::nanobench::Bench&);\n"
         "int main() { ankerl::nanobench::Bench bench; benchmark(bench); }\n");
  } else if (kit == "gtest") {
    const string rev = "b514bdc898e2951020cbdca1304b75f5950d1f59";
    dependency("google/googletest", rev);
    const string root = "target/testkit/" + rev + "/";
    for (string sub : {"googletest", "googlemock"}) {
      rows << "kitinclude " << root << sub << "/include\n";
      rows << "kitroot " << root << sub << "\n";
    }
    for (string file : {"googletest/src/gtest-all.cc", "googlemock/src/gmock-all.cc",
                        "googletest/src/gtest_main.cc"})
      rows << "kitsrc " << root << file << "\n";
    emit("gtest.hpp", "#pragma once\n#include <gtest/gtest.h>\n#include <gmock/gmock.h>\n");
  } else if (kit == "property") {
    const string rev = "2c3c4365aca21ef4e612768fdc95b1ce8b39a651";
    dependency("emil-e/rapidcheck", rev);
    const string root = "target/testkit/" + rev + "/";
    rows << "kitinclude " << root << "include\n";
    set<string> sources;
    for (auto &entry : fs::recursive_directory_iterator(root + "src")) {
      require(!entry.is_symlink(), "unsafe RapidCheck source");
      if (entry.is_regular_file() && entry.path().extension() == ".cpp") {
        auto path = entry.path().generic_string();
        require(regex_match(path, regex("[A-Za-z0-9_./-]+")), "unsupported toolkit path");
        sources.insert(path);
      }
    }
    require(!sources.empty(), "missing RapidCheck sources");
    for (auto &path : sources) rows << "kitsrc " << path << "\n";
    emit("property.hpp", "#pragma once\n#include <rapidcheck.h>\n"
         "#define CAGO_PROPERTY(name, ...) int main() try { return rc::check(name, __VA_ARGS__) ? 0 : 1; } catch (...) { return 1; }\n");
  }
}
