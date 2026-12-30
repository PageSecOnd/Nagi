#include "BtRegistry.h"
#include "PeerStorage.h"
#include "Peer.h"
#include "DefaultBtAnnounce.h"
#include "DHTNode.h"
#include "DHTTaskQueue.h"
#include "DHTTaskFactory.h"
#include "DHTPeerAnnounceStorage.h"
#include "DHTTokenTracker.h"
#include "DHTMessageDispatcher.h"
#include "DHTMessageReceiver.h"
#include "DHTMessageFactory.h"
#include "DHTMessageCallback.h"
#include "DHTRegistry.h"
#include "Piece.h"
#include "PieceStorage.h"
#include "DHTRoutingTable.h"
#include "DHTBucket.h"
#include "CheckIntegrityEntry.h"
#include <sstream>
#include <cstring>

namespace aria2 {
static int nagi_nodes(const std::unique_ptr<DHTRoutingTable>& table) {
  if (!table) return -1;
  std::vector<std::shared_ptr<DHTBucket>> buckets;
  table->getBuckets(buckets);
  int n = 0;
  for (const auto& b : buckets) n += b->countNode();
  return n;
}
extern "C" char* nagi_inspect(Session* session, uint64_t gid, bool detail) {
  try {
    auto& e = session->context->reqinfo->getDownloadEngine();
    auto group = e->getRequestGroupMan()->findGroup(gid);
    if (!group) return nullptr;
    auto& reg = e->getBtRegistry();
    auto bt = reg->get(gid);
    auto& check = e->getCheckIntegrityMan();
    bool verifying = check && check->isPicked([&group](const CheckIntegrityEntry& entry){
      return entry.getRequestGroup() == group.get();
    });
    std::ostringstream s;
    s << (verifying ? 1 : (group->downloadFinished() ? 2 : 0)) << '\t'
      << nagi_nodes(DHTRegistry::getData().routingTable) << '\t'
      << nagi_nodes(DHTRegistry::getData6().routingTable) << '\t' << reg->getTcpPort() << '\n';
    if (detail && bt && bt->peerStorage) {
      if (auto store = group->getPieceStorage()) {
        std::vector<std::shared_ptr<Piece>> current;
        store->getInFlightPieces(current);
        for (const auto& piece : current) s << "I\t" << piece->getIndex() << '\n';
      }
      size_t budget = 1024 * 1024;
      for (const auto& p : bt->peerStorage->getUsedPeers()) {
        if (!p->isActive()) continue;
        s << "P\t" << p->getIPAddress() << '\t' << p->getPort() << '\t'
          << util::toHex(p->getPeerId(),20) << '\t' << p->calculateDownloadSpeed() << '\t'
          << p->calculateUploadSpeed() << '\t' << p->getSessionDownloadLength() << '\t'
          << p->getSessionUploadLength() << '\t' << p->getCompletedLength() << '\t'
          << p->isSeeder() << '\t' << p->isIncomingPeer() << '\t'
          << p->amChoking() << p->peerChoking() << p->amInterested() << p->peerInterested() << '\t';
        auto n = p->getBitfieldLength();
        if (n && n <= budget) { s << util::toHex(p->getBitfield(),n); budget -= n; }
        s << '\n';
      }
      if (bt->btAnnounce) {
        auto a = static_cast<DefaultBtAnnounce*>(bt->btAnnounce.get());
        for (auto& pair : a->nagiStats) {
          const auto& v = pair.second;
          s << "T\t" << util::toHex((const unsigned char*)pair.first.data(),pair.first.size())
            << '\t' << v.state << '\t' << v.ok << '\t' << v.fail << '\t' << v.last << '\t'
            << v.ms << '\t' << v.interval << '\t' << v.minimum << '\t' << v.peers
            << '\t' << v.seeds << '\t' << v.leech << '\n';
        }
      }
    }
    return strdup(s.str().c_str());
  } catch (...) { return nullptr; }
}
}
