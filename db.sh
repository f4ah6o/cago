set -euo pipefail
if [[ $(uname) == Darwin ]]; then sha256sum() { shasum -a 256 "$@"; }; fi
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
"$ninja" -f "$1" -t compdb compile c_compile vendor | sed -E 's@("command": *")[^ "]+ c[+][+] @\1clang++ @' | sed -E 's@("command": *")[^ "]+ cc @\1clang @' > "$tmp"
dest="$dir/compile_commands.json"
stamp=target/.cago-compdb-sha256
if [[ $dir == . ]]; then
    if [[ -L $dest ]] || { [[ -e $dest ]] && ! { [[ -f $dest && -f $stamp ]] && [[ $(sha256sum < "$dest") == "$(cat "$stamp")" ]]; }; }; then
        echo "cago: preserving unmanaged compile_commands.json" >&2
        [[ $5 != compdb ]] && exit 0
        exit 1
    fi
    mark=$(mktemp target/.dbstamp.XXXXXX)
    sha256sum < "$tmp" > "$mark"
    [[ ! -d "$stamp" ]] || exit 1
    mv "$mark" "$stamp"
fi
[[ ! -d "$dest" ]] || exit 1
mv "$tmp" "$dest"
