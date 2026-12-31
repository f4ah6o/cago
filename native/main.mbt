#borrow(data)
extern "C" fn arg(data : Bytes) -> Unit = "cago_arg"

extern "C" fn execute(capture : Int) -> Bytes = "cago_exec"

fn invoke(args : Array[String], capture : Bool) -> String {
  for a in args { arg(@utf8.encode(a)) }
  try! @utf8.decode(execute(if capture { 1 } else { 0 }))
}

fn run(args : Array[String]) -> Unit {
  ignore(invoke(args, false))
}

extern "C" fn quit(code : Int) -> Unit = "exit"

fn stop(reason : String) -> Unit {
  println("cago: " + reason)
  quit(1)
}


#borrow(data)
extern "C" fn set_tools(data : Bytes) -> Unit = "cago_tools"

fn prepare(mode : String, windows : Bool) -> Unit {
  if windows {
    run([":windows", "tools", mode])
    return
  }
  set_tools(@utf8.encode(invoke(["bash", "-c", tools_script(), "tools", mode], true)))
}

extern "C" fn self_path() -> Bytes = "cago_self"

extern "C" fn windows_argc() -> Int = "cago_windows_argc"

extern "C" fn windows_arg(index : Int) -> Bytes = "cago_windows_arg"

fn ninja_quote(s : String, windows : Bool) -> String {
  if windows {
    let mut out = "\""
    let mut slashes = 0
    for c in s {
      if c == '\\' {
        slashes = slashes + 1
        continue
      }
      if c == '"' {
        for _ in 0..<(slashes + 1) { out = out + "\\" }
      }
      for _ in 0..<slashes { out = out + "\\" }
      slashes = 0
      out = out + (if c == '$' { "$$" } else { c.to_string() })
    }
    for _ in 0..<(2 * slashes) { out = out + "\\" }
    out + "\""
  } else {
    let escaped = s.split("$").map(p => p.to_owned()).collect().join("$$")
    "'" + escaped.split("'").map(p => p.to_owned()).collect().join("'\\''") + "'"
  }
}

fn file_stem(path : String) -> String {
  let parts = path.split("/").map(p => p.to_owned()).collect()
  let base = parts[parts.length() - 1]
  let dot = base.split(".").map(p => p.to_owned()).collect()
  if dot.length() <= 1 { base } else {
    let buf : Array[String] = []
    for k in 0..<(dot.length() - 1) { buf.push(dot[k]) }
    buf.join(".")
  }
}

