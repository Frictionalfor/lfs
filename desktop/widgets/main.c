#define _POSIX_C_SOURCE 200809L
#include "../common/wl_app.h"
#include "widgets_data.h"
#include "wlr-layer-shell-unstable-v1-client-protocol.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <xkbcommon/xkbcommon-keysyms.h>

typedef struct {
    widgets_sys_t sys;
    uint8_t heatmap[WIDGETS_WEEKS][WIDGETS_DAYS];
    double bars[WIDGETS_BARS];
    double phase;
    int pcm_fd;
    int tick_count;
    char clock_hm[16];
    char date_buf[48];
} widgets_state_t;

static void load_heatmap_from_disk(widgets_state_t *st) {
    widgets_load_default_heatmap(st->heatmap);
    const char *home = getenv("HOME");
    if (!home) return;
    char path[512];
    snprintf(path, sizeof(path), "%s/.config/inator/heatmap.csv", home);
    FILE *fp = fopen(path, "r");
    if (!fp) return;
    char buf[4096];
    size_t n = fread(buf, 1, sizeof(buf) - 1, fp);
    fclose(fp);
    buf[n] = '\0';
    widgets_parse_heatmap_csv(buf, st->heatmap);
}

static void draw_card(cairo_t *cr, wl_app_t *app, int x, int y, int w, int h) {
    wl_set_rgba(cr, app->theme.surface);
    wl_draw_rounded_rect(cr, x, y, w, h, 16.0);
    cairo_fill(cr);

    wl_set_rgba(cr, app->theme.border);
    cairo_set_line_width(cr, 1.5);
    wl_draw_rounded_rect(cr, x + 0.75, y + 0.75, w - 1.5, h - 1.5, 16.0);
    cairo_stroke(cr);
}

static void draw_meter(cairo_t *cr, wl_app_t *app, int x, int y, int w,
                       const char *label, const char *val_str, double pct) {
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg_muted, x, y, w / 2, label, 0, 18);
    wl_draw_text(cr, app->theme.font_mono, app->theme.fg, x + w / 2, y, w / 2, val_str, 0, 18);

    int bar_y = y + 20;
    wl_set_rgba(cr, app->theme.surface_alt);
    wl_draw_rounded_rect(cr, x, bar_y, w, 8, 4.0);
    cairo_fill(cr);

    double frac = pct / 100.0;
    if (frac < 0.04) frac = 0.04;
    if (frac > 1.0) frac = 1.0;
    wl_set_rgba(cr, app->theme.accent);
    wl_draw_rounded_rect(cr, x, bar_y, (int)(w * frac), 8, 4.0);
    cairo_fill(cr);
}

