// Native macOS process-tree owner for local host CLIs.
// Replaces Electron RunAsNode for native-harness admission and lifecycle ownership.
//
// Modes:
//   rakazo-host-owner probe <markerJson>
//     Verifies marker handles (fds 5/6/7), libproc/libsandbox SPI, sandbox-exec,
//     audit-token signaling, and process-tree cleanup. Writes "host_owner_probe_ok\n"
//     to stdout and exits 0 on success.
//   rakazo-host-owner [run]
//     Reads one bootstrap JSON line on fd 3, launches the CLI (optionally inside
//     sandbox-exec with the marker profile), tracks and cleans up its entire
//     descendant/sandboxed family on exit or fd 3 EOF / signal, writes "clean\n"
//     to fd 4, and exits with the CLI's status.

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define PROBE_OK_TOKEN "host_owner_probe_ok\n"
#define MAX_CONTROL_BYTES (1024 * 1024)
#define PROC_UID_ONLY 4
#define PROC_PIDT_SHORTBSDINFO 13
#define PROC_PIDUNIQIDENTIFIERINFO 17
#define SZOMB 5
#define SANDBOX_FILTER_PATH 1

typedef int (*proc_listpids_fn)(uint32_t type, uint32_t typeinfo, void *buffer, int buffersize);
typedef int (*proc_pidinfo_fn)(int pid, int flavor, uint64_t arg, void *buffer, int buffersize);
typedef int (*proc_signal_with_audittoken_fn)(void *token, int signum);
typedef int (*sandbox_check_fn)(int pid, const char *operation, int type, ...);

static proc_listpids_fn fn_proc_listpids = NULL;
static proc_pidinfo_fn fn_proc_pidinfo = NULL;
static proc_signal_with_audittoken_fn fn_proc_signal_with_audittoken = NULL;
static sandbox_check_fn fn_sandbox_check = NULL;
static int g_sandbox_no_report = 0;

static int g_self_pipe[2] = {-1, -1};
static volatile sig_atomic_t g_sig_stop = 0;

static void write_all(int fd, const char *buf, size_t len) {
  size_t off = 0;
  while (off < len) {
    ssize_t n = write(fd, buf + off, len - off);
    if (n < 0) {
      if (errno == EINTR) continue;
      return;
    }
    off += (size_t)n;
  }
}

static void write_failure(const char *code) {
  char buf[256];
  int n = snprintf(buf, sizeof(buf), "host_owner_failure {\"code\":\"%s\"}\n",
                   code ? code : "host_owner_initialization_failed");
  if (n > 0) write_all(STDERR_FILENO, buf, (size_t)(n < (int)sizeof(buf) ? n : (int)sizeof(buf) - 1));
}

static int64_t now_ms(void) {
  struct timespec ts;
  clock_gettime(CLOCK_MONOTONIC, &ts);
  return (int64_t)ts.tv_sec * 1000 + ts.tv_nsec / 1000000;
}

static void sleep_ms(int ms) {
  struct timespec req;
  req.tv_sec = ms / 1000;
  req.tv_nsec = (long)(ms % 1000) * 1000000L;
  while (nanosleep(&req, &req) == -1 && errno == EINTR) {
  }
}

static bool load_system_apis(void) {
  void *libproc = dlopen("/usr/lib/libproc.dylib", RTLD_NOW);
  void *libsandbox = dlopen("/usr/lib/libsandbox.dylib", RTLD_NOW);
  if (!libproc || !libsandbox) return false;
  fn_proc_listpids = (proc_listpids_fn)dlsym(libproc, "proc_listpids");
  fn_proc_pidinfo = (proc_pidinfo_fn)dlsym(libproc, "proc_pidinfo");
  fn_proc_signal_with_audittoken =
      (proc_signal_with_audittoken_fn)dlsym(libproc, "proc_signal_with_audittoken");
  fn_sandbox_check = (sandbox_check_fn)dlsym(libsandbox, "sandbox_check");
  const int *no_report_sym = (const int *)dlsym(libsandbox, "SANDBOX_CHECK_NO_REPORT");
  if (!fn_proc_listpids || !fn_proc_pidinfo || !fn_proc_signal_with_audittoken ||
      !fn_sandbox_check || !no_report_sym) {
    return false;
  }
  g_sandbox_no_report = *no_report_sym;
  return true;
}

// ---------------------------------------------------------------------------
// Minimal RFC 8259 JSON parser (enough for marker & bootstrap payloads)
// ---------------------------------------------------------------------------

typedef enum {
  JSON_NULL,
  JSON_BOOL,
  JSON_NUMBER,
  JSON_STRING,
  JSON_ARRAY,
  JSON_OBJECT,
} JsonType;

typedef struct JsonValue JsonValue;

typedef struct {
  char *key;
  JsonValue *value;
} JsonEntry;

struct JsonValue {
  JsonType type;
  bool bool_val;
  char *str_val;
  JsonValue **items;
  size_t item_count;
  JsonEntry *entries;
  size_t entry_count;
};

typedef struct {
  const char *src;
  size_t len;
  size_t pos;
} JsonParser;

static void json_free(JsonValue *v) {
  if (!v) return;
  if (v->type == JSON_STRING) {
    free(v->str_val);
  } else if (v->type == JSON_ARRAY) {
    for (size_t i = 0; i < v->item_count; i++) json_free(v->items[i]);
    free(v->items);
  } else if (v->type == JSON_OBJECT) {
    for (size_t i = 0; i < v->entry_count; i++) {
      free(v->entries[i].key);
      json_free(v->entries[i].value);
    }
    free(v->entries);
  }
  free(v);
}

static void json_skip_ws(JsonParser *p) {
  while (p->pos < p->len) {
    char c = p->src[p->pos];
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r') p->pos++;
    else break;
  }
}

static int hex_digit(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  if (c >= 'A' && c <= 'F') return c - 'A' + 10;
  return -1;
}

static bool parse_hex4(JsonParser *p, uint32_t *out) {
  if (p->pos + 4 > p->len) return false;
  uint32_t val = 0;
  for (int i = 0; i < 4; i++) {
    int d = hex_digit(p->src[p->pos++]);
    if (d < 0) return false;
    val = (val << 4) | (uint32_t)d;
  }
  *out = val;
  return true;
}

