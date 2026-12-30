#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/wait.h>

// Keep argv boundaries intact even when project paths contain shell metacharacters.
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
  FILE *out = capture ? tmpfile() : NULL;
  if (capture && !out) { perror("tmpfile"); exit(1); }
  pid_t pid = fork();
  if (pid < 0) { perror("fork"); exit(1); }
  if (!pid) {
    if (out && dup2(fileno(out), 1) < 0) _exit(1);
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
  return data;
}

moonbit_bytes_t cago_helper(void) {
  char path[4096];
  ssize_t n = readlink("/proc/self/exe", path, sizeof(path) - 1);
  if (n < 0 || n == sizeof(path) - 1) exit(1);
  path[n] = 0;
  char *name = strrchr(path, '/');
  if (!name || name - path + 16 >= sizeof(path)) exit(1);
  strcpy(name + 1, "cago-manifest");
  moonbit_bytes_t data = moonbit_make_bytes(strlen(path), 0);
  memcpy(data, path, strlen(path));
  return data;
}
