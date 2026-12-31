#define TOML_HEADER_ONLY 1
#if __has_include(<toml++/toml.hpp>)
#include <toml++/toml.hpp>
#else
#include <toml++/toml.h>
#endif
#include <filesystem>
#include "quality.hpp"
#include <fstream>
#include <iostream>
#include <map>
#include <array>
#include <vector>
#include <cerrno>
#include <cstdio>
#include <regex>
#include <set>
#include <sstream>
#ifndef _WIN32
#include <sys/wait.h>
#include <unistd.h>
#endif

extern "C" const char *cago_path(void);
namespace fs = std::filesystem;
using namespace std;
using Path = fs::path;

void require(bool ok, string msg) {
  if (!ok) throw runtime_error(msg);
}

string read_file(Path path) {
  ifstream in(path);
  require(in.good(), "cannot read " + path.generic_string());
  return {istreambuf_iterator<char>(in), {}};
}

void write_file(Path path, string data) {
  require(!fs::is_symlink(path), "refusing symlink");
  ofstream out(path, ios::binary);
  out << data;
  out.close();
  require(out.good(), "cannot write " + path.generic_string());
}

void validate(string name) {
  require(regex_match(name, regex("[A-Za-z][A-Za-z0-9_-]*")), "invalid package name");
}

void init(string name, bool create) {
  validate(name);
  if (create) {
    require(fs::create_directory(name), "project already exists");
    fs::current_path(name);
  }
  require(!fs::exists("Cago.toml") && !fs::exists("src/main.cpp") && !fs::is_symlink("src") &&
              !fs::is_symlink("tests") && (!fs::exists("tests") || fs::is_directory("tests")) &&
              !fs::is_symlink("tests/example.cpp"),
          "project already exists or unsafe directory");
  fs::create_directory("src");
  write_file("Cago.toml", "[package]\nname = \"" + name + "\"\nedition = \"c++20\"\n");
  write_file("src/main.cpp", "#include <cstdio>\n\nint main() { std::puts(\"Hello, Cago!\"); }\n");
  if (!fs::exists("tests")) fs::create_directory("tests");
  if (!fs::exists("tests/example.cpp")) {
    write_file("tests/example.cpp", "#include <cago/test.hpp>\n\nTEST_CASE(\"addition\") { CHECK(1 + 2 == 3); }\n");
  }
  if (!fs::exists(".gitignore")) write_file(".gitignore", "/target/\n");
}

