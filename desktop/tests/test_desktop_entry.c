#include "../common/desktop_entry.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

int main(void) {
    char dir[] = "/tmp/test-apps-XXXXXX";
    assert(mkdtemp(dir) != NULL);

    char p1[256], p2[256], p3[256];
    snprintf(p1, sizeof(p1), "%s/foot.desktop", dir);
    snprintf(p2, sizeof(p2), "%s/hidden.desktop", dir);
    snprintf(p3, sizeof(p3), "%s/alpha.desktop", dir);

    FILE *f1 = fopen(p1, "w");
    fprintf(f1, "[Desktop Entry]\nType=Application\nName=Foot Terminal\nExec=foot %%u\nTerminal=false\n");
    fclose(f1);

    FILE *f2 = fopen(p2, "w");
    fprintf(f2, "[Desktop Entry]\nType=Application\nName=Hidden\nExec=true\nNoDisplay=true\n");
    fclose(f2);

    FILE *f3 = fopen(p3, "w");
    fprintf(f3, "[Desktop Entry]\nType=Application\nName=Alpha Top\nExec=htop %%f\nTerminal=true\n");
    fclose(f3);

    lfs_desktop_list_t list;
    lfs_desktop_list_init(&list);
    lfs_desktop_scan_dir(&list, dir);
    assert(list.count == 2);

    const lfs_desktop_entry_t *out[8];
    size_t n = lfs_desktop_filter(&list, "foot", out, 8);
    assert(n == 1);
    assert(strcmp(out[0]->name, "Foot Terminal") == 0);
    assert(strcmp(out[0]->exec_cmd, "foot") == 0);
    assert(!out[0]->terminal);

    n = lfs_desktop_filter(&list, "htop", out, 8);
    assert(n == 1);
    assert(out[0]->terminal);
    assert(strcmp(out[0]->exec_cmd, "htop") == 0);

    lfs_desktop_list_free(&list);
    unlink(p1);
    unlink(p2);
    unlink(p3);
    rmdir(dir);

    printf("test_desktop_entry: PASS\n");
    return 0;
}
