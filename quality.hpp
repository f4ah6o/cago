#pragma once
#include <algorithm>
#include <random>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <regex>
#include <set>
#include <vector>
#ifdef _WIN32
#include "win.hpp"
#else
#include <sys/wait.h>
#include <unistd.h>
#endif

namespace quality {
namespace fs = std::filesystem;
using namespace std;

void check(bool ok, string why) {
  if (!ok) throw runtime_error(why);
}

string load(const fs::path &p, size_t limit = 1 << 22) {
  check(!fs::is_symlink(p) && fs::is_regular_file(p) && fs::file_size(p) <= limit,
        "unsupported input: " + p.generic_string());
  ifstream f(p, ios::binary);
  check(f.good(), "cannot read " + p.generic_string());
  return {istreambuf_iterator<char>(f), {}};
}

void save(const fs::path &p, const string &data) {
  check(!fs::is_symlink(p), "refusing symlink");
  ofstream f(p, ios::binary);
  f << data;
  f.close();
  check(f.good(), "cannot write " + p.generic_string());
}

int execute(vector<string> args, const string &input, unsigned seconds = 0) {
#ifdef _WIN32
  int rc = win::run(args, nullptr, &input, seconds);
#else
  FILE *stream = tmpfile();
  check(stream, "tmpfile failed");
  check(fwrite(input.data(), 1, input.size(), stream) == input.size(), "stdin write failed");
  rewind(stream);
  auto pid = fork();
  check(pid >= 0, "fork failed");
  if (!pid) {
    if (dup2(fileno(stream), STDIN_FILENO) < 0) _exit(126);
    if (seconds && setpgid(0, 0)) _exit(126);
    if (!seconds && !args.empty() && args[0] == "ninja") {
      if (const char *root = getenv("CAGO_PRIVATE_TOOLS"); root && *root) {
        args[0] = string(root) + "/usr/bin/ninja";
#if defined(__aarch64__)
        string libs = string(root) + "/usr/lib/aarch64-linux-gnu";
#else
        string libs = string(root) + "/usr/lib/x86_64-linux-gnu";
#endif
        if (setenv("LD_LIBRARY_PATH", libs.c_str(), 1)) _exit(126);
      }
    }
    vector<char *> av;
    for (auto &a : args) av.push_back(a.data());
    av.push_back(nullptr);
    execvp(av[0], av.data());
    _exit(127);
  }
  fclose(stream);
  int status;
  auto until = chrono::steady_clock::now() + chrono::seconds(seconds);
  bool timed_out = false;
  unsigned delay = 100;
  for (;;) {
    pid_t result = waitpid(pid, &status, seconds ? WNOHANG : 0);
    if (result == pid) break;
    if (result < 0 && errno == EINTR) continue;
    check(result == 0, "wait failed");
    if (chrono::steady_clock::now() >= until) {
      // A child may spawn helpers that keep the input or output descriptors open.
      kill(-pid, SIGKILL);
      kill(pid, SIGKILL);
      timed_out = true;
      seconds = 0;
    } else {
      usleep(delay);
      delay = min(delay * 2, 10000u);
    }
  }
  if (timed_out) return 124;
  int rc = WIFEXITED(status) ? WEXITSTATUS(status) : 128 + WTERMSIG(status);
#endif
  check(rc < 125 || rc > 127, "runner failed or reserved exit code 125..127");
  return rc;
}

struct Options {
  unsigned seed = 1, cases = 100, seconds = 2, limit = 32;
  string replay;
};

int trial(string exe, const string &data, const Options &opt) {
  return execute({exe}, data, opt.seconds);
}

string shorten(string data, bool numeric, const string &exe, int failure, const Options &opt) {
  int budget = 64;
  auto fails = [&](const string &s) { return --budget >= 0 && trial(exe, s, opt) == failure; };
  if (failure == 124 || failure == 137) return data;
  if (numeric) {
    long long x = stoll(data);
    if (x == 0 || fails("0\n")) return "0\n";
    long long low = 0;
    auto dist = [](long long a, long long b) -> unsigned long long {
      return a > b ? static_cast<unsigned long long>(a) - static_cast<unsigned long long>(b)
                   : static_cast<unsigned long long>(b) - static_cast<unsigned long long>(a);
    };
    while (budget > 0 && dist(x, low) > 1) {
      auto mid = low + (x - low) / 2;
      if (fails(to_string(mid) + "\n")) x = mid;
      else low = mid;
    }
    return to_string(x) + "\n";
  }
  for (size_t step = data.size(); step && budget > 0; step /= 2) {
    for (size_t pos = 0; pos + step <= data.size() && budget > 0;) {
      auto next = data;
      next.erase(pos, step);
      if (fails(next)) data = std::move(next);
      else pos += step;
    }
  }
  return data;
}

int generate(const string &mode, const vector<string> &tests, const Options &opt) {
  bool numeric = mode == "pbt";
  vector<string> corpus;
  if (!numeric && opt.replay.empty() && fs::exists("corpus")) {
    check(!fs::is_symlink("corpus"), "corpus symlink");
    set<fs::path> paths;
    for (auto &f : fs::directory_iterator("corpus")) {
      check(paths.size() < 256, "too many corpus files");
      paths.insert(f.path());
    }
    for (auto &p : paths) corpus.push_back(load(p, 4096));
  }
  for (auto &exe : tests) {
    mt19937 rng(opt.seed);
    vector<string> pool = corpus;
    for (unsigned i = 0; i < (opt.replay.empty() ? opt.cases : 1); ++i) {
      string data;
      if (!opt.replay.empty()) data = load(opt.replay, 4096);
      else if (numeric) {
        static const int edges[] = {0, 1, -1, 2147483647, -2147483647 - 1};
        auto x = i < 5 ? static_cast<long long>(edges[i]) : static_cast<long long>(rng()) - 2147483648LL;
        data = to_string(x) + "\n";
      } else if (i < corpus.size()) data = corpus[i];
      else {
        if (!pool.empty()) data = pool[rng() % pool.size()];
        if (i) {
          unsigned edits = 1 + rng() % 8;
          for (unsigned j = 0; j < edits; ++j) {
            auto op = rng() % 3;
            if (data.empty() || (op == 0 && data.size() < 4096)) {
              auto pos = rng() % (data.size() + 1);
              size_t avail = 4096 - data.size();
              size_t chunk = (rng() % 4 == 0) ? min<size_t>(avail, 1 + static_cast<size_t>(rng() % 32)) : 1;
              string add(chunk, '\0');
              for (char &ch : add) ch = static_cast<char>(rng() & 255);
              data.insert(pos, add);
            } else if (op == 1) data.erase(rng() % data.size(), 1);
            else {
              auto pos = rng() % data.size();
              data[pos] ^= 1 << (rng() % 8);
            }
          }
        }
      }
      int rc = trial(exe, data, opt);
      if (rc) {
        auto dir = fs::path("target") / mode;
        check(!fs::is_symlink(dir), "output symlink");
        fs::create_directories(dir);
        auto path = dir / (fs::path(exe).filename().generic_string() + "-" + to_string(opt.seed) + "-" + to_string(i) + ".input");
        if (opt.replay.empty()) {
          save(path.generic_string() + ".original", data);
          data = shorten(data, numeric, exe, rc, opt);
          save(path, data);
        } else path = opt.replay;
        cerr << mode << " failing=" << exe << " seed=" << opt.seed << " case=" << i
             << " exit=" << rc << " replay: cago " << mode << " --replay " << path << "\n";
        return 1;
      }
      if (!numeric && opt.replay.empty() && !data.empty() && data.size() <= 4096) {
        if (pool.size() < 64) pool.push_back(data);
        else if (rng() % 4 == 0) pool[rng() % pool.size()] = data;
      }
    }
    cout << mode << " PASS " << exe << " seed=" << opt.seed << " cases="
         << (opt.replay.empty() ? opt.cases : 1) << "\n";
  }
  return 0;
}

struct Scratch {
  fs::path path;
  Scratch() {
#ifdef _WIN32
    for (int i = 0; i < 32; ++i) {
      path = fs::path("target") / ("mutant." + to_string(random_device{}()));
      if (fs::create_directory(path)) return;
    }
    throw runtime_error("cannot create scratch");
#else
    char dir[] = "target/mutant.XXXXXX";
    check(mkdtemp(dir), "cannot create scratch");
    path = dir;
#endif
  }
  ~Scratch() { error_code ec; fs::remove_all(path, ec); }
};

void replace_all(string &s, const string &a, const string &b) {
  size_t pos = 0;
  while ((pos = s.find(a, pos)) != string::npos) {
    s.replace(pos, a.size(), b);
    pos += b.size();
  }
}

// A linear token walk avoids recursive regex matching on large strings and comments.
vector<size_t> operators(const string &s, size_t limit) {
  vector<size_t> result;
  for (size_t i = 0; i + 1 < s.size() && result.size() < limit;) {
    if (s.compare(i, 2, "//") == 0 || s[i] == '#') {
      auto end = s.find('\n', i);
      if (end == string::npos) break;
      i = end + 1;
      continue;
    }
    if (s.compare(i, 2, "/*") == 0) {
      auto end = s.find("*/", i + 2);
      if (end == string::npos) break;
      i = end + 2;
      continue;
    }
    if (s.compare(i, 2, "R\"") == 0) {
      auto open = s.find('(', i + 2);
      if (open == string::npos || open - i > 18) break;
      auto closing = ")" + s.substr(i + 2, open - i - 2) + "\"";
      auto end = s.find(closing, open + 1);
      if (end == string::npos) break;
      i = end + closing.size();
      continue;
    }
    if (s[i] == 39 || s[i] == '"') {
      char quote = s[i++];
      while (i < s.size()) {
        char ch = s[i++];
        if (ch == quote) break;
        if (ch == '\\' && i < s.size()) ++i;
      }
      continue;
    }
    auto op = s.substr(i, 2);
    if (op == "==" || op == "!=" || op == "<=" || op == ">=" || op == "&&" || op == "||") {
      result.push_back(i);
      i += 2;
    } else ++i;
  }
  return result;
}

int mutate(const vector<string> &tests, const Options &opt) {
  save("target/mutation.txt", "incomplete: baseline pending\n");
  for (auto &test : tests) {
    if (trial(test, "", opt) != 0) {
      save("target/mutation.txt", "baseline failed: " + test + "\n");
      return 1;
    }
  }
  string original = fs::path(tests.front()).parent_path().generic_string();
  auto graph = load(original + "/build.ninja");
  Scratch tmp;
  string rules_block;
  struct UnitEdge { string obj, rule, src; };
  struct LinkEdge { string exe; vector<string> inputs; };
  vector<UnitEdge> units;
  vector<LinkEdge> links;
  istringstream in(graph);
  string line;
  bool keep_rule = false;
  const regex unit_re(R"(^build ([^:\s]+): (compile|c_compile) (src/[A-Za-z0-9_./-]+)$)");
  const regex link_re(R"(^build ([^:\s]+): link (.+)$)");
  while (getline(in, line)) {
    if (!line.empty() && line.back() == '\r') line.pop_back();
    if (line.rfind("rule ", 0) == 0) {
      string rname = line.substr(5);
      keep_rule = (rname == "compile" || rname == "c_compile" || rname == "link");
      if (keep_rule) rules_block += line + "\n";
      continue;
    }
    if (!line.empty() && (line[0] == ' ' || line[0] == '\t')) {
      if (keep_rule) {
        string rline = line;
        replace_all(rline, " -MD -MF", " $source_dir -MD -MF");
        rules_block += rline + "\n";
      }
      continue;
    }
    keep_rule = false;
    smatch m;
    if (regex_match(line, m, unit_re)) {
      units.push_back({m[1].str(), m[2].str(), m[3].str()});
    } else if (regex_match(line, m, link_re)) {
      string rhs = m[2].str();
      auto bar = rhs.find(" | ");
      if (bar != string::npos) rhs.erase(bar);
      LinkEdge le;
      le.exe = m[1].str();
      istringstream tok(rhs);
      for (string t; tok >> t;) le.inputs.push_back(t);
      links.push_back(std::move(le));
    }
  }
  check(!rules_block.empty() && !links.empty(), "invalid ninja graph for mutation");
  unsigned count = 0, killed = 0, survived = 0, invalid = 0, timed = 0;
  ostringstream report;
  for (const auto &u : units) {
    if (count >= opt.limit) break;
    fs::path file = u.src;
    if (file.stem() == "main") continue;
    bool linked = false;
    for (const auto &le : links) {
      if (find(le.inputs.begin(), le.inputs.end(), u.obj) != le.inputs.end()) {
        linked = true;
        break;
      }
    }
    if (!linked) continue;
    auto source = load(file);
    for (size_t pos : operators(source, opt.limit - count)) {
      auto op = source.substr(pos, 2);
      string change = op == "==" ? "!=" : op == "!=" ? "==" : op == "<=" ? "<" :
                      op == ">=" ? ">" : op == "&&" ? "||" : "&&";
      auto mutated = source;
      mutated.replace(pos, op.size(), change);
      unsigned idx = count++;
      auto dest = tmp.path / ("case" + to_string(idx) + file.extension().generic_string());
      save(dest, mutated);
      auto mut_obj = (tmp.path / ("mut" + to_string(idx) + ".o")).generic_string();
      ostringstream plan;
      plan << "builddir = " << tmp.path.generic_string() << "\n" << rules_block;
      plan << "build " << mut_obj << ": " << u.rule << " " << dest.generic_string() << "\n";
      plan << "  source_dir = -iquote " << file.parent_path().generic_string() << "\n";
      string defaults;
      for (const auto &le : links) {
        auto out_exe = (tmp.path / fs::path(le.exe).filename()).generic_string();
        plan << "build " << out_exe << ": link";
        for (const auto &inp : le.inputs) {
          plan << " " << (inp == u.obj ? mut_obj : inp);
        }
        plan << "\n";
        if (!defaults.empty()) defaults += " ";
        defaults += out_exe;
      }
      plan << "default " << defaults << "\n";
      auto ninja = tmp.path / "build.ninja";
      save(ninja, plan.str());
      string result = "survived";
      if (execute({"ninja", "-f", ninja.generic_string()}, "")) {
        invalid++;
        result = "invalid";
      } else {
        for (auto &test : tests) {
          auto rc = trial((tmp.path / fs::path(test).filename()).generic_string(), "", opt);
          if (rc == 124 || rc == 137) { timed++; result = "timeout"; break; }
          if (rc) { killed++; result = "killed"; break; }
        }
        if (result == "survived") survived++;
      }
      report << file.generic_string() << ":" << 1 + std::count(source.begin(), source.begin() + pos, '\n')
             << " " << op << " -> " << change << " " << result << "\n";
    }
  }
  report << "killed=" << killed << " survived=" << survived << " invalid=" << invalid
         << " timeout=" << timed << " total=" << count << "\n";
  if (killed + survived) report << "score=" << (100.0 * killed / (killed + survived)) << "%\n";
  save("target/mutation.txt", report.str());
  cout << report.str();
  return count == 0 || survived || timed || invalid ? 1 : 0;
}

int run(int argc, char **argv) {
  string mode = argv[1];
  Options opt;
  int i = 2;
  for (; i < argc && string(argv[i]) != "--"; i += 2) {
    string key = argv[i];
    check(i + 1 < argc, "missing test option value");
    string value = argv[i + 1];
    if (key == "--replay" && mode != "mutate") { opt.replay = value; continue; }
    check(regex_match(value, regex("[0-9]{1,10}")), "expected an unsigned integer");
    auto n = stoull(value);
    if (key == "--seed" && mode != "mutate" && n <= 4294967295ULL) opt.seed = n;
    else if (key == "--cases" && mode != "mutate" && n && n <= 10000) opt.cases = n;
    else if (key == "--limit" && mode == "mutate" && n && n <= 1000) opt.limit = n;
    else if (key == "--timeout" && n && n <= 60) opt.seconds = n;
    else throw runtime_error("invalid test option " + key);
  }
  check(i + 1 < argc, "no test targets");
  vector<string> tests(argv + i + 1, argv + argc);
  return mode == "mutate" ? mutate(tests, opt) : generate(mode, tests, opt);
}
}
