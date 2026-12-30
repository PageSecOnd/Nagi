#include "NagiAria.h"
#include <aria2/aria2.h>
#include <memory>

// Owned by the single serial executor in Aria2DownloadEngine.
static aria2::Session *session = nullptr;

int nagi_open(const char *root, int dht) {
    if (session || aria2::libraryInit() != 0) return -1;
    aria2::SessionConfig config;
    config.keepRunning = true;
    config.useSignalHandler = false;
    const std::string base(root);
    session = aria2::sessionNew({
        {"dir", base}, {"no-conf", "true"}, {"enable-rpc", "false"},
        {"enable-dht", dht ? "true" : "false"}, {"enable-dht6", "false"},
        {"dht-file-path", base + "/dht.dat"}, {"seed-time", "0"},
        {"check-certificate", "true"}, {"file-allocation", "none"},
        {"auto-save-interval", "10"}, {"follow-torrent", "false"}
    }, config);
    if (!session) { aria2::libraryDeinit(); return -1; }
    return 0;
}

uint64_t nagi_add(const char *uri, int torrent, const char *folder,
                  const char *trackers, const char *files, int down, int up, int splits) {
    if (!session) return 0;
    aria2::KeyVals opts = {
        {"dir", folder}, {"continue", "true"}, {"split", std::to_string(splits)},
        {"max-connection-per-server", std::to_string(splits)},
        {"max-download-limit", std::to_string(down)}, {"max-upload-limit", std::to_string(up)}
    };
    if (*trackers) opts.emplace_back("bt-tracker", trackers);
    if (*files) opts.emplace_back("select-file", files);
    aria2::A2Gid id = 0;
    int result = torrent ? aria2::addTorrent(session, &id, uri, opts)
                         : aria2::addUri(session, &id, {uri}, opts);
    return result < 0 ? 0 : id;
}

int nagi_step() { return session ? aria2::run(session, aria2::RUN_ONCE) : -1; }

int nagi_action(uint64_t gid, int action) {
    if (!session) return -1;
    if (action == 0) return aria2::pauseDownload(session, gid);
    if (action == 1) return aria2::unpauseDownload(session, gid);
    return aria2::removeDownload(session, gid, true);
}

NagiSnapshot nagi_read(uint64_t gid) {
    NagiSnapshot result = {-1, -1, 0, -1, 0};
    if (!session) return result;
    std::unique_ptr<aria2::DownloadHandle, decltype(&aria2::deleteDownloadHandle)>
        h(aria2::getDownloadHandle(session, gid), aria2::deleteDownloadHandle);
    if (!h) return result;
    result.received = h->getCompletedLength();
    result.total = h->getTotalLength();
    result.error = h->getErrorCode();
    switch (h->getStatus()) {
        case aria2::DOWNLOAD_ACTIVE:
        case aria2::DOWNLOAD_WAITING: result.state = 0; break;
        case aria2::DOWNLOAD_PAUSED: result.state = 1; break;
        case aria2::DOWNLOAD_COMPLETE: {
            result.state = 2;
            const auto &children = h->getFollowedBy();
            if (!children.empty()) result.next = children.front();
            break;
        }
        default: result.state = -1;
    }
    return result;
}

void nagi_close() {
    if (!session) return;
    aria2::shutdown(session, true);
    while (aria2::run(session, aria2::RUN_ONCE) > 0) {}
    aria2::sessionFinal(session);
    session = nullptr;
    aria2::libraryDeinit();
}
