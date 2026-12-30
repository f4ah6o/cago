#borrow(data)
extern "C" fn arg(data : Bytes) -> Unit = "cago_arg"

extern "C" fn execute(capture : Int) -> Bytes = "cago_exec"

fn invoke(args : Array[String], capture : Bool) -> String {
  for a in args { arg(@utf8.encode(a)) }
  @utf8.decode!(execute(if capture { 1 } else { 0 }))
}

fn run(args : Array[String]) -> Unit {
  ignore(invoke(args, false))
}

fn main {
  let argv = @env.args()
  let mut args = ["python3", "-I", "manifest.py"]
  for i in 1..<argv.length() { args.push(argv[i]) }
  run(args)
}