void checkout(string url, string rev, Path dest) {
  require(regex_match(url, regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+")), "expected HTTPS git URL");
  require(regex_match(rev, regex("[a-f0-9]{40}")), "expected full git rev");
  // Keep Git arguments out of the shell program and reject dirty cached sources.
  [[maybe_unused]] const char *script = R"SH(
set -eu
export GIT_TERMINAL_PROMPT=0 GIT_ALLOW_PROTOCOL=https
if [ ! -d "$3" ]; then
  [ "${CAGO_OFFLINE:-0}" != 1 ] || { echo "git dependency unavailable offline" >&2; exit 1; }
  mkdir -p target/git
  tmp=$(mktemp -d target/git/tmp.XXXXXX)
  trap 'rm -rf "$tmp"' EXIT
  git init -q "$tmp"
  git -C "$tmp" remote add origin "$1"
  git -C "$tmp" fetch -q --depth=1 origin "$2"
  git -C "$tmp" checkout -q --detach "$2"
  [[ ! -d "$3" ]] || exit 1
  mv "$tmp" "$3"
fi
test -d "$3/.git" && test ! -L "$3/.git" || exit 1
test "$(git -C "$3" config --get remote.origin.url)" = "$1"
test "$(git -C "$3" rev-parse HEAD)" = "$2"
dirty=$(git -C "$3" status --porcelain --ignored --untracked-files=all)
test -z "$dirty"
)SH";
#ifdef _WIN32
  require(SetEnvironmentVariableW(L"GIT_TERMINAL_PROMPT", L"0") &&
          SetEnvironmentVariableW(L"GIT_ALLOW_PROTOCOL", L"https"), "cannot configure Git");
  auto git = [](const Path &dir, vector<string> args) {
    vector<string> cmd{"git", "-C", dir.generic_string()};
    cmd.insert(cmd.end(), args.begin(), args.end());
    string result;
    require(!win::run(cmd, &result), "Git command failed: " + args.front());
    while (!result.empty() && (result.back() == '\r' || result.back() == '\n')) result.pop_back();
    return result;
  };
  if (!fs::exists(dest)) {
    require(!getenv("CAGO_OFFLINE") || string(getenv("CAGO_OFFLINE")) != "1", "git dependency unavailable offline");
    fs::create_directories(dest.parent_path());
    quality::Scratch tmp;
    Path repo = tmp.path / "repo";
    fs::create_directory(repo);
    git(repo, {"init", "-q"});
    git(repo, {"remote", "add", "origin", url});
    git(repo, {"fetch", "-q", "--depth=1", "origin", rev});
    git(repo, {"checkout", "-q", "--detach", rev});
    fs::rename(repo, dest);
  }
  require(!fs::is_symlink(dest / ".git") && fs::is_directory(dest / ".git") &&
          git(dest, {"config", "--get", "remote.origin.url"}) == url &&
          git(dest, {"rev-parse", "HEAD"}) == rev &&
          git(dest, {"status", "--porcelain", "--ignored", "--untracked-files=all"}).empty(),
          "unverified or dirty Git dependency: " + url);
#else
  pid_t pid = fork();
  require(pid >= 0, "fork failed");
  if (!pid) {
    execl("/bin/bash", "bash", "-c", script, "git", url.c_str(), rev.c_str(), dest.c_str(), nullptr);
    _exit(127);
  }
  int status;
  require(waitpid(pid, &status, 0) == pid && status == 0, "cannot fetch or verify " + url);
#endif
}

#include "testkit.hpp"
using Version = array<unsigned long long, 3>;

Version parse_version(const string &text) {
  static const regex stable(R"((0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*))");
  smatch parts;
  require(regex_match(text, parts, stable), "expected stable X.Y.Z version: " + text);
  return {stoull(parts[1]), stoull(parts[2]), stoull(parts[3])};
}

bool matches(const string &req, Version candidate) {
  if (req == "*") return true;
  if (req.empty()) return false;
  if (req.front() != '^' && req.front() != '~') return candidate == parse_version(req);
  auto floor = parse_version(req.substr(1));
  if (candidate < floor || candidate[0] != floor[0]) return false;
  if (req.front() == '~') return candidate[1] == floor[1];
  if (floor[0]) return true;
  if (floor[1]) return candidate[1] == floor[1];
  return candidate == floor;
}

const char *public_index =
#include "target/native/index.inc"
;

const char *registry_env() {
  const char *file = getenv("CAGO_REGISTRY");
  return (file && *file) ? file : nullptr;
}

toml::table load_catalog(const string &name, bool is_recipe) {
  if (const char *file = registry_env()) {
    auto custom = toml::parse_file(file);
    if (is_recipe ? custom["recipes"][name].is_table() : custom[name].is_table()) return custom;
  } else if (fs::exists("Cago.registry.toml")) {
    auto custom = toml::parse_file("Cago.registry.toml");
    if (is_recipe ? custom["recipes"][name].is_table() : custom[name].is_table()) return custom;
  }
  return toml::parse(string_view(public_index));
}

Path archive_source(string url, string sum, string prefix, string files) {
  [[maybe_unused]] const char *script = R"SH(
set -euo pipefail
mkdir -p target/amalgamation
tmp=$(mktemp -d target/amalgamation/tmp.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
zip=target/amalgamation/$2.zip
if [[ ! -f $zip ]]; then
  [[ ${CAGO_OFFLINE:-0} != 1 ]] || { echo 'ZIP unavailable offline' >&2; exit 1; }
  curl -q --proto '=https' --proto-redir '=https' --retry 2 -fsSL "$1" -o "$tmp/pkg"
  zip=$tmp/pkg
fi
[[ $(openssl dgst -sha3-256 -r "$zip" | cut -d' ' -f1) == "$2" ]] || { echo 'ZIP checksum mismatch' >&2; exit 1; }
if [[ $zip == "$tmp/pkg" ]]; then
  [[ ! -d "target/amalgamation/$2.zip" ]] || exit 1
  mv "$zip" "target/amalgamation/$2.zip"
  zip=target/amalgamation/$2.zip
fi
mkdir -p "$3"
for file in $5; do
  unzip -p "$zip" "$4/$file" > "$tmp/$file"
  [[ ! -L "$3/$file" ]] || exit 1
  if [[ -e "$3/$file" ]]; then
    cmp "$tmp/$file" "$3/$file" || exit 1
  else
    [[ ! -d "$3/$file" ]] || exit 1
    mv "$tmp/$file" "$3/$file"
  fi
done
)SH";
  Path dest = Path("target/amalgamation") / sum;
  require(!fs::is_symlink("target/amalgamation") && !fs::is_symlink(dest), "ZIP cache symlink");
#ifdef _WIN32
  fs::create_directories(dest);
  quality::Scratch tmp;
  Path cache = dest.parent_path() / (sum + ".zip");
  require(!fs::is_symlink(cache), "ZIP cache symlink");
  bool fetch = !fs::exists(cache);
  Path pkg = fetch ? tmp.path / "download.zip" : cache;
  if (fetch) {
    require(!getenv("CAGO_OFFLINE") || string(getenv("CAGO_OFFLINE")) != "1", "ZIP unavailable offline");
    require(!win::run({"curl", "-q", "--proto", "=https", "--retry", "2", "-fsSL", url,
                       "-o", pkg.generic_string()}), "cannot download ZIP");
  }
  auto bytes = quality::load(pkg, 64u << 20);
  BCRYPT_ALG_HANDLE provider = nullptr;
  require(BCryptOpenAlgorithmProvider(&provider, L"SHA3-256", nullptr, 0) == 0,
          "ZIP recipes require Windows SHA3-256 support");
  unsigned char hash[32];
  auto status = BCryptHash(provider, nullptr, 0, reinterpret_cast<PUCHAR>(bytes.data()),
                           static_cast<ULONG>(bytes.size()), hash, sizeof(hash));
  BCryptCloseAlgorithmProvider(provider, 0);
  require(status == 0, "ZIP digest failed");
  string digest;
  constexpr char hex[] = "0123456789abcdef";
  for (auto byte : hash) {
    digest += hex[byte >> 4];
    digest += hex[byte & 15];
  }
  require(digest == sum, "ZIP checksum mismatch");
  if (fetch) fs::rename(pkg, cache);
  istringstream entries(files);
  for (string file; entries >> file;) {
    string contents;
    require(!win::run({"tar", "-xOf", cache.generic_string(), prefix + "/" + file}, &contents),
            "cannot extract " + file);
    Path out = dest / file;
    require(!fs::is_symlink(out), "ZIP source symlink");
    if (fs::exists(out)) {
      require(quality::load(out, 16777216) == contents, "modified ZIP source: " + file);
    } else {
      write_file(tmp.path / file, contents);
      fs::rename(tmp.path / file, out);
    }
  }
#else
  pid_t pid = fork();
  require(pid >= 0, "fork failed");
  if (!pid) {
    execl("/bin/bash", "bash", "-c", script, "archive", url.c_str(), sum.c_str(), dest.c_str(), prefix.c_str(), files.c_str(), nullptr);
    _exit(127);
  }
  int status;
  require(waitpid(pid, &status, 0) == pid && status == 0, "cannot verify source ZIP");
#endif
  return dest;
}

struct Resolver {
  map<string, Path> packages;
  set<Path> active;
  string edition;
  ostringstream lock, rows;
  bool writing;
  string suite;
  set<string> kits;
  map<string, string> header_roots;

  set<string> compiled;

  set<string> resolving, outputs;
  vector<string> link_order;
  map<string, string> resolved;
  string root_name;
  map<string, string> node_label;
  map<string, vector<string>> tree_edges;

  void walk_tree(const string &node, const string &prefix, set<string> &expanded) const {
    auto it = tree_edges.find(node);
    if (it == tree_edges.end()) return;
    const auto &kids = it->second;
    for (size_t i = 0; i < kids.size(); ++i) {
      bool last = (i + 1 == kids.size());
      const string &child = kids[i];
      bool dup = !expanded.insert(child).second;
      auto lit = node_label.find(child);
      string label = lit != node_label.end() ? lit->second : child;
      cout << prefix << (last ? "`-- " : "|-- ") << label << (dup ? " (*)" : "") << "\n";
      if (!dup) walk_tree(child, prefix + (last ? "    " : "|   "), expanded);
    }
  }

  void print_tree() const {
    auto it = node_label.find(root_name);
    cout << (it != node_label.end() ? it->second : root_name) << "\n";
    set<string> expanded;
    expanded.insert(root_name);
    walk_tree(root_name, "", expanded);
  }

  void library(string name, const toml::table *requested) {
    validate(name);
    auto catalog = load_catalog(name, true);
    auto recipe = catalog["recipes"][name].as_table();
    require(recipe, "missing recipe " + name);
    string ver = requested ? (*requested)["version"].value_or(string{}) : catalog[name]["latest"].value_or(string{});
    auto release = catalog[name][ver].as_table();
    require(release && (*release)["recipe"].value_or(string{}) == name, "unknown compiled recipe");
    parse_version(ver);
    if (requested) {
      auto spec = *requested;
      spec.erase("version");
      if (spec.contains("requirement")) {
        auto req = spec["requirement"].value_or(string{});
        require(matches(req, parse_version(ver)), "recipe version outside requirement");
        lock << "requirement = \"" << req << "\"\n";
        spec.erase("requirement");
      }
      require(spec == *release, "compiled recipe pin mismatch");
    }
    require(resolving.insert(name).second, "recipe cycle: " + name);
    auto list = [&](string key) {
      vector<string> result;
      if (recipe->contains(key)) {
        auto arr = (*recipe)[key].as_array();
        require(arr, "expected recipe array: " + key);
        set<string> seen;
        for (auto &item : *arr) {
          auto s = item.value_or(string{});
          require(!s.empty() && seen.insert(s).second, "invalid or duplicate entry: " + key);
          result.push_back(s);
        }
      }
      return result;
    };
    static const set<string> keys{"output","sources","include","defines","unix_defines","dependencies",
                                  "copy_header","header_name","zip_root","zip_files"};
    for (auto &&[key, value] : *recipe) {
      require(keys.count(string(key.str())), "unknown recipe key");
      require(value.is_string() || value.is_array(), "invalid recipe field");
    }
    auto field = [&](string key, string fallback = "") {
      if (!recipe->contains(key)) return fallback;
      auto value = (*recipe)[key].value_or(string{});
      require(!value.empty(), "missing string: " + key);
      return value;
    };
    auto safe = [](const string &s) {
      require(regex_match(s, regex("[A-Za-z0-9_][A-Za-z0-9_.-]*(/[A-Za-z0-9_][A-Za-z0-9_.-]*)*")), "unsafe recipe path");
    };
    string output = field("output");
    validate(output);
    auto sources = list("sources");
    require(!sources.empty(), "empty source list");
    for (auto &s : sources) {
      safe(s);
      require(Path(s).extension() == ".c", "expected C source");
    }
    string include = field("include", ".");
    if (include != ".") safe(include);
    auto children = list("dependencies");
    for (auto &child : children) validate(child);
    string url = (*release)["git"].value_or(string{});
    string rev = (*release)["rev"].value_or(string{});
    bool zip = release->contains("archive");
    if (zip) {
      url = (*release)["archive"].value_or(string{});
      rev = (*release)["sha3"].value_or(string{});
      require(regex_match(url, regex("https://[A-Za-z0-9.-]+/[A-Za-z0-9_./-]+")) &&
              regex_match(rev, regex("[a-f0-9]{64}")), "invalid ZIP pin");
    }
    ostringstream normalized;
    normalized << *recipe;
    auto identity = ver + "|" + url + "|" + rev + "|" + normalized.str();
    lock << "recipe = \"" << name << "\"\nversion = \"" << ver << "\"\n";
    if (zip) lock << "archive = \"" << url << "\"\nsha3 = \"" << rev << "\"\n";
    else lock << "git = \"" << url << "\"\nrev = \"" << rev << "\"\n";
    if (!compiled.insert(name).second) {
      require(resolved.at(name) == identity, "conflicting compiled recipe");
      resolving.erase(name);
      return;
    }
    require(!packages.count(name) && outputs.insert(output).second, "conflicting package or archive " + name);
    resolved[name] = identity;
    node_label[name] = name + " v" + ver + " (recipe)";
    lock << "[edge.build]\n" << normalized.str() << "\n";
    for (auto key : {"defines", "unix_defines"}) {
      for (auto &def : list(key)) {
        require(regex_match(def, regex("[A-Za-z_][A-Za-z0-9_]*(=[A-Za-z0-9_]+)?")), "invalid define");
        rows << key << " " << name << " " << def << "\n";
      }
    }
    Path dest = Path("target/git") / (name + "-" + rev);
    if (zip) {
      auto prefix = field("zip_root");
      safe(prefix);
      string files;
      for (auto &file : list("zip_files")) {
        safe(file);
        require(file.find('/') == string::npos, "expected flat ZIP file");
        files += file + " ";
      }
      require(!files.empty(), "missing zip files");
      dest = archive_source(url, rev, prefix, files);
    } else {
      require(!fs::is_symlink("target/git") && !fs::is_symlink(dest), "git cache symlink");
      checkout(url, rev, dest);
    }
    packages.emplace(name, fs::canonical(dest));
    auto checked = [&](const string &path) {
      Path item = dest;
      for (const auto &part : Path(path)) {
        item /= part;
        require(!fs::is_symlink(item), "recipe symlink");
      }
      return item;
    };
    require(fs::is_directory(checked(include)), "missing include directory");
    rows << "pinned " << checked(include).generic_string() << "\n";
    if (recipe->contains("copy_header") || recipe->contains("header_name")) {
      auto src = field("copy_header"), dst = field("header_name");
      safe(src);
      safe(dst);
      require(dst.find('/') == string::npos && Path(dst).extension() == ".h", "invalid config header");
      Path config = Path("target") / ("config-" + name + "-" + rev);
      require(!fs::is_symlink(config), "config symlink");
      fs::create_directories(config);
      auto header = config / dst;
      require(!fs::is_symlink(header), "header symlink");
      auto data = read_file(checked(src));
      if (!fs::exists(header) || read_file(header) != data) write_file(header, data);
      rows << "pinned " << config.generic_string() << "\n";
    }
    for (auto &file : sources) {
      auto path = checked(file);
      require(fs::is_regular_file(path), "missing recipe source " + file);
      rows << "vendor " << name << " " << path.generic_string() << "\n";
    }
    for (auto &child : children) {
      lock << "[[edge]]\nfrom = \"" << name << "\"\nname = \"" << child << "\"\n";
      tree_edges[name].push_back(child);
      library(child, nullptr);
    }
    resolving.erase(name);
    link_order.push_back(name + " " + output);
  }
  void add_headers(const string &name, const Path &dest, const string &dir) {
    require(dir == "." || regex_match(dir, regex("[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*")),
            "invalid header directory");
    Path root = dest;
    for (const auto &part : Path(dir)) {
      root /= part;
      require(!fs::is_symlink(root) && fs::is_directory(root), "missing or unsafe header directory");
    }
    for (auto it = fs::recursive_directory_iterator(root); it != fs::recursive_directory_iterator(); ++it) {
      require(!it->is_symlink(), "symlink in header package");
      if (it->path().filename() == ".git") it.disable_recursion_pending();
    }
    auto location = fs::canonical(root);
    require(packages.emplace(name, location).second || packages.at(name) == location,
            "conflicting header dependency " + name);
    require(header_roots.emplace(name, root.generic_string()).second || header_roots.at(name) == root.generic_string(),
            "conflicting header directory");
    lock << "headers = \"" << dir << "\"\n";
  }

  void emit_headers() {
    for (const auto &item : header_roots) rows << "system " << item.second << "\n";
    if (header_roots.count("fmt")) {
      rows << "define FMT_HEADER_ONLY\n";
      // Two fmt implementations in one translation unit can violate the ODR.
      if (header_roots.count("spdlog")) rows << "define SPDLOG_FMT_EXTERNAL\n";
    }
  }


  void scan(Path root, bool library, bool external) {
    static const set<string> units{".c", ".cpp", ".cc", ".cxx"};
    static const set<string> headers{".h", ".hpp", ".hxx", ".hh", ".inl"};
    static const regex suppression(R"(NOLINT|clang-format\s+off|#\s*pragma\s+(?:GCC|clang)\s+diagnostic\s+ignored)");
    for (string kind : {"src", "include", "tests", "examples", "properties", "fuzz", "benches"}) {
      if (library && kind != "src" && kind != "include") continue;
      Path dir = root / kind;
      require(!fs::is_symlink(dir), "symlink in sources");
      if (!fs::exists(dir)) continue;
      set<Path> files;
      for (auto &entry : fs::recursive_directory_iterator(dir)) {
        require(!entry.is_symlink(), "symlink in sources");
        if (entry.is_regular_file()) files.insert(entry.path());
      }
      for (auto &file : files) {
        string ext = file.extension().string();
        if (!units.count(ext) && !headers.count(ext)) continue;
        string path = file.lexically_relative(fs::current_path()).generic_string();
        require(regex_match(path, regex("[A-Za-z0-9_./-]+")), "unsupported path");
        auto source = read_file(file);
        require(!regex_search(source, suppression), "inline suppression forbidden: " + path);
        string role = headers.count(ext) ? "header" : kind;
        if (kind == "tests" || kind == "properties" || kind == "benches" || kind == "fuzz") {
          static const regex wrapper(R"re(#\s*include\s*[<"]cago/(test|mock|catch|bench|gtest|property)\.hpp[>"])re");
          smatch hit;
          bool wrapped = regex_search(source, hit, wrapper);
          bool callback = kind == "fuzz" && source.find("LLVMFuzzerTestOneInput") != string::npos;
          if (kind == suite) {
            if (callback) kits.insert("libfuzzer");
            if (wrapped && kits.insert(hit[1].str()).second) prepare_kit(hit[1].str(), rows);
          } else if (wrapped || callback || kind == "benches") {
            role = "deferred";
          }
        }
        if (role == "src" && file.stem() == "main") {
          require(!library, "library has a main entry");
          role = "main";
        }
        if (!(external && writing)) rows << role << " " << path << "\n";
      }
    }
  }

  void visit(Path root, string expected, Path boundary, bool external, const toml::table *candidate = nullptr) {
    root = fs::canonical(root);
    auto relative = root.lexically_relative(boundary);
    require(!relative.empty() && *relative.begin() != "..", "dependency outside project");
    require(active.insert(root).second, "dependency cycle");
    require(!fs::is_symlink(root / "Cago.toml"), "manifest symlink");
    auto doc = candidate ? *candidate : toml::parse_file((root / "Cago.toml").generic_string());
    auto pkg = doc["package"].as_table();
    auto deps = doc["dependencies"].as_table();
    require(pkg && pkg->size() == 2 && doc.size() == (deps ? 2u : 1u), "invalid manifest fields");
    string name = doc["package"]["name"].value_or(std::string{});
    string lang = doc["package"]["edition"].value_or(std::string{});
    validate(name);
    require(lang == "c++17" || lang == "c++20" || lang == "c++23", "invalid edition");
    if (expected.empty()) {
      edition = lang;
      root_name = name;
      node_label[name] = name + " (" + lang + ")";
      rows << name << " " << lang << "\n";
    } else require(name == expected && lang == edition, "dependency name or edition mismatch");
    if (!packages.emplace(name, root).second) {
      require(packages.at(name) == root, "ambiguous package " + name);
      active.erase(root);
      return;
    }
    string inc = (root / "include").lexically_relative(fs::current_path()).generic_string();
    require(inc.front() != '-' && regex_match(inc, regex("[A-Za-z0-9_./-]+")), "unsupported include path");
    rows << "include " << inc << "\n";
    scan(root, !expected.empty(), external);
    if (deps) for (auto &&[key, node] : *deps) {
      string dep(key.str());
      validate(dep);
      auto spec = node.as_table();
      require(spec, "invalid dependency");
      string path = (*spec)["path"].value_or(std::string{});
      string url = (*spec)["git"].value_or(std::string{});
      string rev = (*spec)["rev"].value_or(std::string{});
      lock << "[[edge]]\nfrom = \"" << name << "\"\nname = \"" << dep << "\"\n";
      tree_edges[name].push_back(dep);
      if (spec->contains("recipe")) {
        library(dep, spec);
        continue;
      }
      require(!compiled.count(dep), "conflicting package " + dep);
      if (spec->size() == 1 && regex_match(path, regex("[A-Za-z0-9_./-]+")) && path[0] != '/') {
        lock << "path = \"" << path << "\"\n";
        node_label.emplace(dep, dep + " (path: " + path + ")");
        visit(root / path, dep, boundary, external);
      } else {
        bool header_only = spec->contains("headers");
        size_t fields = header_only ? 3 : 2;
        require(!header_only || !spec->contains("subdir"), "choose headers or subdir");
        string subdir = (*spec)["subdir"].value_or(string{});
        if (!subdir.empty()) {
          require(regex_match(subdir, regex("[A-Za-z0-9_-]+(/[A-Za-z0-9_-]+)*")), "invalid Git subdirectory");
          lock << "subdir = \"" << subdir << "\"\n";
          ++fields;
        }
        if (spec->contains("version")) {
          auto version = (*spec)["version"].value_or(string{});
          auto parsed = parse_version(version);
          lock << "version = \"" << version << "\"\n";
          ++fields;
          if (spec->contains("requirement")) {
            string req = (*spec)["requirement"].value_or(string{});
            require(matches(req, parsed), "locked version outside requirement");
            lock << "requirement = \"" << req << "\"\n";
            ++fields;
          }
        }
        require(spec->size() == fields && !url.empty() && !rev.empty(), "expected path or git + rev");
        Path dest = Path("target/git") / (dep + "-" + rev);
        require(!fs::is_symlink("target/git") && !fs::is_symlink(dest), "git cache symlink");
        checkout(url, rev, dest);
        lock << "git = \"" << url << "\"\nrev = \"" << rev << "\"\n";
        if (spec->contains("version")) {
          node_label.emplace(dep, dep + " v" + (*spec)["version"].value_or(string{}) +
                                      " (git: " + rev.substr(0, 7) +
                                      (header_only ? ", headers)" : ")"));
        } else {
          node_label.emplace(dep, dep + " (git: " + rev.substr(0, 7) +
                                      (header_only ? ", headers" : "") + ")");
        }
        if (header_only) {
          add_headers(dep, dest, (*spec)["headers"].value_or(string{}));
        } else {
          visit(dest / subdir, dep, fs::canonical(dest), true);
        }
      }
    }
    active.erase(root);
  }
};

void workspace(int argc, char **argv) {
  require(argc >= 3, "missing workspace command");
  string cmd(argv[2]);
  require(cmd == "build" || cmd == "check" || cmd == "test" || cmd == "fmt" || cmd == "lint" ||
              cmd == "verify",
          "unsupported workspace command");
  auto doc = toml::parse_file("Cago.toml");
  auto members = doc["workspace"]["members"].as_array();
  require(members && !members->empty(), "missing workspace members");
  set<Path> seen;
  vector<Path> roots;
  for (auto &item : *members) {
    string path = item.value_or(string{});
    require(regex_match(path, regex("[a-zA-Z0-9_./-]+")) && path[0] != '/', "invalid member");
    Path root = fs::canonical(path);
    auto rel = root.lexically_relative(fs::current_path());
    require(!rel.empty() && rel != "." && *rel.begin() != ".." && seen.insert(root).second,
            "invalid or duplicate workspace member");
    require(!fs::is_symlink(root / "Cago.toml") && fs::is_regular_file(root / "Cago.toml"),
            "missing member manifest");
    roots.push_back(root);
  }
  for (int i = 3; i < argc; ++i)
    require(string(argv[i]) != "--workspace", "duplicate --workspace");
  const char *self = cago_path();
  for (auto &root : roots) {
    cerr << "cago: " << root << "\n";
#ifdef _WIN32
    vector<string> child{self};
    for (int i = 2; i < argc; ++i) child.push_back(argv[i]);
    if (int rc = win::run(child, nullptr, nullptr, 0, root.c_str())) exit(rc);
#else
    pid_t pid = fork();
    require(pid >= 0, "fork failed");
    if (!pid) {
      if (chdir(root.c_str())) _exit(1);
      execv(self, argv + 1);
      _exit(127);
    }
    int status;
    require(waitpid(pid, &status, 0) == pid, "wait failed");
    if (!WIFEXITED(status)) exit(128 + WTERMSIG(status));
    if (WEXITSTATUS(status)) exit(WEXITSTATUS(status));
#endif
  }
}

toml::table lookup(string name, string version) {
  auto index = load_catalog(name, false);
  auto entry = index[name];
  require(entry.is_table(), "unknown registry package: " + name);
  string req;
  if (version.empty()) version = entry["latest"].value_or(string{});
  else if (version == "*" || version.front() == '^' || version.front() == '~') {
    req = version;
    version.clear();
    Version best{};
    for (auto &&[key, node] : *entry.as_table()) {
      if (!node.is_table()) continue;
      string label(key.str());
      if (label.find_first_of("-+") != string::npos) continue;
      auto candidate = parse_version(label);
      if (matches(req, candidate) && (version.empty() || candidate > best)) {
        best = candidate;
        version = label;
      }
    }
    require(!version.empty(), "no matching release for " + req);
  }
  parse_version(version);
  auto release = entry[version].as_table();
  require(release && (release->contains("recipe") || (release->size() == ((release->contains("subdir") || release->contains("headers")) ? 3u : 2u) && release->contains("git") && release->contains("rev"))),
          "missing registry release");
  auto spec = *release;
  spec.insert("version", version);
  if (!req.empty()) spec.insert("requirement", req);
  return spec;
}

void edit(int argc, char **argv) {
  require(argc >= 3, "expected package name");
  string cmd(argv[1]), name(argv[2]);
  validate(name);
  require(!fs::is_symlink("Cago.toml") && !fs::is_symlink("Cago.lock"), "symlink in project metadata");
  auto doc = toml::parse_file("Cago.toml");
  if (!doc.contains("dependencies")) doc.insert("dependencies", toml::table{});
  auto deps = doc["dependencies"].as_table();
  require(deps, "invalid dependencies");
  bool present = deps->contains(name);
  if (cmd == "remove") {
    require(argc == 3 && present, "expected an existing dependency");
    deps->erase(name);
    if (deps->empty()) doc.erase("dependencies");
  } else {
    require(present == (cmd == "update"), "use add for new packages and update for existing ones");
    toml::table spec;
    string flag = argc > 3 ? argv[3] : "";
    if (argc == 5 && flag == "--path") {
      spec.insert("path", string(argv[4]));
    } else if ((argc == 7 || argc == 9) && flag == "--git" && string(argv[5]) == "--rev") {
      spec.insert("git", string(argv[4]));
      spec.insert("rev", string(argv[6]));
      if (argc == 9) {
        require(string(argv[7]) == "--headers", "expected --headers DIR");
        spec.insert("headers", string(argv[8]));
      }
    } else if (argc == 5 && flag == "--rev" && present) {
      require((*deps)[name]["git"].is_string() && !(*deps)[name]["recipe"].is_string(),
              "expected a git dependency");
      spec.insert("git", (*deps)[name]["git"].value_or(string{}));
      spec.insert("rev", string(argv[4]));
      for (const string field : {"headers", "subdir"}) {
        if ((*deps)[name][field].is_string())
          spec.insert(field, (*deps)[name][field].value_or(string{}));
      }
    } else {
      require(argc == 3 || (argc == 5 && flag == "--version"), "invalid dependency arguments");
      if (present) require((*deps)[name]["version"].is_string(), "give an explicit path or Git revision");
      string req = argc == 5 ? string(argv[4]) : (*deps)[name]["requirement"].value_or(string{});
      spec = lookup(name, req);
    }
    spec.is_inline(true);
    deps->insert_or_assign(name, std::move(spec));
  }
  Resolver r;
  r.writing = false;
  r.lock << "version = 1\n";
  r.visit(fs::current_path(), "", fs::current_path(), false, &doc);
  ostringstream output;
  output << doc << "\n";
  // Stage both files only after resolving the proposed graph.
  require(!fs::exists("Cago.toml.tmp") && !fs::exists("Cago.lock.tmp"), "pending metadata update");
  require(!fs::exists("Cago.lock") || fs::is_regular_file("Cago.lock"), "invalid lockfile");
  write_file("Cago.toml.tmp", output.str());
  write_file("Cago.lock.tmp", r.lock.str());
  fs::rename("Cago.toml.tmp", "Cago.toml");
  fs::rename("Cago.lock.tmp", "Cago.lock");
}


int run_tool(vector<string> cmd, bool private_clang) {
#ifdef _WIN32
  (void)private_clang;
  return win::run(cmd);
#else
  pid_t pid = fork();
  require(pid >= 0, "fork failed");
  if (!pid) {
    if (private_clang) {
      if (const char *root = getenv("CAGO_PRIVATE_TOOLS"); root && *root) {
        cmd[0] = string(root) + "/usr/bin/" + cmd[0];
#if defined(__aarch64__)
        string libs = string(root) + "/usr/lib/aarch64-linux-gnu";
#else
        string libs = string(root) + "/usr/lib/x86_64-linux-gnu";
#endif
        if (setenv("LD_LIBRARY_PATH", libs.c_str(), 1)) _exit(126);
      }
    }
    vector<char *> av;
    for (auto &a : cmd) av.push_back(a.data());
    av.push_back(nullptr);
    execvp(av[0], av.data());
    perror(av[0]);
    _exit(127);
  }
  int status;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno == EINTR) continue;
    throw runtime_error("wait failed");
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
#endif
}

