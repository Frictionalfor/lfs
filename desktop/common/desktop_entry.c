#define _POSIX_C_SOURCE 200809L
#include "desktop_entry.h"

#include <ctype.h>
#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>

static char *trim_ws(char *s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) s[--n] = '\0';
    return s;
}

static void strip_field_codes(const char *raw, char *dst, size_t dst_sz) {
    size_t j = 0;
    for (size_t i = 0; raw[i] && j + 1 < dst_sz; i++) {
        if (raw[i] == '%' && raw[i + 1]) {
            if (raw[i + 1] == '%') {
                dst[j++] = '%';
            }
            i++;
            continue;
        }
        dst[j++] = raw[i];
    }
    dst[j] = '\0';
    char *t = trim_ws(dst);
    if (t != dst) memmove(dst, t, strlen(t) + 1);
}

void lfs_desktop_list_init(lfs_desktop_list_t *list) {
    memset(list, 0, sizeof(*list));
}

void lfs_desktop_list_free(lfs_desktop_list_t *list) {
    free(list->items);
    memset(list, 0, sizeof(*list));
}

int lfs_desktop_parse_file(const char *path, lfs_desktop_entry_t *out) {
    FILE *fp = fopen(path, "r");
    if (!fp) return -1;
    memset(out, 0, sizeof(*out));

    char line[512];
    bool in_desktop_entry = false;
    bool is_app = false;

    while (fgets(line, sizeof(line), fp)) {
        char *p = trim_ws(line);
        if (*p == '\0' || *p == '#') continue;
        if (*p == '[') {
            in_desktop_entry = (strcmp(p, "[Desktop Entry]") == 0);
            continue;
        }
        if (!in_desktop_entry) continue;

        char *eq = strchr(p, '=');
        if (!eq) continue;
        *eq = '\0';
        char *key = trim_ws(p);
        char *val = trim_ws(eq + 1);

        if (strcmp(key, "Type") == 0) {
            is_app = (strcmp(val, "Application") == 0);
        } else if (strcmp(key, "Name") == 0 && out->name[0] == '\0') {
            snprintf(out->name, sizeof(out->name), "%s", val);
        } else if (strcmp(key, "Exec") == 0 && out->exec_cmd[0] == '\0') {
            strip_field_codes(val, out->exec_cmd, sizeof(out->exec_cmd));
        } else if (strcmp(key, "Comment") == 0 && out->comment[0] == '\0') {
            snprintf(out->comment, sizeof(out->comment), "%s", val);
        } else if (strcmp(key, "Terminal") == 0) {
            out->terminal = (strcmp(val, "true") == 0 || strcmp(val, "1") == 0);
        } else if (strcmp(key, "NoDisplay") == 0 || strcmp(key, "Hidden") == 0) {
            if (strcmp(val, "true") == 0 || strcmp(val, "1") == 0) out->hidden = true;
        }
    }
    fclose(fp);
    if (!is_app || out->hidden || out->name[0] == '\0' || out->exec_cmd[0] == '\0') {
        return -1;
    }
    return 0;
}

static void list_push(lfs_desktop_list_t *list, const lfs_desktop_entry_t *e) {
    for (size_t i = 0; i < list->count; i++) {
        if (strcasecmp(list->items[i].name, e->name) == 0 &&
            strcmp(list->items[i].exec_cmd, e->exec_cmd) == 0) {
            return;
        }
    }
    if (list->count == list->capacity) {
        size_t new_cap = list->capacity ? list->capacity * 2 : 16;
        lfs_desktop_entry_t *n = realloc(list->items, new_cap * sizeof(*n));
        if (!n) return;
        list->items = n;
        list->capacity = new_cap;
    }
    list->items[list->count++] = *e;
}

static int cmp_entry(const void *a, const void *b) {
    const lfs_desktop_entry_t *ea = a;
    const lfs_desktop_entry_t *eb = b;
    return strcasecmp(ea->name, eb->name);
}

void lfs_desktop_scan_dir(lfs_desktop_list_t *list, const char *dir) {
    DIR *dp = opendir(dir);
    if (!dp) return;
    struct dirent *de;
    while ((de = readdir(dp)) != NULL) {
        size_t len = strlen(de->d_name);
        if (len < 8 || strcmp(de->d_name + len - 8, ".desktop") != 0) continue;
        char full[512];
        snprintf(full, sizeof(full), "%s/%s", dir, de->d_name);
        lfs_desktop_entry_t entry;
        if (lfs_desktop_parse_file(full, &entry) == 0) {
            list_push(list, &entry);
        }
    }
    closedir(dp);
}

void lfs_desktop_scan_default(lfs_desktop_list_t *list) {
    const char *home = getenv("HOME");
    if (home && *home) {
        char local_apps[512];
        snprintf(local_apps, sizeof(local_apps), "%s/.local/share/applications", home);
        lfs_desktop_scan_dir(list, local_apps);
    }
    lfs_desktop_scan_dir(list, "/usr/share/applications");
    if (list->count > 1) {
        qsort(list->items, list->count, sizeof(*list->items), cmp_entry);
    }
}

static bool str_icontains(const char *hay, const char *needle) {
    if (!needle || !*needle) return true;
    size_t nlen = strlen(needle);
    for (size_t i = 0; hay[i]; i++) {
        if (strncasecmp(hay + i, needle, nlen) == 0) return true;
    }
    return false;
}

size_t lfs_desktop_filter(const lfs_desktop_list_t *src, const char *query,
                          const lfs_desktop_entry_t **out, size_t max_out) {
    size_t n = 0;
    for (size_t i = 0; i < src->count && n < max_out; i++) {
        if (str_icontains(src->items[i].name, query) ||
            str_icontains(src->items[i].exec_cmd, query)) {
            out[n++] = &src->items[i];
        }
    }
    return n;
}

int lfs_desktop_launch(const lfs_desktop_entry_t *entry) {
    if (!entry || entry->exec_cmd[0] == '\0') return -1;
    pid_t pid = fork();
    if (pid < 0) return -1;
    if (pid == 0) {
        setsid();
        if (entry->terminal) {
            execlp("foot", "foot", "-e", "/bin/sh", "-c", entry->exec_cmd, (char *)NULL);
        } else {
            execl("/bin/sh", "sh", "-c", entry->exec_cmd, (char *)NULL);
        }
        _exit(127);
    }
    return 0;
}
