# Cago

An experimental Cargo-style CLI for single-executable C++ projects on Linux.
Python 3.11+ drives Zig 0.14.1 and LLVM 18. Install the executable
`cago` on PATH alongside `zig`, `clang-format-18` and `clang-tidy-18`.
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
This bootstrap supports no dependency resolution, cross targets, C units
or incremental build graph yet. Unknown manifest fields fail explicitly.