int tidy_unit(int argc, char **argv) {
  require(argc >= 9 && string(argv[7]) == "--", "invalid tidy arguments");
  string stamp(argv[1]), depfile(argv[2]), input(argv[3]), lang(argv[4]), zig(argv[5]),
      tidy_bin(argv[6]);
  require(regex_match(stamp, regex("target/[A-Za-z0-9_./-]+")) && stamp.find("..") == string::npos,
          "invalid tidy stamp");
  require(depfile == stamp + ".d", "invalid tidy depfile");
  Path walk;
  for (const auto &part : Path(stamp)) {
    walk /= part;
    require(!fs::is_symlink(walk), "tidy symlink");
  }
  require(!fs::is_symlink(depfile) && !fs::is_symlink(input), "tidy symlink");
  require(!input.empty() && input[0] != '-', "invalid tidy input");
  require(lang == "-xc" || lang == "-xc++" || lang == "-xc-header" || lang == "-xc++-header",
          "invalid tidy language");
  require(tidy_bin == "clang-tidy" || tidy_bin == "clang-tidy-18", "invalid tidy binary");
  int sep2 = 8;
  while (sep2 < argc && string(argv[sep2]) != "--") ++sep2;
  require(sep2 < argc, "missing dep flags separator");
  vector<string> tidy_cmd{
      tidy_bin,
      "--config={}",
      "--checks=-*,clang-diagnostic-*,clang-analyzer-*,bugprone-*,performance-*,modernize-use-nullptr",
      "--warnings-as-errors=*",
      "--header-filter=.*",
      input,
      "--",
      lang};
  for (int i = 8; i < sep2; ++i) tidy_cmd.push_back(argv[i]);
  auto cleanup = [&]() {
    error_code ec;
    fs::remove(stamp, ec);
    fs::remove(depfile, ec);
  };
  if (int rc = run_tool(tidy_cmd, true)) {
    cleanup();
    return rc;
  }
  bool is_c = (lang == "-xc" || lang == "-xc-header");
  vector<string> dep_cmd{zig, is_c ? "cc" : "c++", "-MM", "-MT", stamp, "-MF", depfile, lang};
  for (int i = sep2 + 1; i < argc; ++i) dep_cmd.push_back(argv[i]);
  dep_cmd.push_back(input);
  if (int rc = run_tool(dep_cmd, false)) {
    cleanup();
    return rc;
  }
  write_file(stamp, "ok\n");
  return 0;
}

