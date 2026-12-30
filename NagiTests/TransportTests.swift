import XCTest
@testable import Nagi

final class TransportTests: XCTestCase {
    @MainActor func testHTTP() async throws {
        try Files.prepare()
        let engine = URLSessionDownloadEngine(configuration: .default)
        defer { engine.invalidate() }
        for endpoint in ["redirect", "unknown", "404", "slow"] {
            let url = try XCTUnwrap(URL(string: "http://127.0.0.1:18086/" + endpoint))
            var id = UUID()
            var paused = false
            var resumed = false
            let terminal = XCTestExpectation(description: "URLSession terminal event for " + endpoint)
            var failure: String?
            engine.onEvent = { event in
                switch event {
                case let .progress(key, count, _) where key == id:
                    if endpoint == "slow", !paused, count >= 65_536 {
                        paused = true
                        engine.pause(key)
                    }
                case let .paused(key, data) where key == id:
                    XCTAssertNotNil(data, "Range fixture must produce resume data")
                    resumed = true
                    id = UUID()
                    do { try engine.start(id, source: url, resumeData: data) }
                    catch { failure = error.localizedDescription; terminal.fulfill() }
                case let .failed(key, reason, _) where key == id:
                    failure = reason
                    terminal.fulfill()
                case let .ready(key, _) where key == id:
                    terminal.fulfill()
                default: break
                }
            }
            try engine.start(id, source: url, resumeData: nil)
            // A cold simulator can spend tens of seconds starting the networking daemon.
            // Wait for the actual delegate event, independently of UI scheduling.
            let result = await XCTWaiter.fulfillment(of: [terminal], timeout: 120)
            engine.onEvent = nil
            guard result == .completed else {
                engine.cancel(id)
                XCTFail("No terminal URLSession event for " + endpoint + ": " + String(describing: result))
                return
            }
            if endpoint == "404" {
                XCTAssertEqual(failure, "HTTP 404")
            } else {
                XCTAssertNil(failure)
                if endpoint == "slow" { XCTAssertTrue(paused && resumed) }
                let file = Files.incoming(id)
                XCTAssertEqual(Files.size(file), 4_194_304)
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close(); try? FileManager.default.removeItem(at: file) }
                var index = 0
                while let chunk = try handle.read(upToCount: 32768), !chunk.isEmpty {
                    guard chunk.allSatisfy({ byte in
                        defer { index += 1 }
                        return byte == UInt8(truncatingIfNeeded: index)
                    }) else { XCTFail("Corrupted data at \(index)"); break }
                }
            }
        }
    }
}
