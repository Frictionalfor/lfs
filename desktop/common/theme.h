#ifndef LFS_DESKTOP_THEME_H
#define LFS_DESKTOP_THEME_H

#include <stddef.h>

typedef struct {
    double r, g, b, a;
} lfs_rgba_t;

typedef struct {
    char name[64];
    char font_ui[128];
    char font_mono[128];
    lfs_rgba_t bg;
    lfs_rgba_t surface;
    lfs_rgba_t surface_alt;
    lfs_rgba_t fg;
    lfs_rgba_t fg_muted;
    lfs_rgba_t accent;
    lfs_rgba_t accent_fg;
    lfs_rgba_t border;
    lfs_rgba_t urgent;
    int radius;
} lfs_theme_t;

void lfs_theme_defaults(lfs_theme_t *t);
int lfs_parse_hex_color(const char *hex, lfs_rgba_t *out);
int lfs_theme_load_file(lfs_theme_t *t, const char *path);
int lfs_theme_load_active(lfs_theme_t *t);

#endif