int run_tool_capture(vector<string> cmd, bool private_tool, string &out) {
#ifdef _WIN32
  (void)private_tool;
  return win::run(cmd, &out);
#else
  int fds[2];
  require(pipe(fds) == 0, "pipe failed");
  pid_t pid = fork();
  if (pid < 0) {
    close(fds[0]);
    close(fds[1]);
    throw runtime_error("fork failed");
  }
  if (!pid) {
    close(fds[0]);
    if (dup2(fds[1], STDOUT_FILENO) < 0) _exit(126);
    close(fds[1]);
    if (private_tool) {
      if (const char *root = getenv("CAGO_PRIVATE_TOOLS"); root && *root) {
        cmd[0] = string(root) + "/usr/bin/" + cmd[0];
#if defined(__aarch64__)
        string libs = string(root) + "/usr/lib/aarch64-linux-gnu";
#else
        string libs = string(root) + "/usr/lib/x86_64-linux-gnu";
#endif
        if (setenv("LD_LIBRARY_PATH", libs.c_str(), 1)) _exit(126);
      }
    }
    vector<char *> av;
    for (auto &a : cmd) av.push_back(a.data());
    av.push_back(nullptr);
    execvp(av[0], av.data());
    perror(av[0]);
    _exit(127);
  }
  close(fds[1]);
  out.clear();
  constexpr size_t kMaxCapture = 64u << 20;
  char buf[8192];
  for (;;) {
    ssize_t n = read(fds[0], buf, sizeof(buf));
    if (n > 0) {
      if (out.size() + static_cast<size_t>(n) > kMaxCapture) {
        close(fds[0]);
        int ignored;
        while (waitpid(pid, &ignored, 0) < 0 && errno == EINTR) {}
        throw runtime_error("captured output too large");
      }
      out.append(buf, static_cast<size_t>(n));
    } else if (n == 0) break;
    else if (errno != EINTR) {
      close(fds[0]);
      int ignored;
      while (waitpid(pid, &ignored, 0) < 0 && errno == EINTR) {}
      throw runtime_error("read failed");
    }
  }
  close(fds[0]);
  int status;
  while (waitpid(pid, &status, 0) < 0) {
    if (errno == EINTR) continue;
    throw runtime_error("wait failed");
  }
  return WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
#endif
}

