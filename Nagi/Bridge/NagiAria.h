#pragma once
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    int state; /* -1 failed, 0 active/waiting, 1 paused, 2 complete, 3 removed */
    int error;
    int64_t received;
    int64_t total;
    int speed;
    int connections;
} NagiSnapshot;

const char *nagi_core_version(void);
int nagi_open(const char *root, int dht4, int dht6);
int nagi_limits(int slots, int64_t down, int64_t up);
uint64_t nagi_add(const char *uri, const char *folder, const char *agent,
                  int connections, int splits, int minMiB, int retries, int waitSeconds, int cap, const char *headers);
uint64_t nagi_bt(const char *source, const char *folder, const char *selection, int mode, const char *extra, const char *exclude, int pex, int peers, int seed, int duration, int ratio);
char *nagi_http(uint64_t gid, int detail);
char *nagi_details(uint64_t gid, int detail);
int nagi_geo_build(const char *csv, const char *db);
char *nagi_geo_lookup(const char *db, const char *ip);
int nagi_step(void);
int nagi_action(uint64_t gid, int action);
NagiSnapshot nagi_read(uint64_t gid);
int nagi_close(void);
void nagi_terminate(void);

#ifdef __cplusplus
}
#endif
