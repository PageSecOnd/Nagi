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