static string json_escape(const string &s) {
  string out;
  for (unsigned char c : s) {
    if (c == '\\') out += "\\\\";
    else if (c == '"') out += "\\\"";
    else if (c == '\n') out += "\\n";
    else if (c == '\r') out += "\\r";
    else if (c == '\t') out += "\\t";
    else if (c < 0x20) {
      char buf[7];
      snprintf(buf, sizeof(buf), "\\u%04x", c);
      out += buf;
    } else out += static_cast<char>(c);
  }
  return out;
}

static string xml_escape(const string &s) {
  string out;
  for (char c : s) {
    if (c == '&') out += "&amp;";
    else if (c == '<') out += "&lt;";
    else if (c == '>') out += "&gt;";
    else if (c == '"') out += "&quot;";
    else if (c == '\'') out += "&apos;";
    else out += c;
  }
  return out;
}

static string rewrite_compdb(const string &db) {
  string out;
  out.reserve(db.size());
  size_t pos = 0;
  const string key = "\"command\":";
  while (pos < db.size()) {
    size_t hit = db.find(key, pos);
    if (hit == string::npos) {
      out.append(db, pos, string::npos);
      break;
    }
    size_t p = hit + key.size();
    while (p < db.size() && db[p] == ' ') ++p;
    if (p >= db.size() || db[p] != '"') {
      out.append(db, pos, p - pos);
      pos = p;
      continue;
    }
    ++p;
    out.append(db, pos, p - pos);
    size_t tok_end = p;
    while (tok_end < db.size() && db[tok_end] != ' ' && db[tok_end] != '"') ++tok_end;
    if (tok_end > p && db.compare(tok_end, 5, " c++ ") == 0) {
      out += "clang++ ";
      pos = tok_end + 5;
    } else if (tok_end > p && db.compare(tok_end, 4, " cc ") == 0) {
      out += "clang ";
      pos = tok_end + 4;
    } else {
      pos = p;
    }
  }
  return out;
}

