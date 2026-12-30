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
  run(["echo", "cago: " + reason])
  quit(1)
}


fn main {
  let argv = @env.args()
  let cmd = if argv.length() > 1 { argv[1] } else { "help" }
  let tool = ":manifest"
  if cmd == "help" || cmd == "--help" {
    println("cago add/update NAME [--version X.Y.Z | --path DIR | --git URL --rev SHA] | remove NAME | build/check/test/fmt/lint --workspace")
    println("cago new NAME | init | fmt [--check] | lint/check/build/run/test [--release] [--locked] | build --target TRIPLE")
    return
  }
  if cmd == "add" || cmd == "remove" || cmd == "update" {
    let args = [tool]
    for j in 1..<argv.length() { args.push(argv[j]) }
    run(args)
    return
  }
  if argv.contains("--workspace") {
    let args = [tool, "workspace", cmd]
    let mut seen = false
    for j in 2..<argv.length() {
      if argv[j] == "--workspace" {
        if seen { stop("duplicate --workspace") }
        seen = true
      } else {
        args.push(argv[j])
      }
    }
    run(args)
    return
  }
  if cmd == "new" || cmd == "init" {
    if argv.length() != (if cmd == "new" { 3 } else { 2 }) { stop("invalid arguments") }
    run([tool, cmd, if cmd == "new" { argv[2] } else { "" }, ""])
    return
  }
  if !["fmt", "lint", "check", "build", "run", "test"].contains(cmd) {
    stop("invalid command")
  }
  let mut opt = ""
  let mut locked = ""
  let mut triple = ""
  let mut i = 2
  while i < argv.length() {
    let flag = argv[i]
    if flag == "--locked" && locked == "" {
      locked = "locked"
    } else if flag == "--target" && cmd == "build" && triple == "" && i + 1 < argv.length() {
      i = i + 1
      triple = argv[i]
      if !["aarch64-linux-musl", "x86_64-linux-musl", "aarch64-linux-gnu", "x86_64-windows-gnu"].contains(triple) {
        stop("unsupported target")
      }
    } else if opt == "" && flag == (if cmd == "fmt" { "--check" } else { "--release" }) {
      opt = flag
    } else {
      stop("invalid option")
    }
    i = i + 1
  }
  let helper = [tool, cmd, opt, locked]
  let rows = invoke(helper, true).split("\n").map(s => s.to_string()).collect()
  let meta = rows[0].split(" ").map(s => s.to_string()).collect()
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
  if cmd == "test" { flags.push("-UNDEBUG") }
  let files : Array[String] = []
  let roles : Array[String] = []
  for i in 1..<rows.length() {
    if rows[i] == "" { continue }
    let pair = rows[i].split(" ").map(s => s.to_string()).collect()
    if pair[0] == "include" {
      flags.push("-I" + pair[1])
    } else {
      roles.push(pair[0])
      files.push(pair[1])
    }
  }
  if files.is_empty() { stop("no C++ files") }
  let fmt = ["clang-format-18", "-style={BasedOnStyle: LLVM, ColumnLimit: 100, DisableFormat: false}"]
  if cmd == "fmt" && opt == "" { fmt.push("-i") } else {
    fmt.push("--dry-run")
    fmt.push("--Werror")
  }
  for file in files { fmt.push(file) }
  run(fmt)
  if cmd == "fmt" { return }
  for file in files {
    let tidy = ["clang-tidy-18", "--config={}", "--checks=-*,clang-diagnostic-*,clang-analyzer-*,bugprone-*,performance-*,modernize-use-nullptr", "--warnings-as-errors=*", "--header-filter=.*", file, "--", "-xc++"]
    for flag in flags { tidy.push(flag) }
    run(tidy)
  }
  let zig = invoke(["bash", "-c", zig_script()], true).trim().to_string()
  run(["bash", "-c", "LC_ALL=C; [[ $1 =~ ^[a-zA-Z0-9_./+-]+$ ]]", "zig-path", zig])
  if triple != "" {
    flags.push("-target")
    flags.push(triple)
  }
  let compiler = zig + " c++ " + flags.join(" ")
  let dir = out + (if cmd == "test" { "/.tests" } else { "/.objects" })
  run(["mkdir", "-p", dir])
  let graph = [
    "builddir = " + dir,
    "rule compile",
    "  command = " + compiler + " -MD -MF $out.d -c $in -o $out",
    "  depfile = $out.d",
    "  deps = gcc",
    "rule link",
    "  command = " + compiler + " $in -o $out",
  ]
  let common : Array[String] = []
  let mains : Array[String] = []
  let tests : Array[String] = []
  let targets : Array[String] = []
  for i in 0..<files.length() {
    if roles[i] == "header" { continue }
    let obj = dir + "/unit" + i.to_string() + ".o"
    graph.push("build " + obj + ": compile " + files[i])
    targets.push(obj)
    match roles[i] {
      "src" => common.push(obj)
      "main" => mains.push(obj)
      "tests" => tests.push(obj)
      _ => ()
    }
  }
  if targets.is_empty() { stop("no translation units") }
  let programs : Array[String] = []
  if cmd == "test" {
    if tests.is_empty() { stop("no tests found") }
    for i in 0..<tests.length() {
      let exe = dir + "/test" + i.to_string()
      graph.push("build " + exe + ": link " + tests[i] + " " + common.join(" "))
      programs.push(exe)
    }
  } else if cmd != "lint" && cmd != "check" {
    let exe = out + "/" + meta[0] + (if triple == "x86_64-windows-gnu" { ".exe" } else { "" })
    graph.push("build " + exe + ": link " + mains.join(" ") + " " + common.join(" "))
    programs.push(exe)
  }
  for exe in programs { targets.push(exe) }
  graph.push("default " + targets.join(" "))
  let path = dir + "/build.ninja"
  run([tool, "graph", path, graph.join("\n") + "\n"])
  run(["ninja", "-f", path])
  if cmd == "run" || cmd == "test" {
    for exe in programs { run([exe]) }
  }
}
