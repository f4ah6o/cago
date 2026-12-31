set -eu
version=0.14.1
if command -v zig >/dev/null && [ "$(zig version)" = "$version" ]; then
    if command -v cygpath >/dev/null; then cygpath -m "$(command -v zig)"; else command -v zig; fi
    exit 0
fi
os=linux
suffix=tar.xz
case "$(uname -sm)" in
    MINGW*|MSYS*)
        os=windows
        case ${CAGO_WINDOWS_ARCH:-${PROCESSOR_ARCHITEW6432:-${PROCESSOR_ARCHITECTURE:-}}} in
          ARM64) arch=aarch64; sum=b5aac0ccc40dd91e8311b1f257717d8e3903b5fefb8f659de6d65a840ad1d0e7 ;;
          AMD64) arch=x86_64; sum=554f5378228923ffd558eac35e21af020c73789d87afeabf4bfd16f2e6feed2c ;;
          *) echo 'unsupported Windows architecture' >&2; exit 1 ;;
        esac ;;
    "Darwin arm64") os=macos; arch=aarch64; sum=39f3dc5e79c22088ce878edc821dedb4ca5a1cd9f5ef915e9b3cc3053e8faefa ;;
    'Linux x86_64') arch=x86_64; sum=24aeeec8af16c381934a6cd7d95c807a8cb2cf7df9fa40d359aa884195c4716c ;;
    'Linux aarch64') arch=aarch64; sum=f7a654acc967864f7a050ddacfaa778c7504a0eca8d2b678839c21eea47c992b ;;
    *) echo "install Zig $version manually" >&2; exit 1 ;;
esac
base=${XDG_CACHE_HOME:-"$HOME/.cache"}/cago
name=zig-$arch-$os-$version
mkdir -p "$base"
if [ "$os" = windows ]; then
    suffix=zip
elif [ "$os" = macos ]; then
    sha256sum() { shasum -a 256 "$@"; }
else
    exec 9>"$base/.lock"
    flock 9
fi
exe=$base/$name/zig
if [ "$os" = windows ]; then exe=$exe.exe; fi
if [ ! -x "$exe" ]; then
    [ "${CAGO_OFFLINE:-0}" != 1 ] || { echo "Zig unavailable offline" >&2; exit 1; }
    temp=$(mktemp -d "$base/.tmp.XXXXXX")
    trap 'rm -rf "$temp"' EXIT
    curl -q --proto '=https' --proto-redir '=https' -fsSL --retry 2 "https://ziglang.org/download/$version/$name.$suffix" -o "$temp/pkg"
    printf '%s  %s\n' "$sum" "$temp/pkg" | sha256sum -c - >&2
    if [ "$os" = windows ]; then
        "$(cygpath -u "$SYSTEMROOT")/System32/tar.exe" -xf "$temp/pkg" -C "$temp"
    else
        tar -xJf "$temp/pkg" -C "$temp"
    fi
    if [ "$os" != linux ]; then
        mv -n "$temp/$name" "$base/"
    else
        mv -T "$temp/$name" "$base/$name"
    fi
fi
[ "$("$exe" version)" = "$version" ]
if [ "$os" = windows ]; then cygpath -m "$exe"; else echo "$exe"; fi
