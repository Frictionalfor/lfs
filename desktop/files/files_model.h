#ifndef LFS_FILES_MODEL_H
#define LFS_FILES_MODEL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef struct {
    char name[256];
    bool is_dir;
    uint64_t size;
} lfs_file_item_t;

typedef struct {
    char cwd[512];
    lfs_file_item_t *items;
    size_t count;
    size_t capacity;
    size_t selected;
    size_t scroll_offset;
    bool show_hidden;
} lfs_files_model_t;

void lfs_files_model_init(lfs_files_model_t *m, const char *start_dir);
void lfs_files_model_free(lfs_files_model_t *m);
int lfs_files_model_refresh(lfs_files_model_t *m);
void lfs_files_model_ensure_visible(lfs_files_model_t *m, size_t max_rows);
int lfs_files_model_up(lfs_files_model_t *m);
int lfs_files_model_activate(lfs_files_model_t *m, char *opened_file_out, size_t out_sz);
int lfs_files_model_selected_path(const lfs_files_model_t *m, char *out, size_t out_sz);
int lfs_files_model_mkdir(lfs_files_model_t *m, const char *name);
int lfs_files_model_touch(lfs_files_model_t *m, const char *name);
int lfs_files_model_rename(lfs_files_model_t *m, const char *new_name);
int lfs_files_model_delete(lfs_files_model_t *m);

#endif
