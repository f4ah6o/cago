#pragma once
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <memory>
#include <windows.h>
#include <bcrypt.h>
#include <filesystem>
#include <iostream>
#include <sstream>
#include <vector>
#include <stdexcept>

namespace win {
using namespace std;

struct Handle {
  HANDLE value;
  explicit Handle(HANDLE h) : value(h) {
    if (!h || h == INVALID_HANDLE_VALUE) throw runtime_error("Windows handle error " + to_string(GetLastError()));
  }
  Handle(const Handle &) = delete;
  ~Handle() { CloseHandle(value); }
};

wstring wide(const string &s) {
  int n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.c_str(), -1, nullptr, 0);
  if (!n) throw runtime_error("invalid UTF-8 argument");
  wstring result(n, 0);
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s.c_str(), -1, result.data(), n);
  result.pop_back();
  return result;
}

// CreateProcess takes one string. Double trailing backslashes before the closing quote.
wstring quote(const string &s) {
  wstring out = L"\"";
  size_t slashes = 0;
  for (auto c : wide(s)) {
    if (c == L'\\') { ++slashes; continue; }
    if (c == L'"') out.append(slashes + 1, L'\\');
    out.append(slashes, L'\\');
    slashes = 0;
    out += c;
  }
  return out.append(2 * slashes, L'\\') + L"\"";
}

HANDLE temporary() {
  wchar_t path[MAX_PATH], name[MAX_PATH];
  DWORD len = GetTempPathW(MAX_PATH, path);
  if (!len || len >= MAX_PATH || !GetTempFileNameW(path, L"cag", 0, name))
    throw runtime_error("temporary file unavailable");
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
  return CreateFileW(name, GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE |
                     FILE_SHARE_DELETE, &sa, OPEN_EXISTING, FILE_ATTRIBUTE_TEMPORARY | FILE_FLAG_DELETE_ON_CLOSE, nullptr);
}

int run(vector<string> args, string *output = nullptr, const string *input = nullptr,
        unsigned seconds = 0, const wchar_t *cwd = nullptr) {
  wstring exe = wide(args.at(0));
  if (exe.find_first_of(L"/\\") == wstring::npos) {
    // The default CreateProcess search checks System32's WSL shim before Git Bash.
    wchar_t path[32768];
    const wchar_t *env = _wgetenv(L"PATH");
    DWORD n = env && *env ? SearchPathW(env, exe.c_str(), L".exe", 32768, path, nullptr) : 0;
    if (!n || n >= 32768) throw runtime_error("missing executable on PATH: " + args[0]);
    exe.assign(path, n);
  }
  wstring command;
  for (auto &arg : args) {
    if (!command.empty()) command += L' ';
    command += quote(arg);
  }
  STARTUPINFOW si{};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESTDHANDLES;
  si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  si.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
  si.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  unique_ptr<Handle> in, out, job;
  if (output) {
    out = make_unique<Handle>(temporary());
    si.hStdOutput = out->value;
  }
  DWORD bytes = 0;
  if (input) {
    in = make_unique<Handle>(temporary());
    si.hStdInput = in->value;
    if (!WriteFile(in->value, input->data(), input->size(), &bytes, nullptr) ||
        bytes != input->size() || SetFilePointer(in->value, 0, nullptr, FILE_BEGIN) != 0)
      throw runtime_error("cannot prepare stdin");
  }
  if (seconds) {
    job = make_unique<Handle>(CreateJobObjectW(nullptr, nullptr));
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!SetInformationJobObject(job->value, JobObjectExtendedLimitInformation, &limits, sizeof(limits)))
      throw runtime_error("cannot set trial limits");
  }
  PROCESS_INFORMATION pi{};
  if (!CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, TRUE, seconds ? CREATE_SUSPENDED : 0,
                      nullptr, cwd, &si, &pi))
    throw runtime_error("cannot start " + args[0] + " (" + to_string(GetLastError()) + ")");
  Handle process(pi.hProcess), thread(pi.hThread);
  if (seconds && (!AssignProcessToJobObject(job->value, process.value) || ResumeThread(thread.value) == DWORD(-1))) {
    TerminateProcess(process.value, 126);
    throw runtime_error("cannot isolate trial");
  }
  DWORD wait = WaitForSingleObject(process.value, seconds ? seconds * 1000 : INFINITE);
  if (wait == WAIT_TIMEOUT) {
    TerminateJobObject(job->value, 124);
    WaitForSingleObject(process.value, INFINITE);
    return 124;
  }
  DWORD code;
  if (wait != WAIT_OBJECT_0 || !GetExitCodeProcess(process.value, &code))
    throw runtime_error("cannot wait for " + args[0]);
  if (output) {
    LARGE_INTEGER length{};
    if (!GetFileSizeEx(out->value, &length) || length.QuadPart > 16777216 ||
        SetFilePointer(out->value, 0, nullptr, FILE_BEGIN) != 0)
      throw runtime_error("invalid command output");
    output->resize(length.QuadPart);
    if (!ReadFile(out->value, output->data(), output->size(), &bytes, nullptr) || bytes != output->size())
      throw runtime_error("cannot capture command output");
  }
  return int(code);
}
}
