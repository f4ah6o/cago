# Cago

An experimental Cargo-style CLI for single-executable C and C++ projects on Linux, Apple Silicon macOS and Windows.
On Linux build with `bash build.sh` using MoonBit Native, GCC, Git and libtomlplusplus-dev. The first build fetches the pinned doctest header and its MIT license. Install the single executable
`cago` on PATH. The manifest resolver is linked into the executable. Linux runtime tools include Ninja, Git, bash, curl, flock, tar, xz, sha256sum, `clang-format-18` and `clang-tidy-18`.
See the CI workflow for the Ubuntu setup.

### Apple Silicon

Install Xcode Command Line Tools and MoonBit Native. Run `bash build.sh`.
The build uses Zig C++ with the Apple SDK for the resolver, a pinned
toml++ checkout and the native MoonBit linker. Provide Ninja,
`clang-format-18` and `clang-tidy-18` on PATH. The darwin CI job shows
a Python venv setup for those binaries. Only `setup` and `clangd` also
require `clangd-18`. Coverage and sanitizers use Xcode LLVM by default. If Xcode lacks libFuzzer, install Homebrew LLVM and LLD with `brew install llvm lld`.
macOS requires Apple Silicon for both the host and target.

### Windows x64 and ARM64

Download the matching `cli-x86_64` or `cli-aarch64` artifact from the strict
workflow and extract `cago.exe`. Basic builds, doctest, verify and stdin PBT use Windows PowerShell and
standard Windows utilities. Git dependencies and RapidCheck require git.exe. ZIP recipes require Windows SHA3-256 support (Windows 11 24H2 or newer), tar and curl. Install Ninja, Visual Studio C++ headers and
`clang-format` and `clang-tidy` from LLVM 22 or newer. Keep their unversioned
executable names. The `setup` and `clangd` commands also require `clangd` 22+.
CI uses x64 LLVM tools on both hosts. Cago and the downloaded Zig compiler
use the host architecture. Use a Zig cache path without spaces.

To build the Windows CLI on Linux, install MoonBit Native, Python 3 and Git,
then run `bash windows.sh x86_64` or `bash windows.sh aarch64`. The script
emits C from MoonBit and links the Windows runtime and resolver via Zig.
Find the executable in `target/native/ARCH-windows-gnu/cago.exe`.
LLVM instrumentation profiles are unavailable on Windows.

### First project

1. Run `cago new hello` and `cd hello`, or use `cago init` in an empty directory.
2. Write C++ in src/main.cpp and additional translation units under src.
   Put public headers in include. Select c++17, c++20 or c++23 in Cago.toml.
3. Run `cago fmt` to apply the fixed LLVM style (100 columns).
4. Run `cago check`, then `cago run` or `cago build --release`.
5. Run `cago test`. New packages include tests/example.cpp. Existing standalone tests still work.
   Each test links all src units except those named main. Assertions stay
   enabled for test binaries. An empty test suite fails.

## Tests without a build script

1. Run `cago new hello`, then `cd hello` and `cago test`.
2. Put a file like this in tests/math.cpp. No main, dependency edit or separate test config is needed.

```cpp
#include <cago/test.hpp>

TEST_CASE("addition") { CHECK(1 + 2 == 3); }
```

3. Run `cago verify` for build, tests, and the properties/ and fuzz/ suites if present.
   Mutation testing and benchmarks are separate opt-in commands.

Each test source builds a separate executable. Include a single entry-point
header directly in each C++ source. The CLI embeds doctest 2.4.11.
Use `<cago/mock.hpp>` for doctest plus trompeloeil, `<cago/catch.hpp>`
for Catch2 v2, or `<cago/gtest.hpp>` for GoogleTest and GoogleMock.
Use a framework’s own assertion syntax. Parenthesize relational expressions in Catch2 assertions, e.g. `REQUIRE((a < b))`, to avoid a chained comparison after macro expansion. Raw C/C++ files with their own
main remain supported. Test commands check the selected suite with strict
diagnostics. Ordinary builds check formatting across suites and defer
framework translation units to their suite. Test wrappers and frameworks
are absent from the product link.

