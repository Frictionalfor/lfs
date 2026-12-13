#include "../files/files_model.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void) {
    char root[] = "/tmp/test-files-XXXXXX";
    assert(mkdtemp(root) != NULL);

    char sub[256], f1[256], fhidden[256];
    snprintf(sub, sizeof(sub), "%s/subdir", root);
    snprintf(f1, sizeof(f1), "%s/notes.txt", root);
    snprintf(fhidden, sizeof(fhidden), "%s/.secret", root);
    assert(mkdir(sub, 0755) == 0);
    FILE *fp = fopen(f1, "w");
    fprintf(fp, "hello");
    fclose(fp);
    fp = fopen(fhidden, "w");
    fprintf(fp, "hidden");
    fclose(fp);

    lfs_files_model_t m;
    lfs_files_model_init(&m, root);
    assert(lfs_files_model_refresh(&m) == 0);
    assert(m.count == 2); /* subdir first, then notes.txt; .secret hidden */
    assert(m.items[0].is_dir);
    assert(strcmp(m.items[0].name, "subdir") == 0);
    assert(!m.items[1].is_dir);
    assert(strcmp(m.items[1].name, "notes.txt") == 0);

    m.show_hidden = true;
    assert(lfs_files_model_refresh(&m) == 0);
    assert(m.count == 3);

    m.selected = 0; /* subdir */
    char opened[512];
    assert(lfs_files_model_activate(&m, opened, sizeof(opened)) == 0);
    assert(strcmp(m.cwd, sub) == 0);
    assert(lfs_files_model_up(&m) == 0);
    assert(strcmp(m.cwd, root) == 0);

    m.selected = 2; /* notes.txt (after .secret and subdir) -> find notes.txt */
    for (size_t i = 0; i < m.count; i++) {
        if (strcmp(m.items[i].name, "notes.txt") == 0) {
            m.selected = i;
            break;
        }
    }
    assert(lfs_files_model_activate(&m, opened, sizeof(opened)) == 1);
    assert(strcmp(opened, f1) == 0);

    lfs_files_model_free(&m);
    unlink(f1);
    unlink(fhidden);
    rmdir(sub);
    rmdir(root);

    printf("test_files_model: PASS\n");
    return 0;
}
