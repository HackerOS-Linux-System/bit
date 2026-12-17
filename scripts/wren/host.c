#define _DEFAULT_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/wait.h>

#include "wren.h"
#include "wren_vm.h"

static int script_argc;
static char** script_argv;
static char script_dir[4096] = ".";

static const char* HOST_SOURCE =
  "class Host {\n"
  "  foreign static args\n"
  "  foreign static scriptDir\n"
  "  foreign static env(name)\n"
  "  foreign static run(cmd)\n"
  "  foreign static capture(cmd)\n"
  "  foreign static read(path)\n"
  "  foreign static write(path, text)\n"
  "  foreign static append(path, text)\n"
  "  foreign static exists(path)\n"
  "  foreign static size(path)\n"
  "  foreign static remove(path)\n"
  "  foreign static time\n"
  "  foreign static out(text)\n"
  "  foreign static err(text)\n"
  "  foreign static exit(code)\n"
  "}\n";

static const char* arg_string(WrenVM* vm, int slot) {
  if (wrenGetSlotType(vm, slot) != WREN_TYPE_STRING) {
    fprintf(stderr, "wrenrun: Host expects a string argument\n");
    exit(70);
  }
  return wrenGetSlotString(vm, slot);
}

static int exit_code(int status) {
  if (status == -1) return 127;
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
  return 1;
}

/* reads a whole stream; the caller frees */
static char* slurp(FILE* f, size_t* length) {
  size_t cap = 4096, len = 0, n;
  char* buf = malloc(cap);
  if (!buf) exit(70);
  while ((n = fread(buf + len, 1, cap - len, f)) > 0) {
    len += n;
    if (len == cap) {
      cap *= 2;
      buf = realloc(buf, cap);
      if (!buf) exit(70);
    }
  }
  *length = len;
  return buf;
}

static void host_args(WrenVM* vm) {
  wrenEnsureSlots(vm, 2);
  wrenSetSlotNewList(vm, 0);
  for (int i = 0; i < script_argc; i++) {
    wrenSetSlotString(vm, 1, script_argv[i]);
    wrenInsertInList(vm, 0, -1, 1);
  }
}

static void host_script_dir(WrenVM* vm) { wrenSetSlotString(vm, 0, script_dir); }

static void host_env(WrenVM* vm) {
  const char* v = getenv(arg_string(vm, 1));
  if (v) wrenSetSlotString(vm, 0, v); else wrenSetSlotNull(vm, 0);
}

static void host_run(WrenVM* vm) {
  const char* cmd = arg_string(vm, 1);
  fflush(NULL);
  wrenSetSlotDouble(vm, 0, exit_code(system(cmd)));
}

/* -> [exit code, stdout] */
static void host_capture(WrenVM* vm) {
  const char* cmd = arg_string(vm, 1);
  fflush(NULL);
  FILE* p = popen(cmd, "r");
  size_t len = 0;
  char* out = p ? slurp(p, &len) : NULL;
  int code = p ? exit_code(pclose(p)) : 127;
  wrenEnsureSlots(vm, 2);
  wrenSetSlotNewList(vm, 0);
  wrenSetSlotDouble(vm, 1, code);
  wrenInsertInList(vm, 0, -1, 1);
  wrenSetSlotBytes(vm, 1, out ? out : "", len);
  wrenInsertInList(vm, 0, -1, 1);
  free(out);
}

static void host_read(WrenVM* vm) {
  FILE* f = fopen(arg_string(vm, 1), "rb");
  if (!f) { wrenSetSlotNull(vm, 0); return; }
  size_t len = 0;
  char* text = slurp(f, &len);
  fclose(f);
  wrenSetSlotBytes(vm, 0, text, len);
  free(text);
}

static void put_file(WrenVM* vm, const char* mode) {
  FILE* f = fopen(arg_string(vm, 1), mode);
  if (!f) { wrenSetSlotBool(vm, 0, false); return; }
  int len = 0;
  const char* text = wrenGetSlotBytes(vm, 2, &len);
  bool ok = fwrite(text, 1, (size_t)len, f) == (size_t)len;
  ok = (fclose(f) == 0) && ok;
  wrenSetSlotBool(vm, 0, ok);
}

static void host_write(WrenVM* vm) { put_file(vm, "wb"); }
static void host_append(WrenVM* vm) { put_file(vm, "ab"); }
static void host_exists(WrenVM* vm) { wrenSetSlotBool(vm, 0, access(arg_string(vm, 1), F_OK) == 0); }

static void host_size(WrenVM* vm) {
  struct stat st;
  wrenSetSlotDouble(vm, 0, stat(arg_string(vm, 1), &st) == 0 ? (double)st.st_size : 0);
}

