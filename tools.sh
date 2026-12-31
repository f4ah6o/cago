set -euo pipefail
case $(uname) in
  MINGW*|MSYS*)
    tools=(clang-format clang-tidy)
    if [[ ${1:-} == setup ]]; then tools+=(clangd); fi
    for tool in "${tools[@]}"; do
      version=$("$tool" --version) || exit 1
      if [[ ! $version =~ version[[:space:]]+([0-9]+) ]] || (( BASH_REMATCH[1] < 22 )); then
        echo "Cago requires $tool 22 or later on Windows" >&2
        exit 1
      fi
    done
    command -v ninja >/dev/null || { echo 'Cago requires Ninja' >&2; exit 1; }
    exit 0 ;;
esac
base=${XDG_CACHE_HOME:-"$HOME/.cache"}/cago
root=$base/llvm18-$(uname -m)
tools=(clang-format-18 clang-tidy-18 ninja)
if [[ ${1:-} == setup ]]; then tools+=(clangd-18); fi
ready() {
    for tool in "${tools[@]}"; do
        command -v "$tool" >/dev/null || return 1
    done
}
if ready && [[ ${CAGO_FORCE_TOOLS:-0} != 1 ]]; then exit 0; fi
if [[ $(uname) != Linux ]]; then
    echo "Cago requires ${tools[*]} on PATH (LLVM 18)" >&2
    exit 1
fi
mkdir -p "$base"
exec 8>"$base/.tools.lock"
flock 8
if [[ ! -f "$root/.ready" ]]; then
    [[ ${CAGO_OFFLINE:-0} != 1 ]] || { echo "Cago tools unavailable offline" >&2; exit 1; }
    . /etc/os-release
    [[ $ID == ubuntu && $VERSION_ID == 24.04 ]] || { echo "Install LLVM 18 and Ninja manually on this host" >&2; exit 1; }
    temp=$(mktemp -d "$base/tools.XXXXXX")
    trap 'rm -rf "$temp"' EXIT
    (
      cd "$temp"
      packages=(clang-format-18 clang-tidy-18 clangd-18 ninja-build libclang-common-18-dev)
      apt-get -s --no-install-recommends install "${packages[@]}" > plan
      mapfile -t extra < <(awk '/^Inst / {print $2}' plan)
      apt-get -o APT::Get::AllowUnauthenticated=false download "${packages[@]}" "${extra[@]}" >&2
      for pkg in *.deb; do dpkg-deb -x "$pkg" tree; done
      export LD_LIBRARY_PATH="$(pwd)/tree/usr/lib/$(uname -m)-linux-gnu:${LD_LIBRARY_PATH:-}"
      for tool in clang-format-18 clang-tidy-18 ninja clangd-18; do
          tree/usr/bin/"$tool" --version >&2
      done
      touch tree/.ready
      mv -T tree "$root"
    )
fi
printf '%s' "$root"