static Path unique_tmp(const Path &dir, const string &prefix) {
#ifdef _WIN32
  unsigned long pid = static_cast<unsigned long>(GetCurrentProcessId());
#else
  unsigned long pid = static_cast<unsigned long>(getpid());
#endif
  return dir / (prefix + "." + to_string(pid) + ".tmp");
}

struct PathCleanup {
  Path path;
  bool recursive;
  bool active;
  ~PathCleanup() {
    if (!active) return;
    error_code ec;
    if (recursive) fs::remove_all(path, ec);
    else fs::remove(path, ec);
  }
};

static int common_task(int argc, char **argv) {
  require(argc >= 2, "missing task operation");
  string op(argv[1]);
  if (op == "path") {
    require(argc == 3, "invalid path arguments");
    require(regex_match(string(argv[2]), regex("([A-Za-z]:/)?[a-zA-Z0-9_./+-]+")),
            "unsupported Zig path");
    return 0;
  }
  if (op == "sdk") {
    require(argc == 3, "invalid sdk arguments");
    require(regex_match(string(argv[2]), regex("[a-zA-Z0-9_./+-]+")), "unsupported SDK path");
    return 0;
  }
  if (op == "mkdir") {
    require(argc == 3, "invalid mkdir arguments");
    Path p(argv[2]), walk;
    for (const auto &part : p) {
      walk /= part;
      require(fs::symlink_status(walk).type() != fs::file_type::symlink, "refusing symlink");
    }
    fs::create_directories(p);
    return 0;
  }
  if (op == "validate") {
    require(argc == 4, "invalid validate arguments");
    for (int i : {2, 3}) {
      string s(argv[i]);
      require(regex_match(s, regex("[0-9]{1,10}")) && stoull(s) > 0 &&
                  stoull(s) <= (i == 2 ? 10000ULL : 4294967295ULL),
              "invalid cases or seed");
    }
    return 0;
  }
  if (op == "verify") {
    for (string sub : {"build", "test", "pbt", "fuzz"}) {
      if ((sub == "pbt" && !fs::is_directory("properties")) ||
          (sub == "fuzz" && !fs::is_directory("fuzz")))
        continue;
      vector<string> child{cago_path(), sub};
      for (int i = 2; i < argc; ++i) child.emplace_back(argv[i]);
      if (int rc = run_tool(child, false)) return rc;
    }
    return 0;
  }
  if (op == "rapid") {
    require(argc >= 4, "invalid rapid arguments");
    string params = "seed=" + string(argv[2]) + " max_success=" + string(argv[3]);
#ifdef _WIN32
    require(SetEnvironmentVariableW(L"RC_PARAMS", win::wide(params).c_str()),
            "cannot set RC_PARAMS");
#else
    require(setenv("RC_PARAMS", params.c_str(), 1) == 0, "cannot set RC_PARAMS");
#endif
    for (int i = 4; i < argc; ++i) {
      if (int rc = run_tool({argv[i]}, false)) return rc;
    }
    return 0;
  }
  if (op == "db") {
    require(argc == 6, "invalid db arguments");
    string db;
    if (int rc = run_tool_capture(
            {"ninja", "-f", argv[2], "-t", "compdb", "compile", "c_compile", "vendor"}, true, db))
      return rc;
    db = rewrite_compdb(db);
    bool local = string(argv[4]).empty();
    Path base = local ? Path(".") : Path(argv[3]);
    Path dest = base / "compile_commands.json";
    Path stamp = "target/.cago-compdb-copy";
    auto dest_st = fs::symlink_status(dest);
    if (local && dest_st.type() != fs::file_type::not_found) {
      auto stamp_st = fs::symlink_status(stamp);
      bool managed = dest_st.type() == fs::file_type::regular &&
                     stamp_st.type() == fs::file_type::regular &&
                     read_file(dest) == read_file(stamp);
      if (!managed) {
        cerr << "cago: preserving unmanaged compile_commands.json\n";
        return string(argv[5]) == "compdb" ? 1 : 0;
      }
    }
    require(dest_st.type() != fs::file_type::directory &&
                dest_st.type() != fs::file_type::symlink,
            "invalid compile_commands.json");
    if (local) {
      require(fs::symlink_status(stamp).type() != fs::file_type::symlink, "compdb stamp symlink");
      PathCleanup stamp_tmp{unique_tmp("target", ".cago-compdb-copy"), false, true};
      write_file(stamp_tmp.path, db);
      fs::rename(stamp_tmp.path, stamp);
      stamp_tmp.active = false;
    }
    PathCleanup dest_tmp{unique_tmp(base, ".compile_commands.json"), false, true};
    write_file(dest_tmp.path, db);
    fs::rename(dest_tmp.path, dest);
    dest_tmp.active = false;
    return 0;
  }
  if (op == "report") {
    require(argc >= 3 && (argc - 3) % 2 == 0, "invalid report arguments");
    string profile(argv[2]);
    require(fs::symlink_status("target/reports").type() != fs::file_type::symlink,
            "report symlink");
    fs::create_directories("target/reports");
    bool coverage = (profile == "coverage");
    Path prof_dir = "target/reports/.profraw";
    PathCleanup prof_guard{prof_dir, true, false};
    if (coverage) {
      auto pst = fs::symlink_status(prof_dir);
      require(pst.type() != fs::file_type::symlink, "profraw symlink");
      if (pst.type() != fs::file_type::not_found) fs::remove_all(prof_dir);
      fs::create_directories(prof_dir);
      prof_guard.active = true;
    }
    ostringstream json, cases, xml;
    int status = 0, failures = 0;
    size_t total = static_cast<size_t>((argc - 3) / 2);
    json << "[";
    for (int i = 3; i + 1 < argc; i += 2) {
      string exe(argv[i]), src(argv[i + 1]);
#ifndef _WIN32
      if (coverage) {
        string pf = (prof_dir / ("t" + to_string((i - 3) / 2) + "-%p.profraw")).generic_string();
        require(setenv("LLVM_PROFILE_FILE", pf.c_str(), 1) == 0, "cannot set LLVM_PROFILE_FILE");
      }
#endif
      int rc = run_tool({exe}, false);
      json << (i == 3 ? "" : ",") << "{\"executable\":\"" << json_escape(exe)
           << "\",\"source\":\"" << json_escape(src) << "\",\"exit\":" << rc << "}";
      cases << "<testcase name=\"" << xml_escape(exe) << "\" file=\"" << xml_escape(src) << "\">";
      if (rc) {
        if (!status) status = rc;
        ++failures;
        cases << "<failure message=\"exit " << rc << "\"/>";
      }
      cases << "</testcase>\n";
    }
    xml << "<testsuite tests=\"" << total << "\" failures=\"" << failures << "\">\n"
        << cases.str() << "</testsuite>\n";
    PathCleanup jtmp{unique_tmp("target/reports", ".results.json"), false, true};
    PathCleanup xtmp{unique_tmp("target/reports", ".junit.xml"), false, true};
    write_file(jtmp.path, json.str() + "]\n");
    write_file(xtmp.path, xml.str());
    auto jst = fs::symlink_status("target/reports/results.json");
    auto xst = fs::symlink_status("target/reports/junit.xml");
    require(jst.type() != fs::file_type::symlink && jst.type() != fs::file_type::directory,
            "invalid results.json");
    require(xst.type() != fs::file_type::symlink && xst.type() != fs::file_type::directory,
            "invalid junit.xml");
    fs::rename(jtmp.path, "target/reports/results.json");
    jtmp.active = false;
    fs::rename(xtmp.path, "target/reports/junit.xml");
    xtmp.active = false;
    if (coverage && status == 0) prof_guard.active = false;
    return status;
  }
  throw runtime_error("unknown task: " + op);
}