| Command | Output or behavior |
| --- | --- |
| `cago test` | Per-executable results in target/reports/results.json and target/reports/junit.xml |
| `cago test --coverage` | LLVM source coverage in target/reports/coverage.txt and coverage.lcov |
| `cago test --sanitize` | AddressSanitizer and UndefinedBehaviorSanitizer with recovery disabled |
| `cago bench --release` | nanobench executables in benches/ |
| `cago pbt --rapidcheck --seed 7 --cases 100` | RapidCheck properties in properties/ |
| `cago fuzz --libfuzzer --seed 7 --cases 1000` | libFuzzer callback in fuzz/ with sanitizers and persistent inputs in target/libfuzzer/ |

For a benchmark, put this in benches/run.cpp.

```cpp
#include <cago/bench.hpp>

void benchmark(ankerl::nanobench::Bench &bench) {
  bench.run("integer", [] { ankerl::nanobench::doNotOptimizeAway(42); });
}
```

For RapidCheck, put this in properties/check.cpp.

```cpp
#include <cago/property.hpp>

CAGO_PROPERTY("identity", [](int x) { RC_ASSERT(x + 0 == x); })
```

Use the standard LLVMFuzzerTestOneInput signature for a libFuzzer harness.
Cago recognizes the property header and the libFuzzer callback automatically. Use a single backend per suite. The default stdin-based runners remain available.
Optional frameworks are fetched at pinned Git commits. Cago builds GoogleTest, GoogleMock and RapidCheck with zig c++ and caches the objects in the suite directory.
Only libFuzzer, coverage and sanitizer profiles use host Clang. On macOS, Cago uses the active Xcode toolchain. Set `CAGO_LLVM_BIN` to an absolute directory without spaces containing clang, clang++, llvm-profdata and llvm-cov with matching compiler-rt runtimes on Linux or macOS. This skips APT and works offline. On Ubuntu 24.04 without that variable, Cago downloads LLVM 18 packages into target/testkit outside Cago.lock. Set CAGO_OFFLINE=1 after provisioning. The default compiler
for ordinary builds remains Zig. Only run trusted projects.

## Quality policy

Every build, run and test requires a clean `fmt --check`, clang-tidy
and compilation checks. No skip option. Missing tools fail the command.
Formatting never rewrites files during a build. Lint treats diagnostics
as errors, including analyzer, bugprone, performance and use-nullptr
checks. Compiler flags include -Werror, -Wconversion and -Wshadow.

The checks scan src, include, tests and examples, including headers
(which must be self-contained). Inline suppression markers are rejected
by a conservative text scan, even in strings. Only use trusted sources.
clang-tidy uses host headers, which can differ from Zig's libc++.

Run `bash smoke.sh` from the repository root to exercise the CLI.

## Local libraries

Add a table to Cago.toml. The directory must have its own Cago.toml,
a matching package name and the same edition. Put library sources under
src (no main) and public headers under include. Paths are relative to
each declaring manifest. Only use trusted trees. Dependencies must stay within the project. Formatting includes
these local dependencies.

```toml
[dependencies]
math = { path = "vendor/math" }
```

MoonBit Native owns the CLI, quality gates, Ninja graph and test execution.
The linked C++17 resolver uses toml++ for manifest parsing, resolution and project scaffolding.
Ninja uses compiler depfiles and timestamps. Lint and format checks still
run on every invocation. Keep one build per profile at a time. Use simple
ASCII paths without spaces. Registry lookups use local or bundled metadata.

## Zig

Cago selects Zig 0.14.1 from PATH or downloads the official Linux or Windows x86_64
or aarch64 archive, or the Apple Silicon macOS archive on first compilation. SHA-256 is pinned in zig.sh from
https://ziglang.org/download/index.json and checked before extraction to
the user cache. Set CAGO_OFFLINE=1 to prohibit downloads. Outside Ubuntu 24.04, install Ninja and the LLVM tools for your host first.

