"""Nagi iOS changes to the pinned Motrix source, 2026-12-30."""
from pathlib import Path
import re
import sys

src = Path(sys.argv[1]) / "src"


def edit(name, transform):
    path = src / name
    data = path.read_text(encoding="utf8")
    patched = transform(data)
    if data == patched:
        raise RuntimeError("Unexpected upstream content in " + name)
    path.write_text("// Modified for Nagi iOS on 2026-12-30\n" + patched, encoding="utf8")


def replace_region(text, first, last, replacement):
    start = text.index(first)
    end = text.index(last, start)
    return text[:start] + replacement + text[end:]


def hooks(code):
    start = code.index("\n{", code.index("void executeHook("))
    end = code.index("\n}\n\n} // namespace", start)
    return code[:start] + "\n{\n  // External commands are not supported on iOS." + code[end:]


edit("util.cc", hooks)
edit("option_processing.cc", lambda s: s.replace("daemon(0, 0)", "(-1)"))
edit("daemon.cc", lambda s: s[:s.index("int daemon(")] + "int daemon(int, int) { return -1; }\n}\n")
edit("aria2api.cc", lambda s: s + '\nextern "C" const char* nagi_core_version() { return PACKAGE_VERSION "-motrix.30"; }\n')


def sockets(s):
    return re.sub(r"(sock_t fd = socket\([^\n]+;)", r"""\1
  if (fd >= 0) {
    const int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, sizeof(yes));
  }""", s)


edit("SocketCore.cc", sockets)
# Only the system trust store is supported. No macOS client identity lookup.
edit("AppleTLSContext.cc", lambda s: s[:s.index('#include "AppleTLSContext.h"')] + '''
#include "AppleTLSContext.h"
namespace aria2 {
TLSContext* TLSContext::make(TLSSessionSide side, TLSVersion ver) {
  return new AppleTLSContext(side, ver);
}
AppleTLSContext::~AppleTLSContext() = default;
bool AppleTLSContext::addCredentialFile(const std::string&, const std::string&) { return false; }
bool AppleTLSContext::addTrustedCACertFile(const std::string&) { return false; }
SecIdentityRef AppleTLSContext::getCredentials() { return nullptr; }
}
''')
edit("AppleTLSSession.h", lambda s: s.replace("SSLContextRef sslCtx_;",
     "SSLContextRef sslCtx_;\n  bool peerConfigured_ = false;"))


def tls(s):
    s = replace_region(s, "namespace {", "namespace aria2 {", "")
    s = replace_region(s, "#if defined(__MAC_10_8)", "int AppleTLSSession::init(", """
  if (ctx->getSide() != TLS_CLIENT || !ctx->getVerifyPeer()) {
    state_ = st_error;
    return;
  }
  sslCtx_ = SSLCreateContext(nullptr, kSSLClientSide, kSSLStreamType);
  if (!sslCtx_ || SSLSetProtocolVersionMin(sslCtx_, kTLSProtocol12) != noErr) {
    state_ = st_error;
  }
  // Secure Transport performs default server trust and hostname evaluation.
}

AppleTLSSession::~AppleTLSSession() {
  closeConnection();
  if (sslCtx_) CFRelease(sslCtx_);
}

""")
    s = s.replace("SSLSetPeerDomainName(sslCtx_, hostname.c_str(), hostname.length());",
                  "SSLSetPeerDomainName(sslCtx_, hostname.c_str(), hostname.length());\n"
                  "  peerConfigured_ = (lastError_ == noErr);")
    s = replace_region(s, "  if (!hostname.empty()) {", "  lastError_ = SSLHandshake", """
  if (hostname.empty() || (!peerConfigured_ && setSNIHostname(hostname) != TLS_ERR_OK)) {
    state_ = st_error;
    return TLS_ERR_ERROR;
  }
""")
    s = replace_region(s, "  case errSSLServerAuthCompleted:", "  default:", "")
    s = replace_region(s, "  SSLCipherSuite suite =", "  switch (proto)", "")
    return s


edit("AppleTLSSession.cc", tls)
for path in src.glob("*.cc"):
    if re.search(r"\b(fork|execlp|posix_spawn|popen)\s*\(", path.read_text(encoding="utf8")):
        raise RuntimeError(str(path))

# Read-only session snapshots, no RPC listener. Keep tracker counters on their owning session.
edit("aria2api.cc", lambda s: s + "\n" + Path(__file__).with_name("Diagnostics.inc").read_text(encoding="utf8"))
edit("DefaultBtAnnounce.h", lambda s: "#include <map>\n#include <ctime>\n#include <chrono>\n" + s.replace("public:", """public:
  struct NagiStats {
    int state=0, ok=0, fail=0, interval=-1, minimum=-1, peers=-1, seeds=-1, leech=-1;
    long long last=0, ms=-1;
    std::chrono::steady_clock::time_point start;
    void finish(int code) {
      state=code;
      ms=std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now()-start).count();
    }
  };
  std::map<std::string,NagiStats> nagiStats;
  NagiStats& currentStats() { return nagiStats[announceList_.getAnnounce()]; }
""",1))
def announce(s):
    return (s.replace("announceStart() { ++trackers_; }", """announceStart() {
      ++trackers_;
      auto& v=currentStats();
      v.state=1; v.last=std::time(nullptr); v.start=std::chrono::steady_clock::now();
      v.peers=v.seeds=v.leech=-1;
    }""").replace("announceList_.announceSuccess();", """auto& v=currentStats();
    v.ok++; v.finish(2); v.interval=interval_.count(); v.minimum=minInterval_.count();
    announceList_.announceSuccess();""").replace("announceList_.announceFailure();", """currentStats().fail++; currentStats().finish(3);
    announceList_.announceFailure();""").replace("peerStorage_->addPeer(peers);",
        "currentStats().peers=std::max(0,currentStats().peers)+peers.size(); peerStorage_->addPeer(peers);")
        .replace("complete_ = comp->i();","complete_ = currentStats().seeds = comp->i();")
        .replace("incomplete_ = incomp->i();","incomplete_ = currentStats().leech = incomp->i();")
        .replace("complete_ = reply->seeders;", "currentStats().peers=reply->peers.size(); complete_ = currentStats().seeds = reply->seeders;")
        .replace("incomplete_ = reply->leechers;", "incomplete_ = currentStats().leech = reply->leechers;"))