extern "C" int cago_manifest(int argc, char **argv) try {
  require(argc >= 2, "missing command");
  require(!fs::is_symlink("target"), "target symlink");
  string cmd(argv[1]);
  if (cmd == "__tidy") return tidy_unit(argc - 1, argv + 1);
  if (cmd == "__task") return common_task(argc - 1, argv + 1);
  if (cmd == "quality") return quality::run(argc - 1, argv + 1);
  if (cmd == "workspace") {
    workspace(argc, argv);
    return 0;
  }
  if (cmd == "add" || cmd == "update" || cmd == "remove") {
    edit(argc, argv);
    return 0;
  }
  require(argc == 4, "invalid arguments");
  string opt(argv[2]);
  if (cmd == "new") init(opt, true);
  else if (cmd == "init") init(fs::current_path().filename().string(), false);
  else if (cmd == "clean") {
    require(fs::exists("Cago.toml") && !fs::is_symlink("Cago.toml"), "missing Cago.toml");
    auto st = fs::symlink_status("target");
    require(st.type() != fs::file_type::symlink, "target symlink");
    if (st.type() != fs::file_type::not_found) {
      require(st.type() == fs::file_type::directory, "target is not a directory");
      fs::remove_all("target");
    }
  } else if (cmd == "tree") {
    Resolver r;
    r.writing = false;
    r.lock << "version = 1\n";
    r.visit(fs::current_path(), "", fs::current_path(), false);
    require(!fs::is_symlink("Cago.lock"), "lockfile symlink");
    if (string(argv[3]) == "locked") {
      require(read_file("Cago.lock") == r.lock.str(), "stale Cago.lock");
    }
    r.print_tree();
  } else if (cmd == "graph") {
    require(regex_match(opt, regex("target/[A-Za-z0-9_./-]+")) && opt.find("..") == string::npos,
            "invalid graph path");
    write_file(opt, argv[3]);
  } else {
    Resolver r;
    if (cmd == "pbt" && opt == "rapid") r.kits.insert("property");
    r.suite = cmd == "bench" ? "benches" : cmd == "pbt" ? "properties" :
              cmd == "fuzz" ? "fuzz" : (cmd == "test" || cmd == "mutate") ? "tests" : "";
    r.writing = cmd == "fmt" && opt.empty();
    r.lock << "version = 1\n";
    r.visit(fs::current_path(), "", fs::current_path(), false);
    require(!fs::is_symlink("Cago.lock"), "lockfile symlink");
    if (string(argv[3]) == "locked") {
      require(read_file("Cago.lock") == r.lock.str(), "stale Cago.lock");
    } else if (!fs::exists("Cago.lock") || read_file("Cago.lock") != r.lock.str()) {
      require(!fs::exists("Cago.lock.tmp"), "lock update in progress");
      write_file("Cago.lock.tmp", r.lock.str());
      fs::rename("Cago.lock.tmp", "Cago.lock");
    }
    if (cmd == "pbt" && opt == "rapid") prepare_kit("property", r.rows);
    r.emit_headers();
    for (auto it = r.link_order.rbegin(); it != r.link_order.rend(); ++it) r.rows << "archive " << *it << "\n";
    cout << r.rows.str();
    for (auto &kit : r.kits) cout << "kit " << kit << "\n";
  }
  return 0;
} catch (const exception &e) {
  cerr << "cago: " << e.what() << "\n";
  return 1;
}