## Git and lockfiles

In [dependencies], use `math = { git = "https://example.org/math.git", rev = "<full-40-hex-commit>" }`
with a real repository and commit. Each library follows the same layout as a
local library. Git sources are cached under target/git. Formatting skips
writing them. Builds still enforce style and lint on those sources. Dirty
checkouts fail verification. CAGO_OFFLINE=1 prevents fetching missing clones.

Commit Cago.lock. It records dependency edges, paths, URLs and revisions.
Local path contents are mutable. Use `cago build --locked` to reject a missing
or changed lock. Without --locked, resolving the graph refreshes the file.
The resolver may contact Git before comparing the lock. Use offline mode
when network access must be disabled.

## Cross compilation

Run `cago build --release --target aarch64-linux-musl`. Artifacts go in
target/TRIPLE/PROFILE. Also accepted are x86_64-linux-musl, aarch64-linux-gnu
plus x86_64-windows-gnu, aarch64-windows-gnu and aarch64-macos.
Lint uses host headers. Use `cago test --no-run --target aarch64-macos` or
`cago pbt --no-run --target x86_64-windows-gnu` to build test binaries for
another machine. Cago prints their paths and skips execution. Run them on
the destination OS. Host CI covers Linux, Apple Silicon macOS and Windows. Cross builds
exclude host instrumentation.

## Editing dependencies

Run these commands from a package directory. A successful edit resolves the
proposed graph before regenerating Cago.toml and Cago.lock. The TOML writer
normalizes layout and drops comments. Keep files in version control.
Do not run concurrent writers. Each file is renamed separately.

```sh
cago add math --path vendor/math
cago remove math
cago add math --git https://example.org/math.git --rev "$COMMIT"
cago update math --rev "$OTHER_COMMIT"
```

### Local registry

Set CAGO_REGISTRY to a trusted TOML index file or create Cago.registry.toml
in the package directory. Replace the illustrative URL and SHA below with a
real Git repository containing a matching Cago package and an existing commit.

```toml
[math]
latest = "1.0.0"
"1.0.0" = { git = "https://example.org/math.git", rev = "0123456789abcdef0123456789abcdef01234567" }
```

Use `cago add math` for the designated latest release or
`cago add math --version 1.0.0` for an exact version. Run `cago update math`
to re-read latest. Both files pin the version, URL and commit. Builds need
no registry access. Publishing and hosted registry services
are not implemented.

## Workspaces

Use a virtual Cago.toml at the root of several independent packages.

```toml
[workspace]
members = ["client", "server"]
```

Run `cago build --workspace`, `cago check --workspace --locked`,
`cago test --workspace`, `cago lint --workspace` or
`cago fmt --workspace --check`. Members are visited in order and the
first failing command stops the run. Each member keeps its own target
directory, lockfile and dependency boundary. Run dependency edits from
the member directory. Duplicate or out-of-root members are rejected.

## Public catalog and version selection

The [public index](registry/index.toml) is bundled at build time. An explicit
CAGO_REGISTRY file takes precedence over a project Cago.registry.toml, which
in turn replaces the bundled index. Copy a newer trusted index to use it
without rebuilding. Package contents come from HTTPS Git at a pinned commit.
The optional subdir field selects a package within that checkout.

```sh
cago new demo
cd demo
cago add scope_exit --version '^1.0.0'
cago build --locked
```

Include `scope_exit.hpp` and construct `cago::ScopeExit guard([] { /* cleanup */ });`
with a nonthrowing callback. Call `guard.release()` to cancel cleanup.

For stable X.Y.Z releases, caret selects the highest compatible version
with the same leftmost nonzero component (including its prefix). For
example, ^0.2.1 stops before 0.3.0 and ^0.0.1 permits only 0.0.1.
Tilde stays in the same major and minor. A quoted '*' selects the highest
stable version. Update retains these ranges. A bare exact selection pins
the current resolution but a subsequent explicit update uses latest.
Pre-release and build metadata are excluded. Resolution is per direct
dependency. Conflicting transitive sources fail instead of backtracking.