static bool buf_append(char **buf, size_t *len, size_t *cap, const char *data, size_t n) {
  if (*len + n + 1 > *cap) {
    size_t next = *cap ? *cap * 2 : 64;
    while (next < *len + n + 1) next *= 2;
    char *grown = (char *)realloc(*buf, next);
    if (!grown) return false;
    *buf = grown;
    *cap = next;
  }
  memcpy(*buf + *len, data, n);
  *len += n;
  (*buf)[*len] = '\0';
  return true;
}

static bool append_utf8(char **buf, size_t *len, size_t *cap, uint32_t cp) {
  char out[4];
  size_t n = 0;
  if (cp <= 0x7F) {
    out[0] = (char)cp;
    n = 1;
  } else if (cp <= 0x7FF) {
    out[0] = (char)(0xC0 | (cp >> 6));
    out[1] = (char)(0x80 | (cp & 0x3F));
    n = 2;
  } else if (cp <= 0xFFFF) {
    out[0] = (char)(0xE0 | (cp >> 12));
    out[1] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[2] = (char)(0x80 | (cp & 0x3F));
    n = 3;
  } else if (cp <= 0x10FFFF) {
    out[0] = (char)(0xF0 | (cp >> 18));
    out[1] = (char)(0x80 | ((cp >> 12) & 0x3F));
    out[2] = (char)(0x80 | ((cp >> 6) & 0x3F));
    out[3] = (char)(0x80 | (cp & 0x3F));
    n = 4;
  } else {
    return false;
  }
  return buf_append(buf, len, cap, out, n);
}

static char *json_parse_raw_string(JsonParser *p) {
  if (p->pos >= p->len || p->src[p->pos] != '"') return NULL;
  p->pos++;
  char *buf = (char *)malloc(64);
  if (!buf) return NULL;
  buf[0] = '\0';
  size_t len = 0, cap = 64;
  while (p->pos < p->len) {
    unsigned char c = (unsigned char)p->src[p->pos++];
    if (c == '"') return buf;
    if (c < 0x20) {
      free(buf);
      return NULL;
    }
    if (c != '\\') {
      char ch = (char)c;
      if (!buf_append(&buf, &len, &cap, &ch, 1)) {
        free(buf);
        return NULL;
      }
      continue;
    }
    if (p->pos >= p->len) {
      free(buf);
      return NULL;
    }
    char esc = p->src[p->pos++];
    char ch = 0;
    switch (esc) {
      case '"': ch = '"'; break;
      case '\\': ch = '\\'; break;
      case '/': ch = '/'; break;
      case 'b': ch = '\b'; break;
      case 'f': ch = '\f'; break;
      case 'n': ch = '\n'; break;
      case 'r': ch = '\r'; break;
      case 't': ch = '\t'; break;
      case 'u': {
        uint32_t hi = 0;
        if (!parse_hex4(p, &hi)) {
          free(buf);
          return NULL;
        }
        uint32_t cp = hi;
        if (hi >= 0xD800 && hi <= 0xDBFF) {
          if (p->pos + 2 <= p->len && p->src[p->pos] == '\\' && p->src[p->pos + 1] == 'u') {
            p->pos += 2;
            uint32_t lo = 0;
            if (!parse_hex4(p, &lo) || lo < 0xDC00 || lo > 0xDFFF) {
              free(buf);
              return NULL;
            }
            cp = 0x10000 + (((hi - 0xD800) << 10) | (lo - 0xDC00));
          } else {
            free(buf);
            return NULL;
          }
        } else if (hi >= 0xDC00 && hi <= 0xDFFF) {
          free(buf);
          return NULL;
        }
        if (!append_utf8(&buf, &len, &cap, cp)) {
          free(buf);
          return NULL;
        }
        continue;
      }
      default:
        free(buf);
        return NULL;
    }
    if (!buf_append(&buf, &len, &cap, &ch, 1)) {
      free(buf);
      return NULL;
    }
  }
  free(buf);
  return NULL;
}

static JsonValue *json_parse_value(JsonParser *p, int depth);

static JsonValue *json_parse_array(JsonParser *p, int depth) {
  p->pos++;  // '['
  JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
  if (!v) return NULL;
  v->type = JSON_ARRAY;
  json_skip_ws(p);
  if (p->pos < p->len && p->src[p->pos] == ']') {
    p->pos++;
    return v;
  }
  size_t cap = 0;
  for (;;) {
    json_skip_ws(p);
    JsonValue *item = json_parse_value(p, depth + 1);
    if (!item) {
      json_free(v);
      return NULL;
    }
    if (v->item_count == cap) {
      size_t next = cap ? cap * 2 : 8;
      JsonValue **grown = (JsonValue **)realloc(v->items, next * sizeof(JsonValue *));
      if (!grown) {
        json_free(item);
        json_free(v);
        return NULL;
      }
      v->items = grown;
      cap = next;
    }
    v->items[v->item_count++] = item;
    json_skip_ws(p);
    if (p->pos >= p->len) {
      json_free(v);
      return NULL;
    }
    if (p->src[p->pos] == ']') {
      p->pos++;
      return v;
    }
    if (p->src[p->pos] != ',') {
      json_free(v);
      return NULL;
    }
    p->pos++;
  }
}

static JsonValue *json_parse_object(JsonParser *p, int depth) {
  p->pos++;  // '{'
  JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
  if (!v) return NULL;
  v->type = JSON_OBJECT;
  json_skip_ws(p);
  if (p->pos < p->len && p->src[p->pos] == '}') {
    p->pos++;
    return v;
  }
  size_t cap = 0;
  for (;;) {
    json_skip_ws(p);
    char *key = json_parse_raw_string(p);
    if (!key) {
      json_free(v);
      return NULL;
    }
    json_skip_ws(p);
    if (p->pos >= p->len || p->src[p->pos] != ':') {
      free(key);
      json_free(v);
      return NULL;
    }
    p->pos++;
    json_skip_ws(p);
    JsonValue *val = json_parse_value(p, depth + 1);
    if (!val) {
      free(key);
      json_free(v);
      return NULL;
    }
    if (v->entry_count == cap) {
      size_t next = cap ? cap * 2 : 8;
      JsonEntry *grown = (JsonEntry *)realloc(v->entries, next * sizeof(JsonEntry));
      if (!grown) {
        free(key);
        json_free(val);
        json_free(v);
        return NULL;
      }
      v->entries = grown;
      cap = next;
    }
    v->entries[v->entry_count].key = key;
    v->entries[v->entry_count].value = val;
    v->entry_count++;
    json_skip_ws(p);
    if (p->pos >= p->len) {
      json_free(v);
      return NULL;
    }
    if (p->src[p->pos] == '}') {
      p->pos++;
      return v;
    }
    if (p->src[p->pos] != ',') {
      json_free(v);
      return NULL;
    }
    p->pos++;
  }
}