#ifdef _WIN32
static int windows_task(vector<string> args, string &text) {
  const auto &op = args.at(1);
  if (op == "tools") {
    vector<string> tools{"clang-format", "clang-tidy"};
    if (args.at(2) == "setup") tools.push_back("clangd");
    for (auto &name : tools) {
      string version;
      smatch m;
      require(!win::run({name, "--version"}, &version) &&
              regex_search(version, m, regex("version +([0-9]+)")) && stoi(m[1]) >= 22,
              name + " 22 or newer required");
    }
    string ignored;
    return win::run({"ninja", "--version"}, &ignored);
  }
  if (op == "zig") {
    return win::run({"powershell.exe", "-NoProfile", "-NonInteractive", "-Command", R"PS(
$ErrorActionPreference='Stop'
$zig=Get-Command zig.exe -CommandType Application -ErrorAction SilentlyContinue
if ($zig -and ((& $zig.Source version) -eq '0.14.1')) { $zig.Source.Replace('\','/'); exit 0 }
if ($env:CAGO_WINDOWS_ARCH -eq 'ARM64') {
  $arch='aarch64'
  $hash='b5aac0ccc40dd91e8311b1f257717d8e3903b5fefb8f659de6d65a840ad1d0e7'
} else {
  $arch='x86_64'
  $hash='554f5378228923ffd558eac35e21af020c73789d87afeabf4bfd16f2e6feed2c'
}
$base=if ($env:XDG_CACHE_HOME) { Join-Path $env:XDG_CACHE_HOME cago } else { "$HOME/.cache/cago" }
$name="zig-$arch-windows-0.14.1"
$exe="$base/$name/zig.exe"
if (!(Test-Path -LiteralPath $exe)) {
  if ($env:CAGO_OFFLINE -eq '1') { throw 'Zig unavailable offline' }
  $tmp="$base/$([guid]::NewGuid())"
  [void][IO.Directory]::CreateDirectory($tmp)
  try {
    curl.exe -q -fsSL --proto '=https' --retry 2 "https://ziglang.org/download/0.14.1/$name.zip" -o "$tmp/pkg.zip"
    if ($LASTEXITCODE -or (Get-FileHash "$tmp/pkg.zip" -Algorithm SHA256).Hash -ne $hash) { throw 'Zig download or checksum failed' }
    tar.exe -xf "$tmp/pkg.zip" -C $tmp
    if ($LASTEXITCODE) { throw 'Zig extraction failed' }
    if (!(Test-Path -LiteralPath $exe)) { [IO.Directory]::Move("$tmp/$name","$base/$name") }
  } finally { Remove-Item -LiteralPath $tmp -Recurse -Force }
}
if ((& $exe version) -ne '0.14.1') { throw 'Wrong Zig version' }
$exe.Replace('\','/')
)PS"}, &text);
  }
  throw runtime_error("unknown Windows task");
}

extern "C" int cago_win_run(int argc, char **argv, char **output) try {
  string text;
  int code;
  if (string(argv[0]) == ":windows") {
    code = windows_task(vector<string>(argv, argv + argc), text);
  } else if (string(argv[0]) == ":manifest") {
    ostringstream result;
    auto original = cout.rdbuf();
    if (output) cout.rdbuf(result.rdbuf());
    code = cago_manifest(argc, argv);
    cout.rdbuf(original);
    text = result.str();
  } else {
    code = win::run(vector<string>(argv, argv + argc), output ? &text : nullptr);
  }
  if (output) {
    *output = _strdup(text.c_str());
    if (!*output) return 1;
  }
  return code;
} catch (const exception &e) {
  cerr << "cago: " << e.what() << "\n";
  return 1;
}
#endif