## Tools and editor support

Run `cago setup` to prefetch Zig and check LLVM (22+ on Windows, 18 elsewhere), clangd and Ninja.
On Ubuntu 24.04, missing tools trigger an APT download into the user cache.
Cago uses the system package lists and extracts debs without sudo. Refresh
the package lists if stale. Git, Bash, curl, flock, tar, xz and coreutils
are host prerequisites. Set CAGO_OFFLINE=1 for cache-only operation.

Run `cago compdb` to refresh compile_commands.json without compiling or
linking. Native builds also refresh it. Cross builds write a separate
database beside build.ninja under target/TRIPLE/PROFILE/.objects.
The database substitutes clang or clang++ for Zig's two-token driver, retaining
flags and project includes. System headers may differ from Zig libc++.
Configure the editor's language server command as `cago clangd`.
To verify, run `cago clangd --check=src/main.cpp --compile-commands-dir=.`.
Cago preserves a pre-existing or manually edited root database. Move it aside before requesting a new database with cago compdb.

## Header-only packages

The bundled recipes fetch upstream Git commits unchanged. Run these from
a C++20 package using the bundled index.

| Command | Version | Include |
| --- | --- | --- |
| `cago add fmt` | 11.1.4 | `<fmt/format.h>` |
| `cago add spdlog` | 1.15.1 | `<spdlog/spdlog.h>` |
| `cago add nlohmann_json` | 3.11.3 | `<nlohmann/json.hpp>` |
| `cago add doctest` | 2.4.11 | `<doctest/doctest.h>` |

For example, after adding fmt, spdlog and nlohmann_json, put this in src/main.cpp:

```cpp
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
```

Run `cago fmt` and `cago run --locked`. With doctest installed, define
DOCTEST_CONFIG_IMPLEMENT_WITH_MAIN before including the header in each
standalone test file under tests/. Use `cago test` to run them.

For another header-only package, specify a Git commit and a single include
root. The upstream project needs no Cago.toml. For example:

```sh
cago add fmt --git https://github.com/fmtlib/fmt.git \
  --rev 123913715afeb8a437e6388b4473fcc4753e1c9a --headers include
```

Registry releases can set `headers = "include"` or `headers = "."` instead
of subdir. Only trusted, pinned Git trees are supported. Header roots are
recorded in the lockfile and passed via -isystem to Zig, clang-tidy and the
editor. These external headers are never reformatted. Project code retains
all quality checks. No upstream build scripts run. Header-only recipes support
one header directory and no compiled source files. Cago defines FMT_HEADER_ONLY
for the fmt recipe and selects SPDLOG_FMT_EXTERNAL when both packages are
present. Otherwise spdlog uses its bundled fmt. Run `bash recipes.sh` for
the upstream integration suite.

## Compiled C libraries

Use the bundled index to install these packages. Each has one supported
version. Add libpng alone to bring in zlib. Adding the same zlib directly
does not create a second archive.

| Package | Version | Static archive | Source |
| --- | --- | --- | --- |
| zlib | 1.3.1 | libz.a | madler/zlib |
| libpng | 1.6.54 | libpng.a | pnggroup/libpng |
| sqlite | 3.55.0 | libsqlite3.a | SQLite amalgamation |

```sh
cago new image
cd image
cago add libpng
cago add sqlite
cago build --locked
```

Use `#include <png.h>`, `#include <zlib.h>` and `#include <sqlite3.h>`.
Replace src/main.cpp with src/main.c for a C entry point. The edition
field still selects the C++ dialect. Cago compiles project .c files as
C17 with Zig cc and enforces the same warning policy as for C++. Standalone .h files are checked as C in C-only projects and as C++ in mixed projects. Mixed projects use C linkage declarations
for symbols shared across languages.

