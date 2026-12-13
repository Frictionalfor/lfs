#define _POSIX_C_SOURCE 200809L
#include "files_model.h"

#include <dirent.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>

static int cmp_items(const void *a, const void *b) {
    const lfs_file_item_t *ia = a;
    const lfs_file_item_t *ib = b;
    if (ia->is_dir != ib->is_dir) return ia->is_dir ? -1 : 1;
    return strcasecmp(ia->name, ib->name);
}

void lfs_files_model_init(lfs_files_model_t *m, const char *start_dir) {
    memset(m, 0, sizeof(*m));
    snprintf(m->cwd, sizeof(m->cwd), "%s", start_dir && *start_dir ? start_dir : "/");
}

void lfs_files_model_free(lfs_files_model_t *m) {
    free(m->items);
    m->items = NULL;
    m->count = 0;
    m->capacity = 0;
}

int lfs_files_model_refresh(lfs_files_model_t *m) {
    DIR *dp = opendir(m->cwd);
    if (!dp) return -1;

    m->count = 0;
    struct dirent *de;
    while ((de = readdir(dp)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        if (!m->show_hidden && de->d_name[0] == '.') continue;

    char full[768];
    int n;
    if (strcmp(m->cwd, "/") == 0) {
        n = snprintf(full, sizeof(full), "/%s", de->d_name);
    } else {
        n = snprintf(full, sizeof(full), "%s/%s", m->cwd, de->d_name);
    }
    if (n < 0 || (size_t)n >= sizeof(full)) continue;
        struct stat st;
        if (lstat(full, &st) != 0) continue;

        if (m->count == m->capacity) {
            size_t new_cap = m->capacity ? m->capacity * 2 : 32;
            lfs_file_item_t *n = realloc(m->items, new_cap * sizeof(*n));
            if (!n) break;
            m->items = n;
            m->capacity = new_cap;
        }
        lfs_file_item_t *it = &m->items[m->count++];
        snprintf(it->name, sizeof(it->name), "%s", de->d_name);
        it->is_dir = S_ISDIR(st.st_mode);
        it->size = (uint64_t)st.st_size;
    }
    closedir(dp);

    if (m->count > 1) {
        qsort(m->items, m->count, sizeof(*m->items), cmp_items);
    }
    if (m->selected >= m->count) {
        m->selected = m->count ? m->count - 1 : 0;
    }
    return 0;
}

int lfs_files_model_up(lfs_files_model_t *m) {
    if (strcmp(m->cwd, "/") == 0) return 0;
    char *slash = strrchr(m->cwd, '/');
    if (!slash) {
        snprintf(m->cwd, sizeof(m->cwd), "/");
    } else if (slash == m->cwd) {
        m->cwd[1] = '\0';
    } else {
        *slash = '\0';
    }
    m->selected = 0;
    return lfs_files_model_refresh(m);
}

int lfs_files_model_activate(lfs_files_model_t *m, char *opened_file_out, size_t out_sz) {
    if (opened_file_out && out_sz > 0) opened_file_out[0] = '\0';
    if (m->count == 0 || m->selected >= m->count) return -1;

    const lfs_file_item_t *sel = &m->items[m->selected];
    char target[768];
    if (strcmp(m->cwd, "/") == 0) {
        snprintf(target, sizeof(target), "/%s", sel->name);
    } else {
        snprintf(target, sizeof(target), "%s/%s", m->cwd, sel->name);
    }

    if (sel->is_dir) {
        if (strlen(target) >= sizeof(m->cwd)) return -1;
        char prev[512];
        memcpy(prev, m->cwd, sizeof(prev));
        memcpy(m->cwd, target, strlen(target) + 1);
        m->selected = 0;
        if (lfs_files_model_refresh(m) != 0) {
            snprintf(m->cwd, sizeof(m->cwd), "%s", prev);
            lfs_files_model_refresh(m);
            return -1;
        }
        return 0;
    }

    if (opened_file_out && out_sz > 0) {
        snprintf(opened_file_out, out_sz, "%s", target);
    }
    return 1;
}
