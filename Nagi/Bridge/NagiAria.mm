#include "NagiAria.h"
#include <aria2/aria2.h>
#include <memory>
#include <cstring>
#include <string>

// The Swift worker exclusively owns this session on a serial dispatch queue.
// No C++ exceptions or libaria2-owned pointers may cross the C boundary.
namespace {
aria2::Session *session = nullptr;
bool initialized = false;
}

int nagi_open(const char *root, int dht4, int dht6) {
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
            {"enable-dht", dht4 ? "true":"false"}, {"enable-dht6", dht6 ? "true":"false"},
            // Motrix has no default bootstrap host for an empty routing table.
            {"dht-entry-point","dht.transmissionbt.com:6881"},
            {"dht-entry-point6","dht.transmissionbt.com:6881"},
            {"dht-file-path",std::string(root)+"/dht.dat"},{"dht-file-path6",std::string(root)+"/dht6.dat"},
            {"bt-enable-lpd","false"},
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
                  int connections, int splits, int minMiB, int retries, int waitSeconds, int cap, const char *headers) {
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
            {"max-download-limit", std::to_string(cap) + "K"},
            {"max-tries", std::to_string(retries + 1)}, {"retry-wait", std::to_string(waitSeconds)}
        };
        aria2::A2Gid id = 0;
        if (*headers) {
            std::string list(headers);
            for (size_t start=0; start<list.size();) {
                auto end=list.find('\n',start);
                opts.emplace_back("header",list.substr(start,end-start));
                if (end==std::string::npos) break;
                start=end+1;
            }
        }
        if (aria2::addUri(session, &id, {uri}, opts) < 0) return 0;
        return id;
    } catch (...) { return 0; }
}

uint64_t nagi_bt(const char *source, const char *folder, const char *selection, int mode, const char *extra, const char *exclude, int pex, int peers, int seed, int duration, int ratio) {
    if (!session) return 0;
    try {
        aria2::A2Gid id = 0;
        aria2::KeyVals opts = {{"dir",folder},{"check-integrity","true"},
            {"enable-peer-exchange",pex ? "true":"false"},{"bt-max-peers",std::to_string(peers)},
            {"seed-ratio",seed == 1 ? std::to_string(ratio) : "0"}};
        if (seed == 0 || seed == 2) opts.emplace_back("seed-time",seed == 0 ? "0" : std::to_string(duration));
        if (*extra) opts.emplace_back("bt-tracker",extra);
        if (*exclude) opts.emplace_back("bt-exclude-tracker",exclude);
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
        result.connections = h->getConnections();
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

extern "C" char *nagi_inspect(aria2::Session*, uint64_t, bool);
char *nagi_details(uint64_t gid, int detail) {
    try {
        if (!session) return nullptr;
        std::unique_ptr<aria2::DownloadHandle, decltype(&aria2::deleteDownloadHandle)>
            h(aria2::getDownloadHandle(session,gid),aria2::deleteDownloadHandle);
        if (!h) return nullptr;
        std::unique_ptr<char,decltype(&free)> raw(nagi_inspect(session,gid,detail),free);
        if (!raw) return nullptr;
        std::string result(raw.get());
        result += "S\t"+std::to_string(h->getUploadLength())+"\t"+std::to_string(h->getUploadSpeed())+"\t"+std::to_string(h->getConnections())+"\n";
        // Mode 2 inspects magnet peers and trackers before file geometry is known.
        if (detail == 1) {
            auto bits=h->getBitfield();
            result += "B\t";
            for (unsigned char c:bits) {
                result += "0123456789abcdef"[c>>4];
                result += "0123456789abcdef"[c&15];
            }
            result += "\n";
            for (const auto &f:h->getFiles())
                result += "F\t"+std::to_string(f.index)+"\t"+std::to_string(f.completedLength)+"\n";
        }
        return strdup(result.c_str());
    } catch (...) { return nullptr; }
}

extern "C" char* nagi_stream(aria2::Session*, uint64_t, bool);
char *nagi_http(uint64_t gid, int detail) {
    if (!session) return nullptr;
    try {
        std::unique_ptr<aria2::DownloadHandle, decltype(&aria2::deleteDownloadHandle)>
            h(aria2::getDownloadHandle(session,gid),aria2::deleteDownloadHandle);
        if (!h) return nullptr;
        std::unique_ptr<char,decltype(&free)> data(nagi_stream(session,gid,detail),free);
        std::string s = data ? data.get() : "-1\t-1\t-1\n";
        if (detail && h->getTotalLength()>0 && h->getPieceLength()>0) {
            auto b=h->getBitfield();
            s += "B\t"+std::to_string(h->getPieceLength())+"\t"+std::to_string(h->getNumPieces())+"\t";
            for (unsigned char c:b) {
                s += "0123456789abcdef"[c>>4];
                s += "0123456789abcdef"[c&15];
            }
        }
        return strdup(s.c_str());
    } catch (...) { return nullptr; }
}
