#ifndef LFS_DESKTOP_ENTRY_H
#define LFS_DESKTOP_ENTRY_H

#include <stdbool.h>
#include <stddef.h>

typedef struct {
    char name[128];
    char exec_cmd[256];
    char comment[256];
    bool terminal;
    bool hidden;
} lfs_desktop_entry_t;

typedef struct {
    lfs_desktop_entry_t *items;
    size_t count;
    size_t capacity;
} lfs_desktop_list_t;

void lfs_desktop_list_init(lfs_desktop_list_t *list);
void lfs_desktop_list_free(lfs_desktop_list_t *list);
int lfs_desktop_parse_file(const char *path, lfs_desktop_entry_t *out);
void lfs_desktop_scan_dir(lfs_desktop_list_t *list, const char *dir);
void lfs_desktop_scan_default(lfs_desktop_list_t *list);
size_t lfs_desktop_filter(const lfs_desktop_list_t *src, const char *query,
                          const lfs_desktop_entry_t **out, size_t max_out);
int lfs_desktop_launch(const lfs_desktop_entry_t *entry);

#endif