The resolver records the libpng-to-zlib edge, Git pins and SQLite SHA3-256
in Cago.lock. OpenSSL, unzip and cmp are required for the SQLite recipe.
SQLite extension loading is disabled. Cago verifies the cached archive
and compares extracted files with it before reuse. Git recipes compile
selected upstream sources with GNU C17 flags and no upstream build scripts.
The prebuilt libpng config is copied outside the checkout. The static
archives are built by Zig ar per profile and target; system runtime
libraries may still be dynamic. The bundled recipes can be extended through a local TOML index.
Linux native integration is covered by `bash static.sh`.

## Adding compiled libraries without rebuilding Cago

Put a release and a recipe in Cago.registry.toml, or set CAGO_REGISTRY
to an index with both. Keep the index available for builds and updates.
For example, this index compiles just the CRC implementation from zlib.

```toml
[crc]
latest = "1.3.1"
"1.3.1" = { recipe = "crc", git = "https://github.com/madler/zlib.git", rev = "51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf" }

[recipes.crc]
output = "libcrc"
sources = ["crc32.c"]
include = "."
unix_defines = ["HAVE_UNISTD_H"]
```

Run `cago add crc`. The output is libcrc.a. A recipe accepts one include
directory, relative C sources, defines, unix_defines, dependencies by
name, and an optional copy_header/header_name pair. ZIP recipes use
archive and sha3 in the release and zip_root and zip_files in the recipe.
See registry/index.toml. Paths must remain inside the source tree.
No command hooks or free-form compiler options are accepted. The
resolver rejects cycles and archive name collisions. One recipe applies
to all releases of a package. Child packages use the index's latest pin.
Commit the index alongside the lockfile. The new lock format records
build settings. Refresh older compiled-package locks once with `cago check`.

## Built-in test tools

Each .c or .cpp file in properties/ or fuzz/ is a standalone executable.
It links the same package sources as tests/ except src/main.*. All three
suites participate in format and lint checks. The extended runners are
opt-in. They execute trusted programs locally.
The timeout is per input or test process (default 2 seconds, maximum 60).
Exit 0 means success. Reserve exits 124–127 and 137 for runner failures
and timeouts. Build time is outside that limit.

### Property-based tests

For example, save the following as properties/square.c. It checks a
property of a result for each signed 32-bit integer on standard input.

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
  char input[64];
  if (fgets(input, 64, stdin) == NULL) {
    return 2;
  }
  const long long n = strtoll(input, NULL, 10);
  return n * n >= 0 ? 0 : 1;
}
```

Run `cago fmt` and `cago pbt --seed 13 --cases 100`. The runner tries
zero, ±1 and both signed limits before seeded random values. It shrinks
toward zero and saves both inputs on failure. For example,
`cago pbt --replay target/pbt/test0-13-3.input` replays a saved input
against all properties. The default seed is 1 and default count is 100.

### Byte fuzzing

Run `cago fuzz --cases 1000 --seed 7`. Each harness reads raw stdin until
EOF and returns nonzero on an invariant violation. Handle malformed data
as normal input. Optional corpus/ holds up to 256 seed files of at most
4096 bytes. The runner tries them in sorted order before seeded insertions,
deletions and bit flips. Without seeds it starts with empty input.
This is bounded black-box testing with no coverage feedback. Use the
printed `cago fuzz --replay FILE` command to repeat a failure. Both
generators allow 1–10000 cases per executable, shrink for up to 64 attempts
using the same exit status, and keep the original as FILE.original.
A reduced input is a candidate reproducer, not a guarantee of minimality.

### Mutation testing

Run `cago mutate --limit 32`. The runner first requires a green ordinary
test suite. It builds one change at a time in scratch directories under
target/ and runs the tests against that build. Operators are ==, !=,
<=, >=, && and || in project src/ translation units except main.
This is a lexical pass, so it can produce invalid or equivalent mutants.
The default cap is 32, maximum 1000. See target/mutation.txt for source
locations, outcomes and the percentage killed among killed plus survived.
A survivor, timeout, invalid build, missing candidate or failing baseline
returns nonzero. No source file is edited. Run `bash quality.sh` for the
integration checks.
