set -euo pipefail
ninja=ninja
if [[ -n ${CAGO_PRIVATE_TOOLS:-} ]]; then
    ninja="$CAGO_PRIVATE_TOOLS/usr/bin/ninja"
    export LD_LIBRARY_PATH="$CAGO_PRIVATE_TOOLS/usr/lib/$(uname -m)-linux-gnu"
fi
dir=$3
if [[ -z $4 ]]; then dir=.; fi
tmp=$(mktemp "$dir/.compile_commands.XXXXXX")
trap 'rm -f "$tmp"' EXIT
# clangd expects a single driver token; Zig's c++ subcommand is otherwise an input file.
"$ninja" -f "$1" -t compdb compile | sed -E 's@("command": *")[^ "]+ c[+][+] @\1clang++ @' > "$tmp"
mv -T "$tmp" "$dir/compile_commands.json"
