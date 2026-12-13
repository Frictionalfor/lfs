#include "notify_queue.h"

#include <stdio.h>
#include <string.h>

void lfs_notify_queue_init(lfs_notify_queue_t *q) {
    memset(q, 0, sizeof(*q));
    q->next_id = 1;
}

uint32_t lfs_notify_queue_push(lfs_notify_queue_t *q,
                               uint32_t replaces_id,
                               const char *app_name,
                               const char *summary,
                               const char *body,
                               int32_t timeout_ms,
                               uint64_t now_ms) {
    int32_t effective_timeout = timeout_ms > 0 ? timeout_ms : 4000;
    uint64_t exp = now_ms + (uint64_t)effective_timeout;

    if (replaces_id > 0) {
        for (size_t i = 0; i < q->count; i++) {
            if (q->items[i].id == replaces_id) {
                snprintf(q->items[i].app_name, sizeof(q->items[i].app_name), "%s", app_name ? app_name : "System");
                snprintf(q->items[i].summary, sizeof(q->items[i].summary), "%s", summary ? summary : "");
                snprintf(q->items[i].body, sizeof(q->items[i].body), "%s", body ? body : "");
                q->items[i].expires_ms = exp;
                return replaces_id;
            }
        }
    }

    if (q->count == LFS_NOTIFY_MAX) {
        memmove(&q->items[0], &q->items[1], (LFS_NOTIFY_MAX - 1) * sizeof(q->items[0]));
        q->count--;
    }

    lfs_notification_t *n = &q->items[q->count++];
    n->id = q->next_id++;
    snprintf(n->app_name, sizeof(n->app_name), "%s", app_name && *app_name ? app_name : "LFS Desktop");
    snprintf(n->summary, sizeof(n->summary), "%s", summary ? summary : "");
    snprintf(n->body, sizeof(n->body), "%s", body ? body : "");
    n->expires_ms = exp;
    return n->id;
}

int lfs_notify_queue_close(lfs_notify_queue_t *q, uint32_t id) {
    for (size_t i = 0; i < q->count; i++) {
        if (q->items[i].id == id) {
            if (i + 1 < q->count) {
                memmove(&q->items[i], &q->items[i + 1], (q->count - i - 1) * sizeof(q->items[0]));
            }
            q->count--;
            return 0;
        }
    }
    return -1;
}

int lfs_notify_queue_expire(lfs_notify_queue_t *q, uint64_t now_ms) {
    int removed = 0;
    size_t i = 0;
    while (i < q->count) {
        if (q->items[i].expires_ms > 0 && now_ms >= q->items[i].expires_ms) {
            lfs_notify_queue_close(q, q->items[i].id);
            removed++;
        } else {
            i++;
        }
    }
    return removed;
}

const lfs_notification_t *lfs_notify_queue_head(const lfs_notify_queue_t *q) {
    return q->count > 0 ? &q->items[0] : NULL;
}
