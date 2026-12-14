#include "widgets_data.h"

#include <assert.h>
#include <stdio.h>

int main(void) {
    uint8_t grid[WIDGETS_WEEKS][WIDGETS_DAYS];
    widgets_load_default_heatmap(grid);
    int non_zero = 0;
    for (int w = 0; w < WIDGETS_WEEKS; w++) {
        for (int d = 0; d < WIDGETS_DAYS; d++) {
            assert(grid[w][d] <= 4);
            if (grid[w][d] > 0) non_zero++;
        }
    }
    assert(non_zero > 0);

    assert(widgets_parse_heatmap_csv("0,1,2,3,9,-2\n4,2", grid) == 0);
    assert(grid[0][0] == 0);
    assert(grid[0][1] == 1);
    assert(grid[0][2] == 2);
    assert(grid[0][3] == 3);
    assert(grid[0][4] == 4); /* clamped */
    assert(grid[0][5] == 0); /* clamped */
    assert(grid[0][6] == 4);
    assert(grid[1][0] == 2);

    double bars[WIDGETS_BARS] = {0};
    double phase = 0.0;
    for (int i = 0; i < 10; i++) {
        widgets_step_spectrum(bars, &phase, -1);
    }
    for (int b = 0; b < WIDGETS_BARS; b++) {
        assert(bars[b] >= 0.08 && bars[b] <= 1.0);
    }

    widgets_sys_t sys = {0};
    widgets_sample_sys(&sys);
    assert(sys.ram_total_gb >= 0.0);

    printf("test_widgets_data: PASS\n");
    return 0;
}
