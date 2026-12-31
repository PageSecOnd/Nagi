import Foundation
import Security

@MainActor
final class URLSessionDownloadEngine: NSObject, DownloadEngine, URLSessionDownloadDelegate {
    static let identifier = "com.nonishiki.nagi.transfers.v1"
    var onEvent: (@MainActor (EngineEvent) -> Void)?
    private var tasks: [UUID: URLSessionDownloadTask] = [:]
    private var pausing = Set<UUID>()
    private var resumeFallback: [UUID: Data] = [:]
    private let configuration: URLSessionConfiguration
    private lazy var session = URLSession(configuration: configuration, delegate: self, delegateQueue: .main)

    init(configuration: URLSessionConfiguration = .background(withIdentifier: URLSessionDownloadEngine.identifier)) {
        self.configuration = configuration
        super.init()
        configuration.isDiscretionary = false
        if configuration.identifier != nil { configuration.sessionSendsLaunchEvents = true }
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
    }

    func reconnect(_ valid: Set<UUID>) async -> Set<UUID> {
        for task in await session.allTasks {
            guard let download = task as? URLSessionDownloadTask,
                  let id = task.taskDescription.flatMap(UUID.init(uuidString:)),
                  valid.contains(id), tasks[id] == nil else { task.cancel(); continue }
            tasks[id] = download
            if download.state == .suspended { download.resume() }
        }
        return Set(tasks.keys)
    }

    func start(_ token: UUID, source: URL, resumeData: Data?) throws {
        let task: URLSessionDownloadTask
        if let resumeData {
            task = session.downloadTask(withResumeData: resumeData)
        } else {
            task = session.downloadTask(with: source)
        }
        task.taskDescription = token.uuidString
        tasks[token] = task
        task.resume()
    }

    func pause(_ token: UUID) {
        guard let task = tasks[token] else { onEvent?(.paused(token, nil)); return }
        pausing.insert(token)
        task.cancel(byProducingResumeData: { [weak self] data in
            Task { @MainActor in
                guard let self, self.pausing.remove(token) != nil else { return }
                let fallback = self.resumeFallback.removeValue(forKey: token)
                self.onEvent?(.paused(token, data ?? fallback))
            }
        })
    }

    func cancel(_ token: UUID) {
        pausing.remove(token)
        resumeFallback[token] = nil
        tasks.removeValue(forKey: token)?.cancel()
    }
    func invalidate() { session.invalidateAndCancel() }

    // URLSession uses OperationQueue.main. Its temporary URL expires when the delegate returns.
    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let token = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        let response = downloadTask.response as? HTTPURLResponse
        let code = response?.statusCode ?? 0
        let event: EngineEvent
        if !(200...299).contains(code) {
            event = .failed(token, "HTTP \(code)", nil)
        } else {
            do {
                try FileManager.default.moveItem(at: location, to: Files.incoming(token))
                event = .ready(token, response?.suggestedFilename)
            } catch {
                event = .failed(token, error.localizedDescription, nil)
            }
        }
        MainActor.assumeIsolated { self.onEvent?(event) }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite total: Int64) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        MainActor.assumeIsolated {
            self.onEvent?(.traffic(id,bytesWritten))
            self.onEvent?(.progress(id, totalBytesWritten, total))
        }
    }

    // Inspect a supplied chain only. Leave evaluation and authentication to the OS.
    nonisolated func urlSession(_ session:URLSession,task:URLSessionTask,didReceive challenge:URLAuthenticationChallenge,
                                completionHandler:@escaping @Sendable (URLSession.AuthChallengeDisposition,URLCredential?) -> Void) {
        defer { completionHandler(.performDefaultHandling,nil) }
        guard let token = task.taskDescription.flatMap(UUID.init(uuidString:)),
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return }
        var details:[String:String] = ["TLS Host":challenge.protectionSpace.host]
        details["证书主体"] = SecCertificateCopySubjectSummary(leaf) as String?
        if chain.count > 1 { details["上级证书"] = SecCertificateCopySubjectSummary(chain[1]) as String? }
        if let start = SecCertificateCopyNotValidBeforeDate(leaf) { details["有效期始"] = (start as Date).formatted() }
        if let end = SecCertificateCopyNotValidAfterDate(leaf) { details["有效期止"] = (end as Date).formatted() }
        let event = EngineEvent.certificate(token,details)
        MainActor.assumeIsolated { self.onEvent?(event) }
    }

    nonisolated func urlSession(_ session:URLSession,task:URLSessionTask,didFinishCollecting metrics:URLSessionTaskMetrics) {
        guard let token = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        let rows = metrics.transactionMetrics.suffix(32).map(Transaction.init)
        MainActor.assumeIsolated { self.onEvent?(.metrics(token,rows)) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask,
                                didCompleteWithError error: Error?) {
        guard let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        MainActor.assumeIsolated {
            self.tasks[id] = nil
            if let error {
                let info = error as NSError
                let resume = info.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                if info.domain == NSURLErrorDomain && info.code == NSURLErrorCancelled {
                    if self.pausing.contains(id) {
                        self.resumeFallback[id] = resume
                        return
                    }
                    self.onEvent?(.paused(id, resume))
                } else {
                    self.onEvent?(.failed(id, "URLSession \(info.code) · " + error.localizedDescription, resume))
                }
            }
        }
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        MainActor.assumeIsolated { self.onEvent?(.drained) }
    }
}
