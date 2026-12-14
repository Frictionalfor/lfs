#define _POSIX_C_SOURCE 200809L
#include "widgets_data.h"

#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/statvfs.h>
#include <unistd.h>

void widgets_sample_sys(widgets_sys_t *sys) {
    if (!sys) return;

    FILE *fp = fopen("/proc/stat", "r");
    if (fp) {
        char line[256];
        if (fgets(line, sizeof(line), fp)) {
            uint64_t user = 0, nice = 0, system = 0, idle = 0, iowait = 0, irq = 0, softirq = 0, steal = 0;
            if (sscanf(line, "cpu %lu %lu %lu %lu %lu %lu %lu %lu",
                       &user, &nice, &system, &idle, &iowait, &irq, &softirq, &steal) >= 4) {
                uint64_t idle_all = idle + iowait;
                uint64_t total = user + nice + system + idle_all + irq + softirq + steal;
                if (sys->prev_total > 0 && total > sys->prev_total) {
                    uint64_t dt = total - sys->prev_total;
                    uint64_t di = (idle_all >= sys->prev_idle) ? (idle_all - sys->prev_idle) : 0;
                    sys->cpu_pct = 100.0 * (double)(dt - di) / (double)dt;
                    if (sys->cpu_pct < 0.0) sys->cpu_pct = 0.0;
                    if (sys->cpu_pct > 100.0) sys->cpu_pct = 100.0;
                }
                sys->prev_total = total;
                sys->prev_idle = idle_all;
            }
        }
        fclose(fp);
    }

    FILE *mfp = fopen("/proc/meminfo", "r");
    if (mfp) {
        long total_kb = 0, avail_kb = 0;
        char line[128];
        while (fgets(line, sizeof(line), mfp)) {
            if (sscanf(line, "MemTotal: %ld kB", &total_kb) == 1) continue;
            if (sscanf(line, "MemAvailable: %ld kB", &avail_kb) == 1) break;
        }
        fclose(mfp);
        if (total_kb > 0) {
            long used_kb = (total_kb > avail_kb) ? (total_kb - avail_kb) : 0;
            sys->ram_total_gb = (double)total_kb / (1024.0 * 1024.0);
            sys->ram_used_gb = (double)used_kb / (1024.0 * 1024.0);
            sys->ram_pct = 100.0 * (double)used_kb / (double)total_kb;
        }
    }

    struct statvfs st;
    if (statvfs("/", &st) == 0 && st.f_blocks > 0) {
        double used = (double)(st.f_blocks - st.f_bavail);
        sys->disk_pct = 100.0 * used / (double)st.f_blocks;
    }
}

void widgets_load_default_heatmap(uint8_t grid[WIDGETS_WEEKS][WIDGETS_DAYS]) {
    for (int w = 0; w < WIDGETS_WEEKS; w++) {
        for (int d = 0; d < WIDGETS_DAYS; d++) {
            unsigned v = (unsigned)((w * 5 + d * 3 + (w ^ d)) % 9);
            if (v <= 2) grid[w][d] = 0;
            else if (v <= 4) grid[w][d] = 1;
            else if (v <= 6) grid[w][d] = 2;
            else if (v == 7) grid[w][d] = 3;
            else grid[w][d] = 4;
        }
    }
}

int widgets_parse_heatmap_csv(const char *csv_text, uint8_t grid[WIDGETS_WEEKS][WIDGETS_DAYS]) {
    if (!csv_text || !*csv_text) return -1;
    memset(grid, 0, WIDGETS_WEEKS * WIDGETS_DAYS);
    const char *p = csv_text;
    int idx = 0;
    int max_cells = WIDGETS_WEEKS * WIDGETS_DAYS;
    while (*p && idx < max_cells) {
        while (*p == ' ' || *p == '\t' || *p == '\r' || *p == '\n' || *p == ',') p++;
        if (!*p) break;
        char *end = NULL;
        long val = strtol(p, &end, 10);
        if (end == p) {
            while (*p && *p != '\n' && *p != ',') p++;
            continue;
        }
        if (val < 0) val = 0;
        if (val > 4) val = 4;
        grid[idx / WIDGETS_DAYS][idx % WIDGETS_DAYS] = (uint8_t)val;
        idx++;
        p = end;
    }
    return idx > 0 ? 0 : -1;
}

void widgets_step_spectrum(double bars[WIDGETS_BARS], double *phase, int pcm_fd) {
    double targets[WIDGETS_BARS];
    int got_pcm = 0;

    if (pcm_fd >= 0) {
        int16_t buf[WIDGETS_BARS * 8];
        ssize_t n = read(pcm_fd, buf, sizeof(buf));
        if (n >= (ssize_t)(WIDGETS_BARS * 2)) {
            size_t samples = (size_t)n / sizeof(int16_t);
            size_t chunk = samples / WIDGETS_BARS;
            if (chunk < 1) chunk = 1;
            for (int b = 0; b < WIDGETS_BARS; b++) {
                double sum = 0.0;
                for (size_t k = 0; k < chunk && (b * chunk + k) < samples; k++) {
                    double s = (double)buf[b * chunk + k] / 32768.0;
                    sum += fabs(s);
                }
                double v = (sum / (double)chunk) * 2.4;
                if (v > 1.0) v = 1.0;
                targets[b] = v;
            }
            got_pcm = 1;
        }
    }

    *phase += 0.16;
    if (!got_pcm) {
        for (int b = 0; b < WIDGETS_BARS; b++) {
            double x = (double)b / (double)(WIDGETS_BARS - 1);
            double w1 = 0.5 + 0.5 * sin(*phase * 1.1 + x * 5.2);
            double w2 = 0.5 + 0.5 * cos(*phase * 0.7 - x * 8.4);
            double env = 0.35 + 0.65 * sin(x * 3.14159265);
            targets[b] = 0.14 + 0.72 * env * (0.6 * w1 + 0.4 * w2);
        }
    }

    for (int b = 0; b < WIDGETS_BARS; b++) {
        bars[b] = bars[b] * 0.62 + targets[b] * 0.38;
        if (bars[b] < 0.08) bars[b] = 0.08;
        if (bars[b] > 1.0) bars[b] = 1.0;
    }
}