static JsonValue *json_parse_value(JsonParser *p, int depth) {
  if (depth > 32) return NULL;
  json_skip_ws(p);
  if (p->pos >= p->len) return NULL;
  char c = p->src[p->pos];
  if (c == '{') return json_parse_object(p, depth);
  if (c == '[') return json_parse_array(p, depth);
  if (c == '"') {
    char *s = json_parse_raw_string(p);
    if (!s) return NULL;
    JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
    if (!v) {
      free(s);
      return NULL;
    }
    v->type = JSON_STRING;
    v->str_val = s;
    return v;
  }
  if (p->pos + 4 <= p->len && memcmp(p->src + p->pos, "true", 4) == 0) {
    p->pos += 4;
    JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
    if (!v) return NULL;
    v->type = JSON_BOOL;
    v->bool_val = true;
    return v;
  }
  if (p->pos + 5 <= p->len && memcmp(p->src + p->pos, "false", 5) == 0) {
    p->pos += 5;
    JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
    if (!v) return NULL;
    v->type = JSON_BOOL;
    v->bool_val = false;
    return v;
  }
  if (p->pos + 4 <= p->len && memcmp(p->src + p->pos, "null", 4) == 0) {
    p->pos += 4;
    JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
    if (!v) return NULL;
    v->type = JSON_NULL;
    return v;
  }
  if (c == '-' || (c >= '0' && c <= '9')) {
    if (p->src[p->pos] == '-') p->pos++;
    if (p->pos >= p->len || p->src[p->pos] < '0' || p->src[p->pos] > '9') return NULL;
    while (p->pos < p->len && p->src[p->pos] >= '0' && p->src[p->pos] <= '9') p->pos++;
    if (p->pos < p->len && p->src[p->pos] == '.') {
      p->pos++;
      if (p->pos >= p->len || p->src[p->pos] < '0' || p->src[p->pos] > '9') return NULL;
      while (p->pos < p->len && p->src[p->pos] >= '0' && p->src[p->pos] <= '9') p->pos++;
    }
    if (p->pos < p->len && (p->src[p->pos] == 'e' || p->src[p->pos] == 'E')) {
      p->pos++;
      if (p->pos < p->len && (p->src[p->pos] == '+' || p->src[p->pos] == '-')) p->pos++;
      if (p->pos >= p->len || p->src[p->pos] < '0' || p->src[p->pos] > '9') return NULL;
      while (p->pos < p->len && p->src[p->pos] >= '0' && p->src[p->pos] <= '9') p->pos++;
    }
    JsonValue *v = (JsonValue *)calloc(1, sizeof(JsonValue));
    if (!v) return NULL;
    v->type = JSON_NUMBER;
    return v;
  }
  return NULL;
}

static JsonValue *json_parse(const char *src, size_t len) {
  JsonParser p = {src, len, 0};
  JsonValue *v = json_parse_value(&p, 0);
  if (!v) return NULL;
  json_skip_ws(&p);
  if (p.pos != p.len) {
    json_free(v);
    return NULL;
  }
  return v;
}

static const JsonValue *json_get(const JsonValue *obj, const char *key) {
  if (!obj || obj->type != JSON_OBJECT) return NULL;
  for (size_t i = 0; i < obj->entry_count; i++) {
    if (strcmp(obj->entries[i].key, key) == 0) return obj->entries[i].value;
  }
  return NULL;
}

static const char *json_get_string(const JsonValue *obj, const char *key) {
  const JsonValue *v = json_get(obj, key);
  return (v && v->type == JSON_STRING) ? v->str_val : NULL;
}

static char *json_quote_string(const char *s) {
  char *buf = (char *)malloc(64);
  if (!buf) return NULL;
  buf[0] = '\0';
  size_t len = 0, cap = 64;
  if (!buf_append(&buf, &len, &cap, "\"", 1)) {
    free(buf);
    return NULL;
  }
  for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
    char esc[8];
    const char *add = NULL;
    size_t add_len = 0;
    if (*p == '"') {
      add = "\\\"";
      add_len = 2;
    } else if (*p == '\\') {
      add = "\\\\";
      add_len = 2;
    } else if (*p == '\b') {
      add = "\\b";
      add_len = 2;
    } else if (*p == '\f') {
      add = "\\f";
      add_len = 2;
    } else if (*p == '\n') {
      add = "\\n";
      add_len = 2;
    } else if (*p == '\r') {
      add = "\\r";
      add_len = 2;
    } else if (*p == '\t') {
      add = "\\t";
      add_len = 2;
    } else if (*p < 0x20) {
      snprintf(esc, sizeof(esc), "\\u%04x", (unsigned int)*p);
      add = esc;
      add_len = 6;
    } else {
      esc[0] = (char)*p;
      add = esc;
      add_len = 1;
    }
    if (!buf_append(&buf, &len, &cap, add, add_len)) {
      free(buf);
      return NULL;
    }
  }
  if (!buf_append(&buf, &len, &cap, "\"", 1)) {
    free(buf);
    return NULL;
  }
  return buf;
}

// ---------------------------------------------------------------------------
// Marker guard & private descriptor sealing
// ---------------------------------------------------------------------------

typedef struct {
  const char *paths[3];  // [0]=directory, [1]=allow, [2]=deny
  struct stat original[3];
} MarkerGuard;

