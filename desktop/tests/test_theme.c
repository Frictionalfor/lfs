#include "../common/theme.h"

#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    lfs_rgba_t c;
    assert(lfs_parse_hex_color("#ff8000", &c) == 0);
    assert(fabs(c.r - 1.0) < 0.01);
    assert(fabs(c.g - (128.0 / 255.0)) < 0.01);
    assert(fabs(c.b - 0.0) < 0.01);
    assert(fabs(c.a - 1.0) < 0.01);

    assert(lfs_parse_hex_color("invalid", &c) != 0);

    lfs_theme_t t;
    lfs_theme_defaults(&t);
    assert(strcmp(t.name, "midnight") == 0);
    assert(t.radius == 6);

    char tmp[] = "/tmp/test-theme-XXXXXX";
    int fd = mkstemp(tmp);
    assert(fd >= 0);
    FILE *fp = fdopen(fd, "w");
    fprintf(fp, "THEME_NAME=custom\nACCENT=#112233\nRADIUS=10\n");
    fclose(fp);

    assert(lfs_theme_load_file(&t, tmp) == 0);
    assert(strcmp(t.name, "custom") == 0);
    assert(t.radius == 10);
    assert(fabs(t.accent.r - (0x11 / 255.0)) < 0.01);
    unlink(tmp);

    printf("test_theme: PASS\n");
    return 0;
}