static void on_draw(wl_app_t *app, cairo_t *cr, int width, int height, void *userdata) {
    widgets_state_t *st = userdata;

    /* Transparent root canvas */
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgba(cr, 0.0, 0.0, 0.0, 0.0);
    cairo_rectangle(cr, 0, 0, width, height);
    cairo_fill(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER);

    /* Card 1: Material You Clock & System Vitals */
    draw_card(cr, app, 0, 0, width, 168);
    wl_draw_text(cr, "DejaVu Sans Bold 22", app->theme.fg, 16, 12, 130, st->clock_hm, 0, 32);
    wl_draw_text(cr, app->theme.font_ui, app->theme.accent, 148, 20, width - 164, st->date_buf, 0, 22);

    char cpu_s[24], ram_s[32], disk_s[24];
    snprintf(cpu_s, sizeof(cpu_s), "%.0f%%", st->sys.cpu_pct);
    snprintf(ram_s, sizeof(ram_s), "%.1f/%.1fG", st->sys.ram_used_gb, st->sys.ram_total_gb);
    snprintf(disk_s, sizeof(disk_s), "%.0f%%", st->sys.disk_pct);

    draw_meter(cr, app, 16, 54, width - 32, "CPU", cpu_s, st->sys.cpu_pct);
    draw_meter(cr, app, 16, 90, width - 32, "Memory", ram_s, st->sys.ram_pct);
    draw_meter(cr, app, 16, 126, width - 32, "Disk /", disk_s, st->sys.disk_pct);

    /* Card 2: GitHub-style Contribution Heatmap */
    int hm_y = 180;
    draw_card(cr, app, 0, hm_y, width, 138);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 16, hm_y + 10, width - 32,
                 "Activity Heatmap  (20 weeks)", 0, 20);
    int cell = 11;
    int gap = 3;
    int gx = 16;
    int gy = hm_y + 36;
    for (int w = 0; w < WIDGETS_WEEKS; w++) {
        for (int d = 0; d < WIDGETS_DAYS; d++) {
            uint8_t lvl = st->heatmap[w][d];
            if (lvl == 0) {
                wl_set_rgba(cr, app->theme.surface_alt);
            } else {
                double alpha = 0.25 + 0.1875 * (double)lvl;
                cairo_set_source_rgba(cr,
                                      app->theme.accent.r,
                                      app->theme.accent.g,
                                      app->theme.accent.b,
                                      alpha);
            }
            wl_draw_rounded_rect(cr, gx + w * (cell + gap), gy + d * (cell + gap),
                                 cell, cell, 3.0);
            cairo_fill(cr);
        }
    }

    /* Card 3: Cava-style Material You Audio Visualizer */
    int cv_y = 330;
    int cv_h = 116;
    draw_card(cr, app, 0, cv_y, width, cv_h);
    wl_draw_text(cr, app->theme.font_ui, app->theme.fg, 16, cv_y + 10, width - 32,
                 "Audio Spectrum", 0, 20);
    int spec_x = 16;
    int spec_w = width - 32;
    int max_bh = cv_h - 46;
    int base_y = cv_y + cv_h - 14;
    int bw = (spec_w - (WIDGETS_BARS - 1) * 3) / WIDGETS_BARS;
    if (bw < 4) bw = 4;

    for (int b = 0; b < WIDGETS_BARS; b++) {
        int bh = (int)(st->bars[b] * max_bh);
        if (bh < 4) bh = 4;
        int bx = spec_x + b * (bw + 3);
        double alpha = 0.45 + 0.55 * st->bars[b];
        cairo_set_source_rgba(cr,
                              app->theme.accent.r,
                              app->theme.accent.g,
                              app->theme.accent.b,
                              alpha);
        wl_draw_rounded_rect(cr, bx, base_y - bh, bw, bh, (double)bw * 0.45);
        cairo_fill(cr);
    }
}

static void on_tick(wl_app_t *app, void *userdata) {
    widgets_state_t *st = userdata;
    st->tick_count++;
    if (st->tick_count % 15 == 1) {
        widgets_sample_sys(&st->sys);
        time_t now = time(NULL);
        struct tm tm_now;
        localtime_r(&now, &tm_now);
        strftime(st->clock_hm, sizeof(st->clock_hm), "%H:%M", &tm_now);
        strftime(st->date_buf, sizeof(st->date_buf), "%a %b %d", &tm_now);
    }
    widgets_step_spectrum(st->bars, &st->phase, st->pcm_fd);
    wl_app_request_redraw(app);
}

int main(void) {
    widgets_state_t st;
    memset(&st, 0, sizeof(st));
    st.pcm_fd = open("/tmp/inator-audio.pcm", O_RDONLY | O_NONBLOCK);
    load_heatmap_from_disk(&st);
    widgets_sample_sys(&st.sys);

    time_t now = time(NULL);
    struct tm tm_now;
    localtime_r(&now, &tm_now);
    strftime(st.clock_hm, sizeof(st.clock_hm), "%H:%M", &tm_now);
    strftime(st.date_buf, sizeof(st.date_buf), "%a %b %d", &tm_now);

    wl_app_config_t cfg = {
        .mode = WL_APP_LAYER,
        .app_id = "lfs-widgets",
        .title = "Inator Widgets",
        .width = 312,
        .height = 446,
        .layer = ZWLR_LAYER_SHELL_V1_LAYER_BOTTOM,
        .anchor = ZWLR_LAYER_SURFACE_V1_ANCHOR_RIGHT | ZWLR_LAYER_SURFACE_V1_ANCHOR_BOTTOM,
        .exclusive_zone = 0,
        .keyboard_interactivity = ZWLR_LAYER_SURFACE_V1_KEYBOARD_INTERACTIVITY_NONE,
        .margin_right = 18,
        .margin_bottom = 18,
        .tick_ms = 66,
        .watch_fd = -1,
    };

    wl_app_t app;
    if (wl_app_init(&app, &cfg) != 0) return 1;
    wl_app_run(&app, on_draw, NULL, NULL, on_tick, NULL, &st);
    if (st.pcm_fd >= 0) close(st.pcm_fd);
    wl_app_destroy(&app);
    return 0;
}