static bool private_descriptors(int first, const char **err_code) {
  for (int fd = first; fd <= 7; fd++) {
    int flags = fcntl(fd, F_GETFD);
    if (flags < 0 || fcntl(fd, F_SETFD, flags | FD_CLOEXEC) < 0) {
      *err_code = "host_private_descriptor_unavailable";
      return false;
    }
  }
  return true;
}

static bool marker_validate(const MarkerGuard *g, const char **err_code) {
  uid_t uid = getuid();
  for (int i = 0; i < 3; i++) {
    struct stat current;
    struct stat held;
    char resolved[PATH_MAX];
    if (lstat(g->paths[i], &current) != 0 || fstat(5 + i, &held) != 0) {
      *err_code = "host_process_marker_changed";
      return false;
    }
    mode_t expected_mode = (i == 0) ? 0700 : 0600;
    bool kind_ok = (i == 0) ? S_ISDIR(current.st_mode) : S_ISREG(current.st_mode);
    if (current.st_dev != g->original[i].st_dev || current.st_ino != g->original[i].st_ino ||
        held.st_dev != g->original[i].st_dev || held.st_ino != g->original[i].st_ino ||
        current.st_uid != uid || (current.st_mode & 07777) != expected_mode || !kind_ok ||
        realpath(g->paths[i], resolved) == NULL || strcmp(resolved, g->paths[i]) != 0) {
      *err_code = "host_process_marker_changed";
      return false;
    }
  }
  return true;
}

static bool marker_init(MarkerGuard *g, const JsonValue *marker_obj, const char **err_code) {
  g->paths[0] = json_get_string(marker_obj, "directory");
  g->paths[1] = json_get_string(marker_obj, "allow");
  g->paths[2] = json_get_string(marker_obj, "deny");
  if (!g->paths[0] || !g->paths[1] || !g->paths[2]) {
    *err_code = "host_process_marker_changed";
    return false;
  }
  for (int i = 0; i < 3; i++) {
    if (fstat(5 + i, &g->original[i]) != 0) {
      *err_code = "host_process_marker_changed";
      return false;
    }
  }
  return marker_validate(g, err_code);
}

static bool marker_remove(const MarkerGuard *g, const char **err_code) {
  if (!marker_validate(g, err_code)) return false;
  (void)unlink(g->paths[1]);
  (void)unlink(g->paths[2]);
  for (int fd = 5; fd <= 7; fd++) close(fd);
  return true;
}

static char *build_sandbox_profile(const MarkerGuard *g) {
  char *dir_q = json_quote_string(g->paths[0]);
  char *allow_q = json_quote_string(g->paths[1]);
  if (!dir_q || !allow_q) {
    free(dir_q);
    free(allow_q);
    return NULL;
  }
  const char *p1 = "(version 1)(allow default)(deny file-read* (require-all (subpath ";
  const char *p2 = ")(require-not (literal ";
  const char *p3 = "))))(deny file-write* (subpath ";
  const char *p4 = "))";
  size_t total = strlen(p1) + strlen(dir_q) + strlen(p2) + strlen(allow_q) + strlen(p3) +
                 strlen(dir_q) + strlen(p4) + 1;
  char *out = (char *)malloc(total);
  if (out) {
    snprintf(out, total, "%s%s%s%s%s%s%s", p1, dir_q, p2, allow_q, p3, dir_q, p4);
  }
  free(dir_q);
  free(allow_q);
  return out;
}

// ---------------------------------------------------------------------------
// Process identity, sandbox check, enumeration, signaling, and cleanup
// ---------------------------------------------------------------------------

typedef struct {
  pid_t pid;
  uint64_t unique;
  uint64_t parent;
  uint32_t pidversion;
  uint32_t token[8];
} ProcIdentity;

static bool read_identity(pid_t pid, ProcIdentity *out) {
  uint8_t data[56];
  if (fn_proc_pidinfo(pid, PROC_PIDUNIQIDENTIFIERINFO, 0, data, (int)sizeof(data)) !=
      (int)sizeof(data)) {
    return false;
  }
  uint64_t unique = 0, parent = 0;
  uint32_t pidversion = 0;
  memcpy(&unique, data + 16, sizeof(unique));
  memcpy(&parent, data + 24, sizeof(parent));
  memcpy(&pidversion, data + 32, sizeof(pidversion));
  memset(out, 0, sizeof(*out));
  out->pid = pid;
  out->unique = unique;
  out->parent = parent;
  out->pidversion = pidversion;
  out->token[5] = (uint32_t)pid;
  out->token[7] = pidversion;
  return true;
}

static bool is_zombie(pid_t pid) {
  uint8_t state[64];
  if (fn_proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 1, state, (int)sizeof(state)) !=
      (int)sizeof(state)) {
    return false;
  }
  uint32_t status = 0;
  memcpy(&status, state + 12, sizeof(status));
  return status == SZOMB;
}

// Returns 1 if allowed, 0 if denied, -1 on error (sets *err_code).
static int sandbox_allowed(pid_t pid, const char *path, const char **err_code) {
  int res = fn_sandbox_check(pid, "file-read-data", SANDBOX_FILTER_PATH | g_sandbox_no_report, path);
  if (res < 0) {
    *err_code = "host_process_label_unavailable";
    return -1;
  }
  return res == 0 ? 1 : 0;
}

// Returns 1 if matches, 0 if not, -1 on error (sets *err_code).
static int matches_marker(pid_t pid, const MarkerGuard *marker, const char **err_code) {
  if (!marker_validate(marker, err_code)) return -1;
  int pos = sandbox_allowed(pid, marker->paths[1], err_code);
  if (pos < 0) return -1;
  int matched = 0;
  if (pos == 1) {
    int neg = sandbox_allowed(pid, marker->paths[2], err_code);
    if (neg < 0) return -1;
    matched = (neg == 0) ? 1 : 0;
  }
  if (!marker_validate(marker, err_code)) return -1;
  return matched;
}

