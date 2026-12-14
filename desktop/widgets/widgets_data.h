#ifndef LFS_WIDGETS_DATA_H
#define LFS_WIDGETS_DATA_H

#include <stdint.h>

#define WIDGETS_WEEKS 20
#define WIDGETS_DAYS  7
#define WIDGETS_BARS  24

typedef struct {
    double cpu_pct;
    double ram_pct;
    double ram_used_gb;
    double ram_total_gb;
    double disk_pct;
    uint64_t prev_total;
    uint64_t prev_idle;
} widgets_sys_t;

void widgets_sample_sys(widgets_sys_t *sys);
int widgets_parse_heatmap_csv(const char *csv_text, uint8_t grid[WIDGETS_WEEKS][WIDGETS_DAYS]);
void widgets_load_default_heatmap(uint8_t grid[WIDGETS_WEEKS][WIDGETS_DAYS]);
void widgets_step_spectrum(double bars[WIDGETS_BARS], double *phase, int pcm_fd);

#endif
