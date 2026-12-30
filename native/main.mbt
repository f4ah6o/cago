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
  let opt = if argv.length() > 2 { argv[2] } else { "" }
  let helper = ["python3", "-I", "-c", manifest_script(), cmd, opt]
  if cmd == "help" || cmd == "--help" {
    println("cago new NAME | init | fmt [--check] | lint/check/build/run/test [--release]")
    return
  }
  if cmd == "new" || cmd == "init" {
    if argv.length() != (if cmd == "new" { 3 } else { 2 }) { stop("invalid arguments") }
    run(helper)
    return
  }
  if !["fmt", "lint", "check", "build", "run", "test"].contains(cmd) ||
    argv.length() > 3 || (argv.length() == 3 && opt != (if cmd == "fmt" { "--check" } else { "--release" })) {
    stop("invalid command or option")
  }
  let rows = invoke(helper, true).split("\n").map(s => s.to_string()).collect()
  let meta = rows[0].split(" ").map(s => s.to_string()).collect()
  let release = opt == "--release"
  let out = if release { "target/release" } else { "target/debug" }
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
  run(["python3", "-I", "-c", "import re,sys; sys.exit(0 if re.fullmatch(r'[a-zA-Z0-9_./+-]+',sys.argv[1]) else 'unsupported Zig path')", zig])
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
    let exe = out + "/" + meta[0]
    graph.push("build " + exe + ": link " + mains.join(" ") + " " + common.join(" "))
    programs.push(exe)
  }
  for exe in programs { targets.push(exe) }
  graph.push("default " + targets.join(" "))
  let path = dir + "/build.ninja"
  run(["python3", "-I", "-c", "import sys; open(sys.argv[1],'w').write(sys.argv[2])", path, graph.join("\n") + "\n"])
  run(["ninja", "-f", path])
  if cmd == "run" || cmd == "test" {
    for exe in programs { run([exe]) }
  }
}
