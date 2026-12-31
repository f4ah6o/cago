#!/usr/bin/env bash
set -euo pipefail
case ${1:-} in
  x86_64|aarch64) target=$1-windows-gnu ;;
  *) echo "usage: bash windows.sh x86_64|aarch64" >&2; exit 1 ;;
esac
moon_home=${MOON_HOME:-$HOME/.moon}
zig=$(bash zig.sh)
dir=target/native/$target
mkdir -p "$dir" _build/native/release/build/native
bash build.sh --headers
# Moon's native C backend emits the program before the host-specific link.
moon build --target native --release --dry-run > "$dir/plan"
python3 - "$moon_home" "$dir/plan" <<'PY'
import shlex, subprocess, sys
commands = [shlex.split(line) for line in open(sys.argv[2]) if line.startswith("moonc ")]
if not commands or commands[-1][1] != "link-core":
    sys.exit("expected MoonBit native C plan")
for args in commands:
    if "-all-pkgs" in args:
        i = args.index("-all-pkgs")
        del args[i:i+2]
    subprocess.run([s.replace("$MOON_HOME", sys.argv[1]) for s in args], check=True)
PY
flags=(-target "$target" -O1 -fwrapv -fno-strict-aliasing -DMOONBIT_ALLOCATOR=MOONBIT_ALLOCATOR_SYSTEM -I"$moon_home/include")
objects=()
for source in _build/native/release/build/native/native.c native/process.c "$moon_home"/lib/runtime/{env,runtime,utf,backtrace}.c; do
  obj="$dir/${source##*/}.o"
  "$zig" cc "${flags[@]}" -c "$source" -o "$obj"
  objects+=("$obj")
done
"$zig" c++ -target "$target" -std=c++17 -O1 -Wall -Wextra -Werror -isystem target/native/toml/include manifest.cpp "${objects[@]}" -lbcrypt -o "$dir/cago.exe"