static bool enumerate_pids(pid_t **out_pids, size_t *out_count, const char **err_code) {
  uid_t uid = getuid();
  pid_t self = getpid();
  for (;;) {
    int length = fn_proc_listpids(PROC_UID_ONLY, uid, NULL, 0);
    if (length <= 0) {
      *err_code = "host_process_list_unavailable";
      return false;
    }
    int cap = length + 4096;
    int32_t *buf = (int32_t *)malloc((size_t)cap);
    if (!buf) {
      *err_code = "host_process_list_unavailable";
      return false;
    }
    int size = fn_proc_listpids(PROC_UID_ONLY, uid, buf, cap);
    if (size <= 0) {
      free(buf);
      *err_code = "host_process_list_unavailable";
      return false;
    }
    if (size == cap) {
      free(buf);
      continue;
    }
    size_t raw_count = (size_t)size / sizeof(int32_t);
    pid_t *pids = (pid_t *)malloc(raw_count * sizeof(pid_t) + 1);
    if (!pids) {
      free(buf);
      *err_code = "host_process_list_unavailable";
      return false;
    }
    size_t count = 0;
    for (size_t i = 0; i < raw_count; i++) {
      if (buf[i] > 0 && buf[i] != self) pids[count++] = (pid_t)buf[i];
    }
    free(buf);
    *out_pids = pids;
    *out_count = count;
    return true;
  }
}

// Returns 1 if signaled, 0 if ESRCH, -1 on error.
static int send_token_signal(ProcIdentity *target, int signum, const char **err_code) {
  int res = fn_proc_signal_with_audittoken(target->token, signum);
  if (res != 0 && res != ESRCH) {
    *err_code = "host_process_signal_unavailable";
    return -1;
  }
  return res == 0 ? 1 : 0;
}

typedef struct {
  uint64_t *items;
  size_t count;
  size_t cap;
} U64Set;

static bool set_has(const U64Set *s, uint64_t val) {
  for (size_t i = 0; i < s->count; i++) {
    if (s->items[i] == val) return true;
  }
  return false;
}

static bool set_add(U64Set *s, uint64_t val) {
  if (set_has(s, val)) return false;
  if (s->count == s->cap) {
    size_t next = s->cap ? s->cap * 2 : 16;
    uint64_t *grown = (uint64_t *)realloc(s->items, next * sizeof(uint64_t));
    if (!grown) return false;
    s->items = grown;
    s->cap = next;
  }
  s->items[s->count++] = val;
  return true;
}

typedef struct {
  uint64_t unique;
  uint32_t pidversion;
} SnapshotKey;

static int cmp_snapshot_key(const void *a, const void *b) {
  const SnapshotKey *ka = (const SnapshotKey *)a;
  const SnapshotKey *kb = (const SnapshotKey *)b;
  if (ka->unique != kb->unique) return ka->unique < kb->unique ? -1 : 1;
  if (ka->pidversion != kb->pidversion) return ka->pidversion < kb->pidversion ? -1 : 1;
  return 0;
}

static bool cleanup_tree(const ProcIdentity *root, const MarkerGuard *marker, U64Set *family,
                         int budget_ms, pid_t tracked_child, bool *tracked_exited,
                         int *tracked_code, const char **err_code) {
  if (!marker_validate(marker, err_code)) return false;
  if (root) {
    ProcIdentity current;
    if (read_identity(root->pid, &current) && current.unique == root->unique) {
      if (send_token_signal(&current, SIGSTOP, err_code) < 0) return false;
      if (send_token_signal(&current, SIGKILL, err_code) < 0) return false;
    }
  }
  int64_t deadline = now_ms() + budget_ms;
  SnapshotKey *empty_snap = NULL;
  size_t empty_count = 0;
  bool has_empty = false;

  while (now_ms() < deadline) {
    if (tracked_child > 0 && tracked_exited && !*tracked_exited) {
      int ws = 0;
      if (waitpid(tracked_child, &ws, WNOHANG) == tracked_child) {
        *tracked_exited = true;
        if (tracked_code) *tracked_code = WIFEXITED(ws) ? WEXITSTATUS(ws) : 1;
      }
    }
    pid_t *pids = NULL;
    size_t pid_count = 0;
    if (!enumerate_pids(&pids, &pid_count, err_code)) {
      free(empty_snap);
      return false;
    }
    ProcIdentity *identities = (ProcIdentity *)malloc(pid_count * sizeof(ProcIdentity) + 1);
    ProcIdentity *owned = (ProcIdentity *)malloc(pid_count * sizeof(ProcIdentity) + 1);
    if (!identities || !owned) {
      free(pids);
      free(identities);
      free(owned);
      free(empty_snap);
      *err_code = "host_stop_unconfirmed";
      return false;
    }
    size_t id_count = 0;
    size_t owned_count = 0;
    bool stable = true;

    for (size_t i = 0; i < pid_count; i++) {
      ProcIdentity target;
      if (read_identity(pids[i], &target)) {
        identities[id_count++] = target;
      } else if (!is_zombie(pids[i])) {
        stable = false;
      }
    }
    free(pids);

    bool changed;
    do {
      changed = false;
      for (size_t i = 0; i < id_count; i++) {
        if (set_has(family, identities[i].parent) && !set_has(family, identities[i].unique)) {
          set_add(family, identities[i].unique);
          changed = true;
        }
      }
    } while (changed);

    bool failed = false;
    for (size_t i = 0; i < id_count; i++) {
      const ProcIdentity *before = &identities[i];
      bool match = set_has(family, before->unique);
      if (!match) {
        const char *merr = NULL;
        int mres = matches_marker(before->pid, marker, &merr);
        if (mres < 0) {
          if (merr && strcmp(merr, "host_process_marker_changed") != 0) {
            ProcIdentity check_id;
            if (!read_identity(before->pid, &check_id)) {
              stable = false;
              continue;
            }
          }
          *err_code = merr ? merr : "host_process_label_unavailable";
          failed = true;
          break;
        }
        match = (mres == 1);
      }
      if (!match) continue;
      ProcIdentity after;
      if (!read_identity(before->pid, &after) ||
          memcmp(after.token, before->token, sizeof(after.token)) != 0) {
        stable = false;
        continue;
      }
      if (!marker_validate(marker, err_code)) {
        failed = true;
        break;
      }
      int sres = send_token_signal(&after, SIGSTOP, err_code);
      if (sres < 0) {
        failed = true;
        break;
      }
      if (sres == 0) stable = false;
      owned[owned_count++] = after;
    }

    if (!failed) {
      for (size_t i = 0; i < owned_count; i++) {
        if (!marker_validate(marker, err_code) ||
            send_token_signal(&owned[i], SIGKILL, err_code) < 0) {
          failed = true;
          break;
        }
      }
    }

    if (failed) {
      free(identities);
      free(owned);
      free(empty_snap);
      return false;
    }

    if (stable && owned_count == 0) {
      SnapshotKey *snap = (SnapshotKey *)malloc(id_count * sizeof(SnapshotKey) + 1);
      if (!snap) {
        free(identities);
        free(owned);
        free(empty_snap);
        *err_code = "host_stop_unconfirmed";
        return false;
      }
      for (size_t i = 0; i < id_count; i++) {
        snap[i].unique = identities[i].unique;
        snap[i].pidversion = identities[i].pidversion;
      }
      qsort(snap, id_count, sizeof(SnapshotKey), cmp_snapshot_key);
      if (has_empty && empty_count == id_count &&
          (id_count == 0 || memcmp(empty_snap, snap, id_count * sizeof(SnapshotKey)) == 0)) {
        free(snap);
        free(identities);
        free(owned);
        free(empty_snap);
        return marker_validate(marker, err_code);
      }
      free(empty_snap);
      empty_snap = snap;
      empty_count = id_count;
      has_empty = true;
    } else {
      free(empty_snap);
      empty_snap = NULL;
      empty_count = 0;
      has_empty = false;
    }

    free(identities);
    free(owned);
    sleep_ms(20);
  }

  free(empty_snap);
  *err_code = "host_stop_unconfirmed";
  return false;
}