fn main {
  let argc = windows_argc()
  let windows = argc > 0
  let argv = if windows {
    let args : Array[String] = []
    for i in 0..<argc { args.push(try! @utf8.decode(windows_arg(i))) }
    args
  } else { @env.args() }
  let suffix = if windows { "" } else { "-18" }
  let cmd = if argv.length() > 1 { argv[1] } else { "help" }
  let tool = ":manifest"
  if cmd == "--version" {
    if argv.length() != 2 { stop("invalid arguments") }
    println("cago 0.2.0")
    return
  }
  if cmd == "help" || cmd == "--help" {
    println("cago --version | tree [--locked] | clean")
    println("cago test|pbt --no-run [--target TRIPLE] | test [--filter PATTERN]")
    println("cago test [--coverage|--sanitize] | bench | verify | pbt --rapidcheck | fuzz --libfuzzer")
    println("cago pbt/fuzz [--seed N --cases N --replay FILE] | mutate [--limit N] | all three accept --timeout SECONDS")
    println("cago setup | clangd [ARGS] | compdb")
    println("cago add/update NAME [--version X.Y.Z | --path DIR | --git URL --rev SHA [--headers DIR]] | remove NAME | build/check/test/fmt/lint/verify --workspace")
    println("cago new NAME | init | fmt [--check] | lint/check/build/run/test [--release] [--locked] | build [--examples] [--target TRIPLE] | run [--example NAME] [-- ARGS]")
    return
  }
  if cmd == "setup" || cmd == "clangd" {
    prepare("setup", windows)
    if cmd == "setup" {
      let zig = invoke(if windows { [":windows", "zig"] } else { ["bash", "-c", zig_script()] }, true).trim().to_owned()
      run([zig, "version"])
      for tool in ["clang-format" + suffix, "clang-tidy" + suffix, "clangd" + suffix, "ninja"] {
        run([tool, "--version"])
      }
    } else {
      let args = ["clangd" + suffix]
      for j in 2..<argv.length() { args.push(argv[j]) }
      run(args)
    }
    return
  }
  if cmd == "add" || cmd == "remove" || cmd == "update" || cmd == "__tidy" {
    let args = [tool]
    for j in 1..<argv.length() { args.push(argv[j]) }
    run(args)
    return
  }
  let mut has_workspace = false
  for j in 2..<argv.length() {
    if argv[j] == "--" { break }
    if argv[j] == "--workspace" { has_workspace = true }
  }
  if has_workspace {
    let args = [tool, "workspace", cmd]
    let mut seen = false
    let mut passthrough = false
    for j in 2..<argv.length() {
      if !passthrough && argv[j] == "--" {
        passthrough = true
        args.push(argv[j])
      } else if !passthrough && argv[j] == "--workspace" {
        if seen { stop("duplicate --workspace") }
        seen = true
      } else {
        args.push(argv[j])
      }
    }
    run(args)
    return
  }
  if cmd == "clean" {
    if argv.length() != 2 { stop("invalid arguments") }
    run([tool, "clean", "", ""])
    return
  }
  if cmd == "tree" {
    let mut locked = ""
    for j in 2..<argv.length() {
      if argv[j] == "--locked" && locked == "" {
        locked = "locked"
      } else {
        stop("invalid option")
      }
    }
    run([tool, "tree", "", locked])
    return
  }
  if cmd == "new" || cmd == "init" {
    if argv.length() != (if cmd == "new" { 3 } else { 2 }) { stop("invalid arguments") }
    run([tool, cmd, if cmd == "new" { argv[2] } else { "" }, ""])
    return
  }
  if cmd == "verify" {
    let args = if windows { [":windows", "verify"] } else { ["bash", "-c", testkit_script(), "kit", "verify", try! @utf8.decode(self_path())] }
    for j in 2..<argv.length() { args.push(argv[j]) }
    run(args)
    return
  }
  let mut profile = "normal"
  let mut seed = "1"
  let mut cases = "100"
  let quality = ["pbt", "fuzz", "mutate"].contains(cmd)
  let testing = cmd == "test" || cmd == "bench" || quality
  let suite = if cmd == "bench" { "benches" } else if cmd == "pbt" { "properties" } else if cmd == "fuzz" { "fuzz" } else { "tests" }
  let runner = [tool, "quality", cmd]
  if !quality && !["bench", "compdb", "fmt", "lint", "check", "build", "run", "test"].contains(cmd) {
    stop("invalid command")
  }
  let mut opt = ""
  let mut locked = ""
  let mut triple = ""
  let mut no_run = false
  let mut build_examples = false
  let mut example_name = ""
  let mut test_filter = ""
  let run_args : Array[String] = []
  let mut i = 2
  while i < argv.length() {
    let flag = argv[i]
    if flag == "--" && cmd == "run" {
      for k in (i + 1)..<argv.length() { run_args.push(argv[k]) }
      break
    } else if flag == "--locked" && locked == "" {
      locked = "locked"
    } else if flag == "--examples" && cmd == "build" && !build_examples {
      build_examples = true
    } else if flag == "--example" && cmd == "run" && example_name == "" && i + 1 < argv.length() {
      i = i + 1
      if argv[i] == "" || argv[i].has_prefix("-") { stop("invalid example name") }
      example_name = argv[i]
    } else if flag == "--filter" && cmd == "test" && test_filter == "" && i + 1 < argv.length() {
      i = i + 1
      if argv[i] == "" || argv[i] == "--" { stop("invalid filter") }
      test_filter = argv[i]
    } else if cmd == "test" && profile == "normal" && (flag == "--coverage" || flag == "--sanitize") {
      profile = if flag == "--coverage" { "coverage" } else { "sanitize" }
    } else if cmd == "pbt" && flag == "--rapidcheck" {
      profile = "rapid"
    } else if cmd == "fuzz" && flag == "--libfuzzer" {
      profile = "libfuzzer"
    } else if quality && ["--seed", "--cases", "--timeout", "--limit", "--replay"].contains(flag) && i + 1 < argv.length() {
      i = i + 1
      if argv[i] == "--" { stop("invalid option value") }
      if flag == "--cases" { cases = argv[i] }
      if flag == "--seed" { seed = argv[i] }
      runner.push(flag)
      runner.push(argv[i])
    } else if flag == "--no-run" && (cmd == "test" || cmd == "pbt") && !no_run {
      no_run = true
    } else if flag == "--target" && ["build", "test", "pbt"].contains(cmd) && triple == "" && i + 1 < argv.length() {
      i = i + 1
      triple = argv[i]
      if !["aarch64-linux-musl", "x86_64-linux-musl", "aarch64-linux-gnu", "x86_64-windows-gnu", "aarch64-windows-gnu", "aarch64-macos"].contains(triple) {
        stop("unsupported target")
      }
    } else if opt == "" && flag == (if cmd == "fmt" { "--check" } else { "--release" }) {
      opt = flag
    } else {
      stop("invalid option")
    }
    i = i + 1
  }
  if triple != "" && testing && !no_run { stop("cross tests require --no-run") }
  if triple != "" && (profile == "coverage" || profile == "sanitize") {
    stop("instrumentation requires native tests")
  }
  let win_target = triple.has_suffix("-windows-gnu") || (windows && triple == "")
  let helper = [tool, cmd, if profile == "rapid" { "rapid" } else { opt }, locked]
  let rows = invoke(helper, true).split("\n").map(s => s.to_owned()).collect()
  let meta = rows[0].split(" ").map(s => s.to_owned()).collect()
  let release = opt == "--release"
  let base = if triple == "" { "target" } else { "target/" + triple }
  let out = base + (if release { "/release" } else { "/debug" })
  let flags = ["-std=" + meta[1], "-Wall", "-Wextra", "-Wpedantic", "-Werror", "-Wshadow", "-Wconversion"]
  if release {
    flags.push("-O3")
    flags.push("-DNDEBUG")
  } else {
    flags.push("-O0")
    flags.push("-g")
  }
  if testing { flags.push("-UNDEBUG") }
  let archives : Array[String] = []
  let outputs : Map[String, String] = Map([])
  let defines : Map[String, String] = Map([])
  let vendors : Map[String, Array[String]] = Map([])
  let includes : Array[String] = []
  let pinned : Array[String] = []
  let kitflags : Array[String] = []
  let kitroots : Array[String] = []
  let kitsources : Array[String] = []
  let kits : Array[String] = []
  let files : Array[String] = []
  let roles : Array[String] = []
  for i in 1..<rows.length() {
    if rows[i] == "" { continue }
    let pair = rows[i].split(" ").map(s => s.to_owned()).collect()
    if pair[0] == "kitinclude" {
      kitflags.push("-isystem")
      kitflags.push(pair[1])
    } else if pair[0] == "kitroot" {
      kitroots.push("-I" + pair[1])
    } else if pair[0] == "kitsrc" {
      kitsources.push(pair[1])
    } else if pair[0] == "kit" {
      kits.push(pair[1])
    } else if pair[0] == "include" {
      flags.push("-I" + pair[1])
    } else if pair[0] == "pinned" {
      includes.push("-I" + pair[1])
      pinned.push(pair[1])
    } else if pair[0] == "system" {
      includes.push("-isystem")
      includes.push(pair[1])
      flags.push("-isystem")
      flags.push(pair[1])
    } else if pair[0] == "archive" {
      archives.push(pair[1])
      outputs[pair[1]] = pair[2]
    } else if pair[0] == "defines" || pair[0] == "unix_defines" {
      if pair[0] == "defines" || !win_target {
        defines[pair[1]] = defines.get(pair[1]).unwrap_or("") + " -D" + pair[2]
      }
    } else if pair[0] == "vendor" {
      let name = pair[1]
      if !vendors.contains(name) { vendors[name] = [] }
      vendors[name].push(pair[2])
    } else if pair[0] == "define" {
      flags.push("-D" + pair[1])
    } else {
      roles.push(pair[0])
      files.push(pair[1])
    }
  }
  if files.is_empty() { stop("no C or C++ files") }
  prepare("build", windows)
  let fmt = ["clang-format" + suffix, "-style={BasedOnStyle: LLVM, ColumnLimit: 100, DisableFormat: false}"]
  if cmd == "fmt" && opt == "" { fmt.push("-i") } else {
    fmt.push("--dry-run")
    fmt.push("--Werror")
  }
  for file in files { fmt.push(file) }
  run(fmt)
  if cmd == "fmt" { return }
  if cmd == "pbt" && kits.contains("property") { profile = "rapid" }
  if cmd == "fuzz" && kits.contains("libfuzzer") { profile = "libfuzzer" }
  if profile == "rapid" || profile == "libfuzzer" {
    if runner.contains("--replay") || runner.contains("--limit") || runner.contains("--timeout") {
      stop("this backend supports --cases and --seed")
    }
    if windows { run([":windows", "validate", cases, seed]) } else {
      run(["bash", "-c", "test \"$1\" -ge 1 && test \"$1\" -le 10000 && test \"$2\" -gt 0 && test \"$2\" -le 4294967295", "validate", cases, seed])
    }
  }
  let host = profile == "coverage" || profile == "sanitize" || profile == "libfuzzer"
  if !kits.is_empty() {
    kitflags.push("-isystem")
    kitflags.push("target/testkit/include")
  }
  if kits.contains("mock") {
    kitflags.push("-isystem")
    kitflags.push("target/testkit/eaeb89c1ce9d354b0ba7eb921fd5712cdbd78adf/include")
  }
  let llvm = if host {
    if windows { stop("LLVM instrumentation is unavailable on Windows") }
    invoke(["bash", "-c", testkit_script(), "kit", "prepare", profile], true)
  } else { "" }
  let sdk = if windows { "" } else { invoke(["bash", "-c", "if [[ $(uname) == Darwin ]]; then xcrun --show-sdk-path; fi"], true).trim().to_owned() }
  let mut c_only = files.any(path => path.has_suffix(".c"))
  for idx in 0..<files.length() {
    if roles[idx] != "deferred" && roles[idx] != "header" && !files[idx].has_suffix(".c") {
      c_only = false
    }
  }
  let tidy_base_flags = flags.copy()
  let zig = invoke(if windows { [":windows", "zig"] } else { ["bash", "-c", zig_script()] }, true).trim().to_owned()
  if windows { run([":windows", "path", zig]) } else {
    run(["bash", "-c", "LC_ALL=C; [[ $1 =~ ^([A-Za-z]:/)?[a-zA-Z0-9_./+-]+$ ]]", "zig-path", zig])
  }
  if triple != "" {
    flags.push("-target")
    flags.push(triple)
  }
  for path in pinned { flags.push("-I" + path) }
  let cflags = flags.copy()
  cflags[0] = "-std=c17"
  let prefix = "env LD_LIBRARY_PATH=target/testkit/host/usr/lib/$$(uname -m)-linux-gnu target/testkit/host/usr/bin/"
  if sdk != "" { run(["bash", "-c", "LC_ALL=C; [[ $1 =~ ^[a-zA-Z0-9_./+-]+$ ]]", "sdk", sdk]) }
  let sysroot = if host && sdk != "" { " -isysroot '" + sdk + "'" } else { "" }
  let host_cc = if llvm == "" { prefix + "clang-18" } else { llvm + "/clang" }
  let host_cpp = if llvm == "" { prefix + "clang++-18" } else { llvm + "/clang++" }
  let instrument = match profile {
    "coverage" => " -fprofile-instr-generate -fcoverage-mapping "
    "sanitize" => " -fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer "
    "libfuzzer" => " -fsanitize=fuzzer-no-link,address,undefined -fno-sanitize-recover=all "
    _ => " "
  }
  let cc = (if host { host_cc + sysroot } else { zig + " cc" }) + instrument + cflags.join(" ")
  let vendor_cc = zig + " cc -std=gnu17 " + (if release { "-O3 -DNDEBUG " } else { "-O0 -g " }) +
    (if triple == "" { "" } else { "-target " + triple + " " }) + includes.join(" ")
  let compiler = (if host { host_cpp + sysroot } else { zig + " c++" }) + instrument + flags.join(" ")
  let mut link = ""
  if profile == "libfuzzer" { link = link + " -fsanitize=fuzzer" }
  if profile == "libfuzzer" && llvm == "/opt/homebrew/opt/llvm/bin" {
    link = link + " --ld-path=/opt/homebrew/opt/lld/bin/ld64.lld"
  }
  let dir = out + (if testing { "/." + suite + (if profile == "normal" { "" } else { "-" + profile }) } else { "/.objects" })
  if windows { run([":windows", "mkdir", dir]) } else {
    run(["bash", "-c", "mkdir -p " + dir])
  }
  let self_cmd = ninja_quote(try! @utf8.decode(self_path()), windows)
  let graph = [
    "builddir = " + dir,
    "rule compile",
    "  command = " + compiler + " $kit -MD -MF $out.d -c $in -o $out",
    "  depfile = $out.d",
    "  deps = gcc",
    "rule c_compile",
    "  command = " + cc + " $kit -MD -MF $out.d -c $in -o $out",
    "  depfile = $out.d",
    "  deps = gcc",
    "rule vendor",
    "  command = " + vendor_cc + " $options -MD -MF $out.d -c $in -o $out",
    "  depfile = $out.d",
    "  deps = gcc",
    "rule archive",
    "  command = " + (if windows { "cmd /d /c (if exist $out del /q $out) & " } else { "rm -f $out && " }) + zig + " ar rcs $out $in",
    "rule link",
    "  command = " + compiler + " $in -o $out" + link,
    "rule tidy",
    "  command = " + self_cmd + " __tidy $out $out.d $in $lang " + zig + " clang-tidy" + suffix + " -- $tidy_flags -- $dep_flags",
    "  depfile = $out.d",
    "  deps = gcc",
  ]
  let common : Array[String] = []
  if !kitsources.is_empty() {
    let driver = if host { host_cpp + sysroot } else { zig + " c++" + (if triple == "" { "" } else { " -target " + triple }) }
    graph.push("pool framework_jobs")
    graph.push("  depth = 2")
    graph.push("rule framework")
    graph.push("  command = " + driver + " -std=c++17 -O0 -g0 " + kitflags.join(" ") + " " + kitroots.join(" ") + " -MD -MF $out.d -c $in -o $out")
    graph.push("  pool = framework_jobs")
    graph.push("  depfile = $out.d")
    graph.push("  deps = gcc")
    let objects : Array[String] = []
    for i in 0..<kitsources.length() {
      let obj = dir + "/framework-" + i.to_string() + ".o"
      graph.push("build " + obj + ": framework " + kitsources[i])
      objects.push(obj)
    }
    let lib = dir + "/framework.a"
    graph.push("build " + lib + ": archive " + objects.join(" "))
    common.push(lib)
  }
  let mains : Array[String] = []
  let examples : Array[String] = []
  let example_names : Array[String] = []
  let tests : Array[String] = []
  let test_sources : Array[String] = []
  let targets : Array[String] = []
  let tidy_stamps : Array[String] = []
  for idx in 0..<files.length() {
    let file = files[idx]
    if roles[idx] == "deferred" { continue }
    let is_c = file.has_suffix(".c") || (c_only && file.has_suffix(".h"))
    let language = if roles[idx] == "header" {
      if is_c { "-xc-header" } else { "-xc++-header" }
    } else if is_c { "-xc" } else { "-xc++" }
    let tidy_flags : Array[String] = []
    if sdk != "" {
      tidy_flags.push("-isysroot")
      tidy_flags.push(sdk)
      if !is_c {
        tidy_flags.push("-isystem")
        tidy_flags.push(sdk + "/usr/include/c++/v1")
      }
    }
    let dep_flags : Array[String] = []
    let mut j = 0
    while j < tidy_base_flags.length() {
      let f = if is_c && j == 0 { "-std=c17" } else { tidy_base_flags[j] }
      tidy_flags.push(f)
      if f == "-isystem" && j + 1 < tidy_base_flags.length() {
        j = j + 1
        tidy_flags.push(tidy_base_flags[j])
        dep_flags.push("-I" + tidy_base_flags[j])
      } else if !f.has_prefix("-W") && !f.has_prefix("-O") && f != "-g" {
        dep_flags.push(f)
      }
      j = j + 1
    }
    for path in pinned {
      tidy_flags.push("-isystem")
      tidy_flags.push(path)
      dep_flags.push("-I" + path)
    }
    if testing && roles[idx] == suite {
      let mut k = 0
      while k < kitflags.length() {
        let kf = kitflags[k]
        tidy_flags.push(kf)
        if kf == "-isystem" && k + 1 < kitflags.length() {
          k = k + 1
          tidy_flags.push(kitflags[k])
          dep_flags.push("-I" + kitflags[k])
        } else {
          dep_flags.push(kf)
        }
        k = k + 1
      }
    }
    if triple != "" {
      dep_flags.push("-target")
      dep_flags.push(triple)
    }
    let stamp = dir + "/tidy" + idx.to_string() + ".ok"
    graph.push("build " + stamp + ": tidy " + file)
    graph.push("  lang = " + language)
    graph.push("  tidy_flags = " + tidy_flags.join(" "))
    graph.push("  dep_flags = " + dep_flags.join(" "))
    tidy_stamps.push(stamp)
  }
  let mut unit_count = 0
  for i in 0..<files.length() {
    if roles[i] == "header" || roles[i] == "deferred" { continue }
    let obj = dir + "/unit" + i.to_string() + ".o"
    let rule = if files[i].has_suffix(".c") { "c_compile" } else { "compile" }
    graph.push("build " + obj + ": " + rule + " " + files[i])
    if testing && roles[i] == suite { graph.push("  kit = " + kitflags.join(" ")) }
    targets.push(obj)
    unit_count = unit_count + 1
    match roles[i] {
      "src" => common.push(obj)
      "main" => mains.push(obj)
      "examples" => {
        examples.push(obj)
        example_names.push(file_stem(files[i]))
      }
      "tests" | "properties" | "fuzz" | "benches" => if roles[i] == suite {
        tests.push(obj)
        test_sources.push(files[i])
      }
      _ => ()
    }
  }
  if unit_count == 0 { stop("no translation units") }
  for stamp in tidy_stamps { targets.push(stamp) }
  // Resolve consumers before providers for one-pass static linkers.
  for name in archives {
    guard vendors.get(name) is Some(sources) else { continue }
    let objects : Array[String] = []
    let options = defines.get(name).unwrap_or("")
    for j in 0..<sources.length() {
      let obj = dir + "/" + name + "-" + j.to_string() + ".o"
      graph.push("build " + obj + ": vendor " + sources[j])
      graph.push("  options = " + options)
      objects.push(obj)
    }
    let archive = dir + "/" + outputs[name] + ".a"
    graph.push("build " + archive + ": archive " + objects.join(" "))
    common.push(archive)
    targets.push(archive)
  }
  let tidy_gate = if tidy_stamps.is_empty() { "" } else { " | " + tidy_stamps.join(" ") }
  let programs : Array[String] = []
  if testing {
    if tests.is_empty() { stop("no tests found in " + suite) }
    let selected_tests : Array[String] = []
    let selected_sources : Array[String] = []
    for i in 0..<tests.length() {
      if test_filter == "" || test_sources[i].contains(test_filter) {
        selected_tests.push(tests[i])
        selected_sources.push(test_sources[i])
      }
    }
    if selected_tests.is_empty() { stop("no tests match filter: " + test_filter) }
    tests.clear()
    test_sources.clear()
    for i in 0..<selected_tests.length() {
      tests.push(selected_tests[i])
      test_sources.push(selected_sources[i])
      let exe = dir + "/test" + i.to_string() + (if win_target { ".exe" } else { "" })
      graph.push("build " + exe + ": link " + selected_tests[i] + " " + common.join(" ") + tidy_gate)
      programs.push(exe)
    }
  } else if build_examples {
    if examples.is_empty() { stop("no examples found") }
    let seen : Array[String] = []
    for name in example_names {
      if seen.contains(name) { stop("duplicate example name: " + name) }
      seen.push(name)
    }
    let ex_dir = out + "/examples"
    if windows { run([":windows", "mkdir", ex_dir]) } else {
      run(["bash", "-c", "mkdir -p " + ex_dir])
    }
    for i in 0..<examples.length() {
      let exe = ex_dir + "/" + example_names[i] + (if win_target { ".exe" } else { "" })
      graph.push("build " + exe + ": link " + examples[i] + " " + common.join(" ") + tidy_gate)
      programs.push(exe)
    }
  } else if example_name != "" {
    let seen : Array[String] = []
    for name in example_names {
      if seen.contains(name) { stop("duplicate example name: " + name) }
      seen.push(name)
    }
    let mut found = -1
    for i in 0..<example_names.length() {
      if example_names[i] == example_name {
        found = i
        break
      }
    }
    if found < 0 { stop("unknown example: " + example_name) }
    let ex_dir = out + "/examples"
    if windows { run([":windows", "mkdir", ex_dir]) } else {
      run(["bash", "-c", "mkdir -p " + ex_dir])
    }
    let exe = ex_dir + "/" + example_names[found] + (if win_target { ".exe" } else { "" })
    graph.push("build " + exe + ": link " + examples[found] + " " + common.join(" ") + tidy_gate)
    programs.push(exe)
  } else if cmd != "lint" && cmd != "check" {
    let exe = out + "/" + meta[0] + (if win_target { ".exe" } else { "" })
    graph.push("build " + exe + ": link " + mains.join(" ") + " " + common.join(" ") + tidy_gate)
    programs.push(exe)
  }
  for exe in programs { targets.push(exe) }
  graph.push("default " + targets.join(" "))
  let path = dir + "/build.ninja"
  run([tool, "graph", path, graph.join("\n") + "\n"])
  if windows { run([":windows", "db", path, dir, triple, cmd]) } else {
    run(["bash", "-c", db_script(), "compdb", path, zig, dir, triple, cmd])
  }
  if cmd == "compdb" { return }
  run(["ninja", "-f", path])
  if no_run {
    for exe in programs { println(exe) }
    return
  }
  if windows && profile == "rapid" {
    let args = [":windows", "rapid", seed, cases]
    for exe in programs { args.push(exe) }
    run(args)
    return
  }
  if windows && cmd == "test" {
    let args = [":windows", "report", profile]
    for i in 0..<programs.length() {
      args.push(programs[i])
      args.push(test_sources[i])
    }
    run(args)
    return
  }
  if cmd == "test" || profile == "rapid" || profile == "libfuzzer" {
    let args = ["bash", "-c", testkit_script(), "kit"]
    if cmd == "test" {
      args.push("report")
      args.push(profile)
      for i in 0..<programs.length() {
        args.push(programs[i])
        args.push(test_sources[i])
      }
    } else {
      args.push(profile)
      args.push(seed)
      args.push(cases)
      for exe in programs { args.push(exe) }
    }
    run(args)
  } else if quality {
    runner.push("--")
    for exe in programs { runner.push(exe) }
    run(runner)
  } else if cmd == "run" || cmd == "bench" {
    for exe in programs {
      let exec_args = [exe]
      if cmd == "run" {
        for a in run_args { exec_args.push(a) }
      }
      run(exec_args)
    }
  }
}
