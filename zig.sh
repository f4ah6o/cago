set -eu
version=0.14.1
if command -v zig >/dev/null && [ "$(zig version)" = "$version" ]; then
    command -v zig
    exit 0
fi
case "$(uname -sm)" in
    'Linux x86_64') arch=x86_64; sum=24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c ;;
    'Linux aarch64') arch=aarch64; sum=f7a654acc967864f7a050ddacfaa778c7504a0eca8d2b678839c21eea47c992b ;;
    *) echo "install Zig $version manually" >&2; exit 1 ;;
esac
base=${XDG_CACHE_HOME:-"$HOME/.cache"}/cago
name=zig-$arch-linux-$version
mkdir -p "$base"
exec 9>"$base/.lock"
flock 9
if [ ! -x "$base/$name/zig" ]; then
    [ "${CAGO_OFFLINE:-0}" != 1 ] || { echo "Zig unavailable offline" >&2; exit 1; }
    temp=$(mktemp -d "$base/.tmp.XXXXXX")
    trap 'rm -rf "$temp"' EXIT
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 "https://ziglang.org/download/$version/$name.tar.xz" -o "$temp/pkg"
    printf '%s  %s\n' "$sum" "$temp/pkg" | sha256sum -c - >&2
    tar -xJf "$temp/pkg" -C "$temp"
    mv -T "$temp/$name" "$base/$name"
fi
[ "$("$base/$name/zig" version)" = "$version" ]
echo "$base/$name/zig"