// ---------------------------------------------------------------------------
// Probe mode
// ---------------------------------------------------------------------------

static int run_probe(const char *marker_json) {
  const char *err_code = "host_owner_initialization_failed";
  JsonValue *marker_val = json_parse(marker_json, strlen(marker_json));
  if (!marker_val) {
    write_failure(err_code);
    return 1;
  }
  MarkerGuard marker;
  if (!marker_init(&marker, marker_val, &err_code) || !private_descriptors(5, &err_code)) {
    json_free(marker_val);
    write_failure(err_code);
    return 1;
  }
  char *profile = build_sandbox_profile(&marker);
  if (!profile) {
    json_free(marker_val);
    write_failure("host_owner_initialization_failed");
    return 1;
  }

  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attr;
  posix_spawn_file_actions_init(&actions);
  posix_spawnattr_init(&attr);
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT);
  posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, "/dev/null", O_WRONLY, 0);
  posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);

  char *spawn_argv[] = {"/usr/bin/sandbox-exec", "-p", profile, "/bin/sleep", "5", NULL};
  char *spawn_envp[] = {NULL};
  pid_t child_pid = -1;
  int sp_err = posix_spawn(&child_pid, spawn_argv[0], &actions, &attr, spawn_argv, spawn_envp);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);
  free(profile);

  if (sp_err != 0 || child_pid <= 0) {
    json_free(marker_val);
    write_failure("host_owner_initialization_failed");
    return 1;
  }

  const char *stage = "label";
  bool has_root = false;
  ProcIdentity root;
  memset(&root, 0, sizeof(root));
  bool positive = false;
  bool negative = false;
  bool self_match = false;
  bool exited = false;
  bool ok = false;

  for (int attempt = 0; attempt < 50; attempt++) {
    has_root = read_identity(child_pid, &root);
    if (has_root) {
      int pos = sandbox_allowed(child_pid, marker.paths[1], &err_code);
      if (pos < 0) goto probe_fail;
      int neg = sandbox_allowed(child_pid, marker.paths[2], &err_code);
      if (neg < 0) goto probe_fail;
      positive = (pos == 1);
      negative = (neg == 1);
      if (positive && !negative) break;
    }
    sleep_ms(10);
  }
  {
    int sm = matches_marker(getpid(), &marker, &err_code);
    if (sm < 0) goto probe_fail;
    self_match = (sm == 1);
  }
  if (!has_root || !positive || negative || self_match) {
    err_code = "host_process_label_unavailable";
    goto probe_fail;
  }

  stage = "signal";
  bool signaled = false;
  for (int attempt = 0; attempt < 20; attempt++) {
    ProcIdentity current;
    if (!read_identity(child_pid, &current) || current.unique != root.unique) break;
    int s1 = send_token_signal(&current, SIGSTOP, &err_code);
    if (s1 < 0) goto probe_fail;
    int s2 = (s1 == 1) ? send_token_signal(&current, SIGKILL, &err_code) : 0;
    if (s2 < 0) goto probe_fail;
    if (s1 == 1 && s2 == 1) {
      signaled = true;
      break;
    }
    sleep_ms(25);
  }
  if (!signaled) {
    err_code = "host_process_signal_unavailable";
    goto probe_fail;
  }

  stage = "exit";
  {
    int ws = 0;
    while (waitpid(child_pid, &ws, 0) < 0 && errno == EINTR) {
    }
    exited = true;
  }

  stage = "cleanup";
  {
    U64Set family = {NULL, 0, 0};
    set_add(&family, root.unique);
    bool cleaned = cleanup_tree(&root, &marker, &family, 6000, -1, NULL, NULL, &err_code);
    free(family.items);
    if (!cleaned || !marker_remove(&marker, &err_code)) goto probe_fail;
  }

  ok = true;

probe_fail:
  if (!exited && child_pid > 0) {
    int ws = 0;
    if (waitpid(child_pid, &ws, WNOHANG) == child_pid) {
      exited = true;
    } else {
      kill(child_pid, SIGKILL);
      while (waitpid(child_pid, &ws, 0) < 0 && errno == EINTR) {
      }
    }
  }
  json_free(marker_val);
  if (!ok) {
    char diag[512];
    int n = snprintf(
        diag, sizeof(diag),
        "host_owner_probe {\"stage\":\"%s\",\"identity\":%s,\"positive\":%s,\"negative\":%s,"
        "\"selfMatch\":%s,\"exited\":%s}\n",
        stage, has_root ? "true" : "false", positive ? "true" : "false",
        negative ? "true" : "false", self_match ? "true" : "false", exited ? "true" : "false");
    if (n > 0) {
      write_all(STDERR_FILENO, diag, (size_t)(n < (int)sizeof(diag) ? n : (int)sizeof(diag) - 1));
    }
    write_failure(err_code);
    return 1;
  }
  write_all(STDOUT_FILENO, PROBE_OK_TOKEN, sizeof(PROBE_OK_TOKEN) - 1);
  return 0;
}

