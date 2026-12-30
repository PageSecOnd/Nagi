import XCTest
import SwiftData
@testable import Nagi

final class NagiTests: XCTestCase {
    func testLinks() {
        XCTAssertEqual(Links.parse(" https://example.org/a?q=x#frag ")?.absoluteString, "https://example.org/a?q=x")
        XCTAssertNotNil(Links.parse("http://localhost:8000/file"))
        for value in ["ftp://host", "http://", "https://user:password@example.org", "abc", "https://a b"] {
            XCTAssertNil(Links.parse(value))
        }
    }

    func testPaths() throws {
        XCTAssertEqual(Files.clean(".."), "Download")
        XCTAssertEqual(Files.clean("a/b:c"), "a_b_c")
        XCTAssertLessThanOrEqual(Files.clean(String(repeating: "凪", count: 100)).utf8.count, 215)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data([42]).write(to: Files.available("x.zip", in: dir))
        XCTAssertEqual(Files.available("x.zip", in: dir).lastPathComponent, "x (2).zip")
    }

    func testMetrics() {
        XCTAssertEqual(Metrics.size(-1), "—")
        XCTAssertEqual(Metrics.size(1_000_000), ByteCountFormatter.string(fromByteCount: 1_000_000, countStyle: .file))
        var meter = Meter(bytes: 30, time: 10)
        meter.sample(130, at: 12)
        XCTAssertEqual(meter.rate, 50)
        XCTAssertEqual(Metrics.eta(130, 231, meter.rate), 3)
        XCTAssertNil(Metrics.eta(0, -1, 1))
        XCTAssertNil(Metrics.eta(0, 20, 0))
        meter.sample(0, at: 13)
        XCTAssertEqual(meter.rate, 0)
    }

    func testFIFOAndRetry() throws {
        let source = try XCTUnwrap(Links.parse("https://example.org"))
        let rows = (0..<4).map { _ in Download(source) }
        rows[0].phase = .pausing
        rows[1].phase = .completed
        rows[1].requeue()
        XCTAssertEqual(rows[1].phase, .completed)
        XCTAssertEqual(Scheduler.next(rows, limit: 2).map(\.id), [rows[2].id])
        rows[0].phase = .paused
        rows[0].received = 77
        rows[0].resumeData = Data([7])
        rows[0].requeue()
        XCTAssertEqual(rows[0].phase, .queued)
        XCTAssertEqual(rows[0].received, 77)
        XCTAssertEqual(Scheduler.next(rows, limit: 1).first?.id, rows[0].id)
    }

    @MainActor func testRecoveryInFreshContext() throws {
        let history = try History(memory: true)
        let row = Download(try XCTUnwrap(Links.parse("https://example.org/a.zip")))
        row.phase = .paused
        row.received = 201
        row.resumeData = Data([1, 2, 3])
        history.context.insert(row)
        try history.context.save()
        let other = ModelContext(history.context.container)
        let loaded = try XCTUnwrap(other.fetch(FetchDescriptor<Download>()).first)
        XCTAssertEqual(row.attempt, loaded.attempt)
        XCTAssertEqual(loaded.received, 201)
        XCTAssertEqual(loaded.phase, .paused)
        XCTAssertEqual(loaded.resumeData, row.resumeData)
    }
}
