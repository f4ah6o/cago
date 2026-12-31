set -euo pipefail
action=$1
shift
root=target/testkit/host
if [[ $action == prepare || $action == coverage ]]; then
  bin=${CAGO_LLVM_BIN:-}
  if [[ -z $bin && $(uname) == Darwin ]]; then
    bin=$(dirname "$(xcrun --find clang++)")
  fi
  if [[ $action == prepare && ${1:-} == libfuzzer && $(uname) == Darwin && -z ${CAGO_LLVM_BIN:-} ]]; then
    if [[ ! -f $("$bin/clang++" -print-resource-dir)/lib/darwin/libclang_rt.fuzzer_osx.a ]]; then
      bin=/opt/homebrew/opt/llvm/bin
      [[ -x $bin/clang++ ]] || { echo "libFuzzer requires brew install llvm or CAGO_LLVM_BIN" >&2; exit 1; }
    fi
  fi
  if [[ -n $bin ]]; then
    [[ $bin =~ ^/[a-zA-Z0-9_./+-]+$ ]] || { echo "expected absolute LLVM bin path without spaces" >&2; exit 1; }
    for tool in clang clang++ llvm-profdata llvm-cov; do
      [[ -x $bin/$tool ]] || { echo "missing $bin/$tool" >&2; exit 1; }
    done
    if [[ $action == prepare ]]; then printf '%s' "$bin"; exit 0; fi
    profdata=$bin/llvm-profdata
    covtool=$bin/llvm-cov
  else
    multi=$(uname -m)-linux-gnu
    export LD_LIBRARY_PATH="$PWD/$root/usr/lib/$multi${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
    profdata=$root/usr/bin/llvm-profdata-18
    covtool=$root/usr/bin/llvm-cov-18
  fi
fi
if [[ $action == prepare ]]; then
  command -v apt-get >/dev/null || { echo "set CAGO_LLVM_BIN to your LLVM bin directory" >&2; exit 1; }
  [[ ! -L target/testkit && ! -L $root ]] || exit 1
  mkdir -p target/testkit
  exec 8>target/testkit/.setup.lock
  flock 8
  if [[ ! -e $root/.ready ]]; then
    [[ ${CAGO_OFFLINE:-0} != 1 ]] || { echo "cago: missing host test tools offline" >&2; exit 1; }
    tmp=$(mktemp -d target/testkit/tmp.XXXXXX)
    trap 'rm -rf "$tmp"' EXIT
    (
      cd "$tmp"
      packages=(clang-18 libclang-rt-18-dev llvm-18 libclang-common-18-dev)
      apt-get -s --no-install-recommends install "${packages[@]}" > plan
      mapfile -t extra < <(awk '/^Inst / {print $2}' plan)
      apt-get -o APT::Get::AllowUnauthenticated=false download "${packages[@]}" "${extra[@]}" >&2
      for pkg in *.deb; do dpkg-deb -x "$pkg" tree; done
      touch tree/.ready
    )
    [[ ! -d "$root" ]] || exit 1
    mv "$tmp/tree" "$root"
  fi
  "$root/usr/bin/clang++-18" --version >&2
  exit 0
fi
if [[ $action == libfuzzer ]]; then
  seed=$1 runs=$2
  shift 2
  for exe; do
    dir="target/libfuzzer/${exe##*/}"
    mkdir -p "$dir"
    opts=()
    if [[ -d corpus ]]; then opts+=(corpus); fi
    "$exe" "-seed=$seed" "-runs=$runs" -max_len=4096 -timeout=2 "-artifact_prefix=$dir/" "$dir" ${opts[@]+"${opts[@]}"}
  done
  exit 0
fi
[[ $action == coverage ]] || exit 1
dir=target/reports
prof_dir="$dir/.profraw"
[[ ! -L $dir && ! -L $prof_dir ]] || exit 1
trap 'rm -rf "$prof_dir"' EXIT
objects=()
for exe; do objects+=(-object "$exe"); done
"$profdata" merge -sparse "$prof_dir"/*.profraw -o "$prof_dir/all.profdata"
cov=("$covtool" report "${objects[@]}" "-instr-profile=$prof_dir/all.profdata" '-ignore-filename-regex=(/target/|/usr/)')
"${cov[@]}" | tee "$prof_dir/coverage.txt"
cov[1]=export
"${cov[@]}" -format=lcov > "$prof_dir/coverage.lcov"
[[ ! -d "$dir/coverage.lcov" ]] || exit 1
mv "$prof_dir/coverage.lcov" "$dir/coverage.lcov"
[[ ! -d "$dir/coverage.txt" ]] || exit 1
mv "$prof_dir/coverage.txt" "$dir/coverage.txt"
