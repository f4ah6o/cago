set -euo pipefail
action=$1
shift
root=target/testkit/host
if [[ $action == prepare || ( $action == report && $1 == coverage ) ]]; then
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
if [[ $action == verify ]]; then
  cli=$1
  shift
  "$cli" build "$@"
  "$cli" test "$@"
  for item in properties:pbt fuzz:fuzz; do
    [[ ! -d ${item%:*} ]] || "$cli" "${item#*:}" "$@"
  done
  exit 0
fi
if [[ $action == rapid ]]; then
  export RC_PARAMS="seed=$1 max_success=$2"
  shift 2
  for exe; do "$exe"; done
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
[[ $action == report ]] || exit 1
profile=$1
shift
dir=target/reports
[[ ! -L $dir ]] || exit 1
mkdir -p "$dir"
tmp=$(mktemp -d "$dir/tmp.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
json_escape() {
  local s=$1
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\t'/\\t}
  s=${s//$'\r'/\\r}
  s=${s//$'\n'/\\n}
  printf '%s' "$s"
}
xml_escape() {
  local s=$1
  s=${s//&/&amp;}
  s=${s//</&lt;}
  s=${s//>/&gt;}
  s=${s//\"/&quot;}
  s=${s//\'/&apos;}
  printf '%s' "$s"
}
echo '[' > "$tmp/results.json"
status=0 failures=0 sep=''
objects=()
(( $# % 2 == 0 )) || exit 1
total=$(( $# / 2 ))
while (( $# >= 2 )); do
  exe=$1
  src=$2
  shift 2
  rc=0
  LLVM_PROFILE_FILE="$tmp/${exe##*/}-%p.profraw" "$exe" || rc=$?
  objects+=(-object "$exe")
  printf '%s{"executable":"%s","source":"%s","exit":%d}\n' "$sep" "$(json_escape "$exe")" "$(json_escape "$src")" "$rc" >> "$tmp/results.json"
  sep=,
  printf '<testcase name="%s" file="%s">' "$(xml_escape "$exe")" "$(xml_escape "$src")" >> "$tmp/body"
  if (( rc != 0 )); then
    if (( status == 0 )); then status=$rc; fi
    failures=$((failures+1))
    printf '<failure message="exit %s"/>' "$rc" >> "$tmp/body"
  fi
  echo '</testcase>' >> "$tmp/body"
done
echo ']' >> "$tmp/results.json"
{
  printf '<testsuite tests="%d" failures="%d">\n' "$total" "$failures"
  cat "$tmp/body"
  echo '</testsuite>'
} > "$tmp/junit.xml"
for file in results.json junit.xml; do [[ ! -d "$dir/$file" ]] || exit 1; mv "$tmp/$file" "$dir/$file"; done
if [[ $profile == coverage && $status == 0 ]]; then
  "$profdata" merge -sparse "$tmp"/*.profraw -o "$tmp/all.profdata"
  cov=("$covtool" report "${objects[@]}" "-instr-profile=$tmp/all.profdata" '-ignore-filename-regex=(/target/|/usr/)')
  "${cov[@]}" | tee "$tmp/coverage.txt"
  cov[1]=export
  "${cov[@]}" -format=lcov > "$tmp/coverage.lcov"
  [[ ! -d "$dir/coverage.lcov" ]] || exit 1
  mv "$tmp/coverage.lcov" "$dir/coverage.lcov"
  [[ ! -d "$dir/coverage.txt" ]] || exit 1
  mv "$tmp/coverage.txt" "$dir/coverage.txt"
fi
exit "$status"