edit("DefaultBtAnnounce.cc",announce)

# Worker-confined observations. Never retain a socket, URI, cookie or request.
edit("SegmentMan.h",lambda s:s.replace("public:", """public:
  const SegmentEntries& nagiEntries() const { return usedSegmentEntries_; }
""",1))
edit("RequestGroup.h",lambda s:s.replace("class RequestGroup {\npublic:", """class RequestGroup {
public:
  std::vector<std::string> nagiResponses;
  std::shared_ptr<uint64_t> nagiRangeRequests = std::make_shared<uint64_t>(0);
"""))
edit("HttpRequest.h",lambda s:s.replace("public:", "public:\n  std::string nagiRange;",1))
edit("HttpRequest.cc",lambda s:s.replace('builtinHds.emplace_back("Range:", rangeHeader);',
    'nagiRange = rangeHeader; builtinHds.emplace_back("Range:", rangeHeader);'))
edit("HttpResponseCommand.cc",lambda s:s.replace('#include "HttpHeader.h"', '#include "HttpHeader.h"\n#include <sstream>').replace(
    'const auto& httpHeader = httpResponse->getHttpHeader();',r"""const auto& httpHeader = httpResponse->getHttpHeader();
  if (auto* owner = getRequestGroup()) {
    try {
      auto& request = httpResponse->getHttpRequest();
      auto& r = request->getRequest();

      std::ostringstream line;
      line << getCuid() << '\t' << r->getMethod() << '\t' << r->getHost()
           << '\t' << r->getConnectedAddr() << '\t' << r->getConnectedPort()
           << '\t' << httpHeader->getVersion() << '\t' << httpHeader->getStatusCode()
           << '\t' << r->getTryCount() << '\t' << r->getRedirectCount() << '\t' << request->nagiRange;
      for (int field : {HttpHeader::CONTENT_TYPE,HttpHeader::CONTENT_LENGTH,HttpHeader::CONTENT_RANGE,
          HttpHeader::CONTENT_ENCODING,HttpHeader::LAST_MODIFIED,HttpHeader::ETAG,HttpHeader::CONTENT_DISPOSITION}) {
        line << '\t' << httpHeader->find(field).substr(0,256);
      }
      line << '\t' << r->getProtocol() << '\t'
           << std::chrono::duration_cast<std::chrono::milliseconds>(
                 std::chrono::steady_clock::now()-request->nagiSent).count();
      auto& history = owner->nagiResponses;
      if (history.size() == 32) history.erase(history.begin());
      history.push_back(line.str());
    } catch (...) { /* Observation must not change response handling. */ }
  }"""))

# Preserve bounded response observations when the group leaves the active queue.
edit("DownloadResult.h",lambda s:s.replace("struct DownloadResult {","""struct DownloadResult {
  std::vector<std::string> nagiResponses;
  uint64_t nagiRangeResponses = 0;
  int64_t nagiSent = 0;"""))
edit("RequestGroup.cc",lambda s:s.replace("res->sessionDownloadLength = st.sessionDownloadLength;", """res->sessionDownloadLength = st.sessionDownloadLength;
  res->nagiSent = st.sessionUploadLength;
  res->nagiResponses = nagiResponses;
  res->nagiRangeResponses = *nagiRangeRequests;"""))
edit("HttpRequest.h", lambda s:"#include <chrono>\n"+s.replace("std::string nagiRange;","std::string nagiRange;\n  std::chrono::steady_clock::time_point nagiSent;\n  std::shared_ptr<uint64_t> nagiRangeRequests;"))
edit("HttpConnection.cc",lambda s:s.replace("socketBuffer_.pushStr(std::move(request));", """httpRequest->nagiSent = std::chrono::steady_clock::now();
  if (httpRequest->nagiRangeRequests && !httpRequest->nagiRange.empty()) ++*httpRequest->nagiRangeRequests;
  socketBuffer_.pushStr(std::move(request));"""))

edit("HttpRequestCommand.cc",lambda s:s.replace("httpRequest->addHeader(option->get(PREF_HEADER));","""httpRequest->nagiRangeRequests = rg->nagiRangeRequests;
  if (req->getCurrentUri() == req->getUri() && !req->getRedirectCount()) {
    httpRequest->addHeader(option->get(PREF_HEADER));
  }"""))
