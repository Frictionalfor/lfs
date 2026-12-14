#define _POSIX_C_SOURCE 200809L
#include "files_model.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>

static int cmp_items(const void *a, const void *b) {
    const lfs_file_item_t *ia = a;
    const lfs_file_item_t *ib = b;
    if (ia->is_dir != ib->is_dir) return ia->is_dir ? -1 : 1;
    return strcasecmp(ia->name, ib->name);
}

static bool valid_entry_name(const char *name) {
    if (!name || !*name) return false;
    if (strcmp(name, ".") == 0 || strcmp(name, "..") == 0) return false;
    return strchr(name, '/') == NULL;
}

static int join_cwd_name(const char *cwd, const char *name, char *out, size_t out_sz) {
    int n;
    if (strcmp(cwd, "/") == 0) {
        n = snprintf(out, out_sz, "/%s", name);
    } else {
        n = snprintf(out, out_sz, "%s/%s", cwd, name);
    }
    return (n < 0 || (size_t)n >= out_sz) ? -1 : 0;
}

static int remove_at(int parent_fd, const char *name) {
    if (unlinkat(parent_fd, name, 0) == 0) {
        return 0;
    }
    if (errno != EISDIR && errno != EPERM) {
        return -1;
    }
    int fd = openat(parent_fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW);
    if (fd < 0) return -1;
    DIR *dp = fdopendir(fd);
    if (!dp) {
        close(fd);
        return -1;
    }
    struct dirent *de;
    while ((de = readdir(dp)) != NULL) {
        if (strcmp(de->d_name, ".") == 0 || strcmp(de->d_name, "..") == 0) continue;
        if (remove_at(fd, de->d_name) != 0) {
            closedir(dp);
            return -1;
        }
    }
    closedir(dp);
    return unlinkat(parent_fd, name, AT_REMOVEDIR);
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

void lfs_files_model_ensure_visible(lfs_files_model_t *m, size_t max_rows) {
    if (max_rows == 0 || m->count == 0) {
        m->scroll_offset = 0;
        return;
    }
    if (m->selected < m->scroll_offset) {
        m->scroll_offset = m->selected;
    } else if (m->selected >= m->scroll_offset + max_rows) {
        m->scroll_offset = m->selected - max_rows + 1;
    }
    if (m->count <= max_rows) {
        m->scroll_offset = 0;
    } else if (m->scroll_offset > m->count - max_rows) {
        m->scroll_offset = m->count - max_rows;
    }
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
        if (join_cwd_name(m->cwd, de->d_name, full, sizeof(full)) != 0) continue;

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
    m->scroll_offset = 0;
    return lfs_files_model_refresh(m);
}

int lfs_files_model_selected_path(const lfs_files_model_t *m, char *out, size_t out_sz) {
    if (m->count == 0 || m->selected >= m->count) return -1;
    return join_cwd_name(m->cwd, m->items[m->selected].name, out, out_sz);
}

int lfs_files_model_activate(lfs_files_model_t *m, char *opened_file_out, size_t out_sz) {
    if (opened_file_out && out_sz > 0) opened_file_out[0] = '\0';
    char target[768];
    if (lfs_files_model_selected_path(m, target, sizeof(target)) != 0) return -1;

    if (m->items[m->selected].is_dir) {
        if (strlen(target) >= sizeof(m->cwd)) return -1;
        char prev[512];
        memcpy(prev, m->cwd, sizeof(prev));
        memcpy(m->cwd, target, strlen(target) + 1);
        m->selected = 0;
        m->scroll_offset = 0;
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

static void select_by_name(lfs_files_model_t *m, const char *name) {
    for (size_t i = 0; i < m->count; i++) {
        if (strcmp(m->items[i].name, name) == 0) {
            m->selected = i;
            return;
        }
    }
}

int lfs_files_model_mkdir(lfs_files_model_t *m, const char *name) {
    if (!valid_entry_name(name)) return -1;
    char target[768];
    if (join_cwd_name(m->cwd, name, target, sizeof(target)) != 0) return -1;
    if (mkdir(target, 0755) != 0) return -1;
    if (lfs_files_model_refresh(m) != 0) return -1;
    select_by_name(m, name);
    return 0;
}

int lfs_files_model_touch(lfs_files_model_t *m, const char *name) {
    if (!valid_entry_name(name)) return -1;
    char target[768];
    if (join_cwd_name(m->cwd, name, target, sizeof(target)) != 0) return -1;
    int fd = open(target, O_CREAT | O_EXCL | O_WRONLY, 0644);
    if (fd < 0) return -1;
    close(fd);
    if (lfs_files_model_refresh(m) != 0) return -1;
    select_by_name(m, name);
    return 0;
}

int lfs_files_model_rename(lfs_files_model_t *m, const char *new_name) {
    if (!valid_entry_name(new_name)) return -1;
    char src[768], dst[768];
    if (lfs_files_model_selected_path(m, src, sizeof(src)) != 0) return -1;
    if (join_cwd_name(m->cwd, new_name, dst, sizeof(dst)) != 0) return -1;
    if (rename(src, dst) != 0) return -1;
    if (lfs_files_model_refresh(m) != 0) return -1;
    select_by_name(m, new_name);
    return 0;
}

int lfs_files_model_delete(lfs_files_model_t *m) {
    char target[768];
    if (lfs_files_model_selected_path(m, target, sizeof(target)) != 0) return -1;
    if (remove_at(AT_FDCWD, target) != 0) return -1;
    return lfs_files_model_refresh(m);
}
