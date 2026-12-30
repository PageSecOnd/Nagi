#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int state;
    int error;
    int64_t received;
    int64_t total;
    uint64_t next;
} NagiSnapshot;

int nagi_open(const char *root, int dht);
uint64_t nagi_add(const char *uri, int torrent, const char *folder,
                  const char *trackers, const char *files, int down, int up, int splits);
int nagi_step(void);
int nagi_action(uint64_t gid, int action);
NagiSnapshot nagi_read(uint64_t gid);
void nagi_close(void);

#ifdef __cplusplus
}
#endif
