#ifndef LFS_NOTIFY_QUEUE_H
#define LFS_NOTIFY_QUEUE_H

#include <stddef.h>
#include <stdint.h>

#define LFS_NOTIFY_MAX 16

typedef struct {
    uint32_t id;
    char app_name[64];
    char summary[128];
    char body[256];
    uint64_t expires_ms;
} lfs_notification_t;

typedef struct {
    lfs_notification_t items[LFS_NOTIFY_MAX];
    size_t count;
    uint32_t next_id;
} lfs_notify_queue_t;

void lfs_notify_queue_init(lfs_notify_queue_t *q);
uint32_t lfs_notify_queue_push(lfs_notify_queue_t *q,
                               uint32_t replaces_id,
                               const char *app_name,
                               const char *summary,
                               const char *body,
                               int32_t timeout_ms,
                               uint64_t now_ms);
int lfs_notify_queue_close(lfs_notify_queue_t *q, uint32_t id);
int lfs_notify_queue_expire(lfs_notify_queue_t *q, uint64_t now_ms);
const lfs_notification_t *lfs_notify_queue_head(const lfs_notify_queue_t *q);

#endif
