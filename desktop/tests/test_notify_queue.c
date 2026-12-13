#include "../notify/notify_queue.h"

#include <assert.h>
#include <stdio.h>
#include <string.h>

int main(void) {
    lfs_notify_queue_t q;
    lfs_notify_queue_init(&q);
    assert(lfs_notify_queue_head(&q) == NULL);

    uint32_t id1 = lfs_notify_queue_push(&q, 0, "Panel", "Hello", "Body 1", 2000, 1000);
    assert(id1 == 1);
    assert(q.count == 1);
    assert(strcmp(lfs_notify_queue_head(&q)->summary, "Hello") == 0);

    uint32_t id1r = lfs_notify_queue_push(&q, id1, "Panel", "Updated", "Body 2", 3000, 1500);
    assert(id1r == id1);
    assert(q.count == 1);
    assert(strcmp(lfs_notify_queue_head(&q)->summary, "Updated") == 0);

    uint32_t id2 = lfs_notify_queue_push(&q, 0, "Files", "Second", "Done", 1000, 2000);
    assert(id2 == 2);
    assert(q.count == 2);

    assert(lfs_notify_queue_expire(&q, 3500) == 1);
    assert(q.count == 1);
    assert(lfs_notify_queue_head(&q)->id == id1);

    assert(lfs_notify_queue_close(&q, id1) == 0);
    assert(q.count == 0);
    assert(lfs_notify_queue_head(&q) == NULL);

    printf("test_notify_queue: PASS\n");
    return 0;
}
