# Cago

An experimental Cargo-style CLI for single-executable C++ projects on Linux.
Build with `bash build.sh` using MoonBit Native and a C compiler. Install the resulting executable
`cago` on PATH alongside Ninja, Python 3.11+, bash, curl, flock, tar, xz, sha256sum, `clang-format-18` and `clang-tidy-18`.
See the CI workflow for the Ubuntu setup.

1. Run `cago new hello` and `cd hello`, or use `cago init` in an empty directory.
2. Write C++ in src/main.cpp and additional translation units under src.
   Put public headers in include. Select c++17, c++20 or c++23 in Cago.toml.
3. Run `cago fmt` to apply the fixed LLVM style (100 columns).
4. Run `cago check`, then `cago run` or `cago build --release`.
5. Add standalone test programs under tests and run `cago test`.
   Each test links all src units except those named main. Assertions stay
   enabled for test binaries. An empty test suite fails.

## Quality policy

Every build, run and test requires a clean `fmt --check`, clang-tidy
and Zig compilation checks. No skip option. Missing tools fail the command.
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
Embedded Python handles TOML, file discovery and project scaffolding.
Ninja uses compiler depfiles and timestamps. Lint and format checks still
run on every invocation. Keep one build per profile at a time. Use simple
ASCII paths without spaces. No registry, Git resolution or cross targets yet.

## Zig

Cago selects Zig 0.14.1 from PATH or downloads the official Linux x86_64
or aarch64 archive on first compilation. SHA-256 is pinned in zig.sh from
https://ziglang.org/download/index.json and checked before extraction to
the user cache. Set CAGO_OFFLINE=1 to prohibit downloads. LLVM and Ninja
must already be installed.