// ---------------------------------------------------------------------------
// Run mode
// ---------------------------------------------------------------------------

static void on_stop_signal(int sig) {
  (void)sig;
  g_sig_stop = 1;
  if (g_self_pipe[1] >= 0) {
    char b = 1;
    (void)write(g_self_pipe[1], &b, 1);
  }
}

static void on_sigchld(int sig) {
  (void)sig;
  if (g_self_pipe[1] >= 0) {
    char b = 2;
    (void)write(g_self_pipe[1], &b, 1);
  }
}

static void drain_self_pipe(void) {
  char buf[64];
  while (read(g_self_pipe[0], buf, sizeof(buf)) > 0) {
  }
}

static int confirm_clean_and_exit(int code) {
  write_all(4, "clean\n", 6);
  close(4);
  return code;
}

static int run_supervisor(void) {
  signal(SIGPIPE, SIG_IGN);
  if (pipe(g_self_pipe) != 0) {
    write_failure("host_owner_initialization_failed");
    return 1;
  }
  for (int i = 0; i < 2; i++) {
    int fdf = fcntl(g_self_pipe[i], F_GETFD);
    if (fdf >= 0) fcntl(g_self_pipe[i], F_SETFD, fdf | FD_CLOEXEC);
    int fl = fcntl(g_self_pipe[i], F_GETFL);
    if (fl >= 0) fcntl(g_self_pipe[i], F_SETFL, fl | O_NONBLOCK);
  }

  struct sigaction sa_stop;
  memset(&sa_stop, 0, sizeof(sa_stop));
  sa_stop.sa_handler = on_stop_signal;
  sigaction(SIGINT, &sa_stop, NULL);
  sigaction(SIGTERM, &sa_stop, NULL);
  sigaction(SIGHUP, &sa_stop, NULL);

  struct sigaction sa_chld;
  memset(&sa_chld, 0, sizeof(sa_chld));
  sa_chld.sa_handler = on_sigchld;
  sigaction(SIGCHLD, &sa_chld, NULL);

  // Read one bootstrap JSON line from fd 3 before touching marker handles (fds 5/6/7).
  char *config = (char *)malloc(4096);
  if (!config) {
    write_failure("host_owner_initialization_failed");
    return 1;
  }
  size_t config_len = 0, config_cap = 4096;
  char *newline = NULL;
  bool control_eof = false;

  while (!newline) {
    if (g_sig_stop) {
      free(config);
      return confirm_clean_and_exit(0);
    }
    struct pollfd pfds[2] = {
        {.fd = 3, .events = POLLIN},
        {.fd = g_self_pipe[0], .events = POLLIN},
    };
    int pr = poll(pfds, 2, -1);
    if (pr < 0) {
      if (errno == EINTR) continue;
      free(config);
      return confirm_clean_and_exit(0);
    }
    if (pfds[1].revents & POLLIN) {
      drain_self_pipe();
      if (g_sig_stop) {
        free(config);
        return confirm_clean_and_exit(0);
      }
    }
    if (pfds[0].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) {
      if (config_len + 4096 > config_cap) {
        size_t next = config_cap * 2;
        if (next > MAX_CONTROL_BYTES + 4096) next = MAX_CONTROL_BYTES + 4096;
        char *grown = (char *)realloc(config, next);
        if (!grown) {
          free(config);
          write_failure("host_owner_initialization_failed");
          return 1;
        }
        config = grown;
        config_cap = next;
      }
      ssize_t n = read(3, config + config_len, config_cap - config_len);
      if (n <= 0) {
        if (n < 0 && errno == EINTR) continue;
        // EOF or error before bootstrap: confirm clean without launching.
        free(config);
        return confirm_clean_and_exit(0);
      }
      config_len += (size_t)n;
      if (config_len > MAX_CONTROL_BYTES) {
        free(config);
        return 1;
      }
      newline = (char *)memchr(config, '\n', config_len);
    }
  }

  size_t line_len = (size_t)(newline - config);
  JsonValue *req = json_parse(config, line_len);
  free(config);
  if (!req || req->type != JSON_OBJECT) {
    json_free(req);
    write_failure("host_owner_initialization_failed");
    return 1;
  }

  const char *err_code = "host_owner_initialization_failed";
  const JsonValue *marker_val = json_get(req, "marker");
  const JsonValue *argv_val = json_get(req, "argv");
  const JsonValue *env_val = json_get(req, "env");
  const JsonValue *sandbox_val = json_get(req, "sandboxRoot");
  const char *cwd = json_get_string(req, "cwd");
  bool sandbox_root = (sandbox_val && sandbox_val->type == JSON_BOOL && sandbox_val->bool_val);

  if (!marker_val || !argv_val || argv_val->type != JSON_ARRAY || argv_val->item_count == 0 ||
      !cwd) {
    json_free(req);
    write_failure("host_owner_initialization_failed");
    return 1;
  }

  MarkerGuard marker;
  if (!marker_init(&marker, marker_val, &err_code) || !private_descriptors(3, &err_code)) {
    json_free(req);
    write_failure(err_code);
    return 1;
  }

  char *profile = NULL;
  if (sandbox_root) {
    profile = build_sandbox_profile(&marker);
    if (!profile) {
      json_free(req);
      write_failure("host_owner_initialization_failed");
      return 1;
    }
  }

  size_t prefix = sandbox_root ? 3 : 0;
  char **spawn_argv = (char **)calloc(prefix + argv_val->item_count + 1, sizeof(char *));
  if (!spawn_argv) {
    free(profile);
    json_free(req);
    write_failure("host_owner_initialization_failed");
    return 1;
  }
  if (sandbox_root) {
    spawn_argv[0] = "/usr/bin/sandbox-exec";
    spawn_argv[1] = "-p";
    spawn_argv[2] = profile;
  }
  for (size_t i = 0; i < argv_val->item_count; i++) {
    if (argv_val->items[i]->type != JSON_STRING) {
      free(spawn_argv);
      free(profile);
      json_free(req);
      write_failure("host_owner_initialization_failed");
      return 1;
    }
    spawn_argv[prefix + i] = argv_val->items[i]->str_val;
  }

  size_t env_cap = (env_val && env_val->type == JSON_OBJECT) ? env_val->entry_count : 0;
  char **spawn_envp = (char **)calloc(env_cap + 1, sizeof(char *));
  size_t env_count = 0;
  if (!spawn_envp) {
    free(spawn_argv);
    free(profile);
    json_free(req);
    write_failure("host_owner_initialization_failed");
    return 1;
  }
  if (env_val && env_val->type == JSON_OBJECT) {
    for (size_t i = 0; i < env_val->entry_count; i++) {
      if (env_val->entries[i].value->type != JSON_STRING) continue;
      const char *k = env_val->entries[i].key;
      const char *v = env_val->entries[i].value->str_val;
      size_t klen = strlen(k), vlen = strlen(v);
      char *pair = (char *)malloc(klen + 1 + vlen + 1);
      if (!pair) {
        for (size_t j = 0; j < env_count; j++) free(spawn_envp[j]);
        free(spawn_envp);
        free(spawn_argv);
        free(profile);
        json_free(req);
        write_failure("host_owner_initialization_failed");
        return 1;
      }
      memcpy(pair, k, klen);
      pair[klen] = '=';
      memcpy(pair + klen + 1, v, vlen + 1);
      spawn_envp[env_count++] = pair;
    }
  }

  posix_spawn_file_actions_t actions;
  posix_spawnattr_t attr;
  posix_spawn_file_actions_init(&actions);
  posix_spawnattr_init(&attr);

  sigset_t def_sigs;
  sigemptyset(&def_sigs);
  sigaddset(&def_sigs, SIGINT);
  sigaddset(&def_sigs, SIGTERM);
  sigaddset(&def_sigs, SIGHUP);
  sigaddset(&def_sigs, SIGCHLD);
  sigaddset(&def_sigs, SIGPIPE);
  posix_spawnattr_setsigdefault(&attr, &def_sigs);
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF);

  posix_spawn_file_actions_addchdir_np(&actions, cwd);
  posix_spawn_file_actions_addinherit_np(&actions, STDIN_FILENO);
  posix_spawn_file_actions_addinherit_np(&actions, STDOUT_FILENO);
  posix_spawn_file_actions_addinherit_np(&actions, STDERR_FILENO);

  pid_t child_pid = -1;
  int sp_err = posix_spawn(&child_pid, spawn_argv[0], &actions, &attr, spawn_argv, spawn_envp);
  posix_spawn_file_actions_destroy(&actions);
  posix_spawnattr_destroy(&attr);

  for (size_t i = 0; i < env_count; i++) free(spawn_envp[i]);
  free(spawn_envp);
  free(spawn_argv);
  free(profile);

  int code = 0;
  bool child_exited = false;
  bool has_root = false;
  bool unavailable_root = false;
  ProcIdentity root;
  memset(&root, 0, sizeof(root));

  if (sp_err != 0 || child_pid <= 0) {
    code = 1;
    child_exited = true;
    control_eof = true;
  } else {
    // Release the parent's stdin read-end in the supervisor so the parent observes EPIPE
    // immediately if the child closes stdin or exits.
    close(STDIN_FILENO);
    has_root = read_identity(child_pid, &root);
    if (!has_root) {
      int ws = 0;
      if (waitpid(child_pid, &ws, WNOHANG) == child_pid) {
        child_exited = true;
        code = WIFEXITED(ws) ? WEXITSTATUS(ws) : 1;
      } else {
        unavailable_root = true;
        code = 1;
        control_eof = true;
      }
    }
  }

  while (!child_exited && !control_eof && !g_sig_stop) {
    int ws = 0;
    if (waitpid(child_pid, &ws, WNOHANG) == child_pid) {
      child_exited = true;
      code = WIFEXITED(ws) ? WEXITSTATUS(ws) : 1;
      break;
    }
    struct pollfd pfds[2] = {
        {.fd = 3, .events = POLLIN},
        {.fd = g_self_pipe[0], .events = POLLIN},
    };
    int pr = poll(pfds, 2, -1);
    if (pr < 0) {
      if (errno == EINTR) continue;
      control_eof = true;
      break;
    }
    if (pfds[1].revents & POLLIN) {
      drain_self_pipe();
    }
    if (pfds[0].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) {
      char discard[256];
      ssize_t n = read(3, discard, sizeof(discard));
      if (n <= 0) {
        if (n < 0 && errno == EINTR) continue;
        control_eof = true;
      }
    }
  }

  // Keep owning after a failed bounded cleanup attempt; the desktop can retry Stop/Quit.
  U64Set family = {NULL, 0, 0};
  if (has_root) set_add(&family, root.unique);
  for (;;) {
    if (!child_exited && child_pid > 0) {
      int ws = 0;
      if (waitpid(child_pid, &ws, WNOHANG) == child_pid) {
        child_exited = true;
        code = WIFEXITED(ws) ? WEXITSTATUS(ws) : 1;
      }
    }
    const char *cerr = NULL;
    if (unavailable_root && !child_exited) {
      sleep_ms(100);
      continue;
    }
    if (cleanup_tree(has_root ? &root : NULL, &marker, &family, 10000, child_pid, &child_exited,
                     &code, &cerr) &&
        marker_remove(&marker, &cerr)) {
      break;
    }
    sleep_ms(100);
  }
  free(family.items);
  json_free(req);
  return confirm_clean_and_exit(code);
}

int main(int argc, char **argv) {
  if (!load_system_apis()) {
    write_failure("host_owner_initialization_failed");
    return 1;
  }
  if (argc >= 3 && strcmp(argv[1], "probe") == 0) {
    return run_probe(argv[2]);
  }
  if (argc == 1 || (argc == 2 && strcmp(argv[1], "run") == 0)) {
    return run_supervisor();
  }
  write_failure("host_owner_initialization_failed");
  return 1;
}
