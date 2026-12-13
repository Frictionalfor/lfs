#include "theme.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static int hex_val(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    c = (char)tolower((unsigned char)c);
    if (c >= 'a' && c <= 'f') return 10 + (c - 'a');
    return -1;
}

int lfs_parse_hex_color(const char *hex, lfs_rgba_t *out) {
    if (!hex || !out) return -1;
    if (hex[0] == '#') hex++;
    size_t len = strlen(hex);
    if (len != 6 && len != 8) return -1;
    int bytes[4] = {0, 0, 0, 255};
    for (size_t i = 0; i < len / 2; i++) {
        int hi = hex_val(hex[2 * i]);
        int lo = hex_val(hex[2 * i + 1]);
        if (hi < 0 || lo < 0) return -1;
        bytes[i] = (hi << 4) | lo;
    }
    out->r = bytes[0] / 255.0;
    out->g = bytes[1] / 255.0;
    out->b = bytes[2] / 255.0;
    out->a = bytes[3] / 255.0;
    return 0;
}

void lfs_theme_defaults(lfs_theme_t *t) {
    memset(t, 0, sizeof(*t));
    snprintf(t->name, sizeof(t->name), "midnight");
    snprintf(t->font_ui, sizeof(t->font_ui), "DejaVu Sans 10");
    snprintf(t->font_mono, sizeof(t->font_mono), "DejaVu Sans Mono 11");
    lfs_parse_hex_color("#181825", &t->bg);
    lfs_parse_hex_color("#1e1e2e", &t->surface);
    lfs_parse_hex_color("#313244", &t->surface_alt);
    lfs_parse_hex_color("#cdd6f4", &t->fg);
    lfs_parse_hex_color("#a6adc8", &t->fg_muted);
    lfs_parse_hex_color("#89b4fa", &t->accent);
    lfs_parse_hex_color("#11111b", &t->accent_fg);
    lfs_parse_hex_color("#45475a", &t->border);
    lfs_parse_hex_color("#f38ba8", &t->urgent);
    t->radius = 6;
}

static char *trim(char *s) {
    while (*s && isspace((unsigned char)*s)) s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1])) {
        s[--n] = '\0';
    }
    return s;
}

int lfs_theme_load_file(lfs_theme_t *t, const char *path) {
    FILE *fp = fopen(path, "r");
    if (!fp) return -1;

    char line[512];
    while (fgets(line, sizeof(line), fp)) {
        char *p = trim(line);
        if (*p == '\0' || *p == '#') continue;
        char *eq = strchr(p, '=');
        if (!eq) continue;
        *eq = '\0';
        char *key = trim(p);
        char *val = trim(eq + 1);

        if (strcmp(key, "THEME_NAME") == 0) {
            snprintf(t->name, sizeof(t->name), "%s", val);
        } else if (strcmp(key, "FONT_UI") == 0) {
            snprintf(t->font_ui, sizeof(t->font_ui), "%s", val);
        } else if (strcmp(key, "FONT_MONO") == 0) {
            snprintf(t->font_mono, sizeof(t->font_mono), "%s", val);
        } else if (strcmp(key, "RADIUS") == 0) {
            int r = atoi(val);
            if (r >= 0 && r <= 24) t->radius = r;
        } else if (strcmp(key, "BG") == 0) {
            lfs_parse_hex_color(val, &t->bg);
        } else if (strcmp(key, "SURFACE") == 0) {
            lfs_parse_hex_color(val, &t->surface);
        } else if (strcmp(key, "SURFACE_ALT") == 0) {
            lfs_parse_hex_color(val, &t->surface_alt);
        } else if (strcmp(key, "FG") == 0) {
            lfs_parse_hex_color(val, &t->fg);
        } else if (strcmp(key, "FG_MUTED") == 0) {
            lfs_parse_hex_color(val, &t->fg_muted);
        } else if (strcmp(key, "ACCENT") == 0) {
            lfs_parse_hex_color(val, &t->accent);
        } else if (strcmp(key, "ACCENT_FG") == 0) {
            lfs_parse_hex_color(val, &t->accent_fg);
        } else if (strcmp(key, "BORDER") == 0) {
            lfs_parse_hex_color(val, &t->border);
        } else if (strcmp(key, "URGENT") == 0) {
            lfs_parse_hex_color(val, &t->urgent);
        }
    }
    fclose(fp);
    return 0;
}

int lfs_theme_load_active(lfs_theme_t *t) {
    lfs_theme_defaults(t);
    const char *explicit_cfg = getenv("LFS_THEME_FILE");
    if (explicit_cfg && *explicit_cfg && access(explicit_cfg, R_OK) == 0) {
        return lfs_theme_load_file(t, explicit_cfg);
    }
    const char *xdg = getenv("XDG_CONFIG_HOME");
    const char *home = getenv("HOME");
    char path[512];
    if (xdg && *xdg) {
        snprintf(path, sizeof(path), "%s/lfs-desktop/theme.conf", xdg);
        if (access(path, R_OK) == 0) return lfs_theme_load_file(t, path);
    }
    if (home && *home) {
        snprintf(path, sizeof(path), "%s/.config/lfs-desktop/theme.conf", home);
        if (access(path, R_OK) == 0) return lfs_theme_load_file(t, path);
    }
    if (access("/etc/xdg/lfs-desktop/theme.conf", R_OK) == 0) {
        return lfs_theme_load_file(t, "/etc/xdg/lfs-desktop/theme.conf");
    }
    return 0;
}
