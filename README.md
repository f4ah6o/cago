# Cago

An experimental Cargo-style CLI for single-executable C++ projects on Linux.
Build with `bash build.sh` using MoonBit Native, GCC and libtomlplusplus-dev. Install the single executable
`cago` on PATH. The manifest resolver is linked into the executable. Runtime tools include Ninja, Git, bash, curl, flock, tar, xz, sha256sum, `clang-format-18` and `clang-tidy-18`.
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
The linked C++17 resolver uses toml++ for manifest parsing, resolution and project scaffolding.
Ninja uses compiler depfiles and timestamps. Lint and format checks still
run on every invocation. Keep one build per profile at a time. Use simple
ASCII paths without spaces. Registry lookups are local.

## Zig

Cago selects Zig 0.14.1 from PATH or downloads the official Linux x86_64
or aarch64 archive on first compilation. SHA-256 is pinned in zig.sh from
https://ziglang.org/download/index.json and checked before extraction to
the user cache. Set CAGO_OFFLINE=1 to prohibit downloads. LLVM and Ninja
must already be installed.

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
and x86_64-windows-gnu. Only the AArch64 musl artifact is inspected in CI.
Lint uses host headers. Cross compilation is build-only. Run and test use
the native host.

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
no registry access. Version ranges, publishing and hosted registry services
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
