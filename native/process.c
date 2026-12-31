#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <windows.h>
#include <shellapi.h>
extern int cago_win_run(int, char **, char **);
#else
#include <unistd.h>
#include <sys/wait.h>
#endif

// Keep argv boundaries intact even when project paths contain shell metacharacters.
extern int cago_manifest(int argc, char **argv);
static char **args;
static size_t count;
void cago_arg(moonbit_bytes_t bytes) {
  args = realloc(args, (count + 2) * sizeof(char *));
  if (!args) exit(1);
  size_t len = Moonbit_array_length(bytes);
  char *arg = malloc(len + 1);
  if (!arg) exit(1);
  memcpy(arg, bytes, len);
  arg[len] = 0;
  args[count++] = arg;
  args[count] = NULL;
}

moonbit_bytes_t cago_exec(int capture) {
#ifdef _WIN32
  char *out = NULL;
  int code = cago_win_run((int)count, args, capture ? &out : NULL);
  if (code) exit(code);
  while (count) free(args[--count]);
  size_t len = out ? strlen(out) : 0;
  moonbit_bytes_t data = moonbit_make_bytes(len, 0);
  if (out) memcpy(data, out, len);
  free(out);
#else
  FILE *out = capture ? tmpfile() : NULL;
  if (capture && !out) { perror("tmpfile"); exit(1); }
  pid_t pid = fork();
  if (pid < 0) { perror("fork"); exit(1); }
  if (!pid) {
    if (out && dup2(fileno(out), 1) < 0) _exit(1);
    if (!strcmp(args[0], ":manifest")) exit(cago_manifest((int)count, args));
    const char *root = getenv("CAGO_PRIVATE_TOOLS");
    if (root && *root && (!strcmp(args[0], "ninja") || !strncmp(args[0], "clang", 5))) {
      char exe[8192], libs[8192];
      snprintf(exe, sizeof(exe), "%s/usr/bin/%s", root, args[0]);
#if defined(__aarch64__)
      snprintf(libs, sizeof(libs), "%s/usr/lib/aarch64-linux-gnu", root);
#else
      snprintf(libs, sizeof(libs), "%s/usr/lib/x86_64-linux-gnu", root);
#endif
      if (setenv("LD_LIBRARY_PATH", libs, 1)) _exit(1);
      args[0] = exe;
      execv(exe, args);
      perror(exe);
      _exit(127);
    }
    execvp(args[0], args);
    perror(args[0]);
    _exit(127);
  }
  int status;
  if (waitpid(pid, &status, 0) < 0) exit(1);
  if (!WIFEXITED(status)) exit(128 + WTERMSIG(status));
  if (WEXITSTATUS(status)) exit(WEXITSTATUS(status));
  while (count) free(args[--count]);
  if (out && fseek(out, 0, SEEK_END)) exit(1);
  long len = out ? ftell(out) : 0;
  if (len < 0 || len > 16777216) exit(1);
  moonbit_bytes_t data = moonbit_make_bytes(len, 0);
  if (out) {
    rewind(out);
    if (fread(data, 1, len, out) != (size_t)len) exit(1);
    fclose(out);
  }
#endif
  return data;
}


void cago_tools(moonbit_bytes_t bytes) {
  size_t n = Moonbit_array_length(bytes);
  if (n == 0) return;
#ifdef _WIN32
  exit(1);
#else
  if (n >= 4096) exit(1);
  char root[4096];
  memcpy(root, bytes, n);
  root[n] = 0;
  if (root[0] != '/' || strchr(root, ':')) exit(1);
  if (setenv("CAGO_PRIVATE_TOOLS", root, 1)) exit(1);
#endif
}

#ifdef __APPLE__
#include <mach-o/dyld.h>
#endif

const char *cago_path(void) {
  static char path[4096];
#ifdef _WIN32
  wchar_t raw[4096];
  DWORD n = GetModuleFileNameW(NULL, raw, 4096);
  if (!n || n >= 4096 || !WideCharToMultiByte(CP_UTF8, 0, raw, -1, path, sizeof(path), NULL, NULL)) exit(1);
  for (char *p = path; *p; ++p) if (*p == '\\') *p = '/';
#elif defined(__APPLE__)
  char raw[4096];
  uint32_t size = sizeof(raw);
  if (_NSGetExecutablePath(raw, &size) || !realpath(raw, path)) exit(1);
#else
  ssize_t n = readlink("/proc/self/exe", path, sizeof(path));
  if (n <= 0 || n == sizeof(path)) exit(1);
  path[n] = 0;
#endif
  return path;
}

moonbit_bytes_t cago_self(void) {
  const char *path = cago_path();
  size_t n = strlen(path);
  moonbit_bytes_t data = moonbit_make_bytes(n, 0);
  memcpy(data, path, n);
  return data;
}

// The Linux-generated core expects byte strings. Windows passes UTF-16 argv.
#ifdef _WIN32
static LPWSTR *win_args;
static int win_count;
#endif

int cago_windows_argc(void) {
#ifdef _WIN32
#ifdef __aarch64__
  SetEnvironmentVariableW(L"CAGO_WINDOWS_ARCH", L"ARM64");
#else
  SetEnvironmentVariableW(L"CAGO_WINDOWS_ARCH", L"AMD64");
#endif
  win_args = CommandLineToArgvW(GetCommandLineW(), &win_count);
  if (!win_args) exit(1);
  return win_count;
#else
  return 0;
#endif
}

moonbit_bytes_t cago_windows_arg(int index) {
#ifdef _WIN32
  LPWSTR arg = win_args[index];
  int length = (int)wcslen(arg);
  int n = WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, arg, length, NULL, 0, NULL, NULL);
  if (length && !n) exit(1);
  moonbit_bytes_t data = moonbit_make_bytes(n, 0);
  if (n && WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, arg, length, (char *)data, n, NULL, NULL) != n) exit(1);
  if (index + 1 == win_count) LocalFree(win_args);
  return data;
#else
  (void)index;
  exit(1);
#endif
}