static void host_remove(WrenVM* vm) { wrenSetSlotBool(vm, 0, remove(arg_string(vm, 1)) == 0); }
static void host_time(WrenVM* vm) { wrenSetSlotDouble(vm, 0, (double)time(NULL)); }
static void host_out(WrenVM* vm) { fputs(arg_string(vm, 1), stdout); fflush(stdout); }
static void host_err(WrenVM* vm) { fflush(stdout); fputs(arg_string(vm, 1), stderr); }
static void host_exit(WrenVM* vm) { fflush(NULL); exit((int)wrenGetSlotDouble(vm, 1)); }

static WrenForeignMethodFn bind_method(WrenVM* vm, const char* module, const char* class_name,
                                       bool is_static, const char* signature) {
  static const struct { const char* sig; WrenForeignMethodFn fn; } table[] = {
    {"args", host_args}, {"scriptDir", host_script_dir}, {"env(_)", host_env},
    {"run(_)", host_run}, {"capture(_)", host_capture}, {"read(_)", host_read},
    {"write(_,_)", host_write}, {"append(_,_)", host_append}, {"exists(_)", host_exists},
    {"size(_)", host_size}, {"remove(_)", host_remove}, {"time", host_time},
    {"out(_)", host_out}, {"err(_)", host_err}, {"exit(_)", host_exit},
  };
  (void)vm;
  if (strcmp(module, "host") != 0 || strcmp(class_name, "Host") != 0 || !is_static) return NULL;
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (strcmp(signature, table[i].sig) == 0) return table[i].fn;
  }
  return NULL;
}

static void free_source(WrenVM* vm, const char* name, WrenLoadModuleResult result) {
  (void)vm; (void)name;
  free((void*)result.source);
}

static char* read_path(const char* path) {
  FILE* f = fopen(path, "rb");
  if (!f) return NULL;
  size_t len = 0;
  char* text = slurp(f, &len);
  fclose(f);
  text = realloc(text, len + 1);
  if (!text) exit(70);
  text[len] = '\0';
  return text;
}

/* "host" is built in; any other module is <dir of the script>/<name>.wren */
static WrenLoadModuleResult load_module(WrenVM* vm, const char* name) {
  WrenLoadModuleResult result = {0};
  (void)vm;
  if (strcmp(name, "host") == 0) {
    result.source = HOST_SOURCE;
    return result;
  }
  char path[8192];
  snprintf(path, sizeof path, "%s/%s.wren", script_dir, name);
  result.source = read_path(path);
  result.onComplete = free_source;
  return result;
}

static void write_text(WrenVM* vm, const char* text) { (void)vm; fputs(text, stdout); }

static void report(WrenVM* vm, WrenErrorType type, const char* module, int line, const char* message) {
  (void)vm;
  fflush(stdout);
  if (type == WREN_ERROR_COMPILE) fprintf(stderr, "%s.wren:%d: %s\n", module, line, message);
  else if (type == WREN_ERROR_RUNTIME) fprintf(stderr, "::error::wren: %s\n", message);
  else fprintf(stderr, "  at %s.wren:%d in %s\n", module, line, message);
}

static WrenVM* new_vm(void) {
  WrenConfiguration config;
  wrenInitConfiguration(&config);
  config.writeFn = write_text;
  config.errorFn = report;
  config.bindForeignMethodFn = bind_method;
  config.loadModuleFn = load_module;
  return wrenNewVM(&config);
}

int main(int argc, char** argv) {
  if (argc < 2) {
    fprintf(stderr, "usage: wrenrun [--check] script.wren [args...]\n");
    return 2;
  }

  if (strcmp(argv[1], "--check") == 0) {
    int failed = 0;
    for (int i = 2; i < argc; i++) {
      char* source = read_path(argv[i]);
      WrenVM* vm = new_vm();
      if (source && wrenCompileSource(vm, argv[i], source, false, true)) printf("ok  %s\n", argv[i]);
      else { fprintf(stderr, "FAILED  %s\n", argv[i]); failed = 1; }
      wrenFreeVM(vm);
      free(source);
    }
    return failed;
  }

  const char* slash = strrchr(argv[1], '/');
  if (slash) snprintf(script_dir, sizeof script_dir, "%.*s", (int)(slash - argv[1]), argv[1]);
  script_argc = argc - 2;
  script_argv = argv + 2;

  char* source = read_path(argv[1]);
  if (!source) {
    fprintf(stderr, "wrenrun: cannot read %s\n", argv[1]);
    return 2;
  }
  WrenVM* vm = new_vm();
  WrenInterpretResult result = wrenInterpret(vm, "main", source);
  wrenFreeVM(vm);
  free(source);
  fflush(stdout);
  if (result == WREN_RESULT_COMPILE_ERROR) return 65;
  if (result == WREN_RESULT_RUNTIME_ERROR) return 70;
  return 0;
}
