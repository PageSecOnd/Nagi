#include "NagiAria.h"
#include <aria2/aria2.h>
#include <memory>
#include <string>

// The Swift worker exclusively owns this session on a serial dispatch queue.
// No C++ exceptions or libaria2-owned pointers may cross the C boundary.
namespace {
aria2::Session *session = nullptr;
bool initialized = false;
}

int nagi_open(const char *root) {
    try {
        if (session) return 0;
        if (!initialized) {
            if (aria2::libraryInit() != 0) return -1;
            initialized = true;
        }
        aria2::SessionConfig config;
        config.keepRunning = true;
        config.useSignalHandler = false;
        session = aria2::sessionNew({
            {"dir", root}, {"no-conf", "true"}, {"enable-rpc", "false"},
            {"enable-dht", "false"}, {"enable-dht6", "false"},
            {"check-certificate", "true"}, {"min-tls-version", "TLSv1.2"},
            {"file-allocation", "none"}, {"auto-save-interval", "5"},
            {"follow-torrent", "false"}, {"disk-cache", "0"},
            {"max-download-result", "64"}, {"no-netrc", "true"}
        }, config);
        if (session) return 0;
    } catch (...) {}
    nagi_close();
    return -1;
}

int nagi_limits(int slots, int64_t down, int64_t up) {
    if (!session || slots < 1 || slots > 8 || down < 0 || up < 0) return -1;
    try {
        return aria2::changeGlobalOption(session, {
            {"max-concurrent-downloads", std::to_string(slots)},
            {"max-overall-download-limit", std::to_string(down)},
            {"max-overall-upload-limit", std::to_string(up)}
        });
    } catch (...) { return -1; }
}

uint64_t nagi_add(const char *uri, const char *folder, const char *agent,
                  int connections, int splits, int minMiB, int retries, int waitSeconds) {
    if (!session || connections < 1 || connections > 16 || splits < 1 || splits > 16 ||
        minMiB < 1 || minMiB > 1024 || retries < 0 || retries > 100 ||
        waitSeconds < 0 || waitSeconds > 600) return 0;
    try {
        aria2::KeyVals opts = {
            {"dir", folder}, {"out", "payload"}, {"auto-file-renaming", "false"},
            // Trust aria2's piece bitmap, never infer completed segments from a sparse file size.
            {"continue", "false"}, {"allow-overwrite", "true"}, {"always-resume", "false"},
            {"max-resume-failure-tries", "1"}, {"user-agent", agent},
            {"split", std::to_string(splits)}, {"min-split-size", std::to_string(minMiB) + "M"},
            {"max-connection-per-server", std::to_string(connections)},
            {"max-tries", std::to_string(retries + 1)}, {"retry-wait", std::to_string(waitSeconds)}
        };
        aria2::A2Gid id = 0;
        if (aria2::addUri(session, &id, {uri}, opts) < 0) return 0;
        return id;
    } catch (...) { return 0; }
}

uint64_t nagi_bt(const char *source, const char *folder, const char *selection, int mode) {
    if (!session) return 0;
    try {
        aria2::A2Gid id = 0;
        aria2::KeyVals opts = {{"dir",folder},{"seed-time","0"},{"check-integrity","true"}};
        if (mode == 1) {
            opts.emplace_back("bt-metadata-only","true");
            opts.emplace_back("bt-save-metadata","true");
            return aria2::addUri(session,&id,{source},opts) < 0 ? 0 : id;
        }
        if (!*selection) return 0;
        opts.emplace_back("select-file",selection);
        return aria2::addTorrent(session,&id,source,opts) < 0 ? 0 : id;
    } catch (...) { return 0; }
}

int nagi_step() {
    try { return session ? aria2::run(session, aria2::RUN_ONCE) : -1; }
    catch (...) { return -1; }
}

int nagi_action(uint64_t gid, int action) {
    if (!session) return -1;
    try {
        if (action == 0) return aria2::pauseDownload(session, gid, true);
        if (action == 1) return aria2::unpauseDownload(session, gid);
        return aria2::removeDownload(session, gid, true);
    } catch (...) { return -1; }
}

NagiSnapshot nagi_read(uint64_t gid) {
    NagiSnapshot result = {-1, -1, 0, -1, 0};
    if (!session) return result;
    try {
        std::unique_ptr<aria2::DownloadHandle, decltype(&aria2::deleteDownloadHandle)>
            h(aria2::getDownloadHandle(session, gid), aria2::deleteDownloadHandle);
        if (!h) return result;
        result.received = h->getCompletedLength();
        result.total = h->getTotalLength();
        result.speed = h->getDownloadSpeed();
        result.error = h->getErrorCode();
        switch (h->getStatus()) {
            case aria2::DOWNLOAD_ACTIVE:
            case aria2::DOWNLOAD_WAITING: result.state = 0; break;
            case aria2::DOWNLOAD_PAUSED: result.state = 1; break;
            case aria2::DOWNLOAD_COMPLETE: result.state = 2; break;
            case aria2::DOWNLOAD_REMOVED: result.state = 3; break;
            default: break;
        }
    } catch (...) { result.state = -1; }
    return result;
}

int nagi_close() {
    int rc = 0;
    auto old = session;
    session = nullptr;
    if (old) {
        try {
            aria2::shutdown(old, true);
            int step;
            do { step = aria2::run(old, aria2::RUN_ONCE); } while (step > 0);
            if (step < 0) rc = -1;
        } catch (...) { rc = -1; }
        try { aria2::sessionFinal(old); } catch (...) { rc = -1; }
    }
    return rc;
}

// The process-wide platform outlives individual foreground sessions.
void nagi_terminate() {
    nagi_close();
    if (initialized) {
        initialized = false;
        try { aria2::libraryDeinit(); } catch (...) {}
    }
}
