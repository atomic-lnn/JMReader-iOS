import Foundation
import ImageIO
import Network

enum ImageValidation {
    static func isComplete(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetStatus(source) == .statusComplete,
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? NSNumber,
              let height = props[kCGImagePropertyPixelHeight] as? NSNumber else { return false }
        return width.intValue > 0 && height.intValue > 0 && CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
    }

    static func isImage(_ data: Data) -> Bool {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, options) else { return false }
        return isComplete(source)
    }
}

/// 以磁盘路径为键，共享下载。最后一位调用者离开时才取消网络任务。
actor ImageTransferPool {
    enum Priority: Int { case offline, prefetch, cover, visible }

    private struct Job {
        let id = UUID()
        let fetch: @Sendable () async throws -> Data
        var priority: Priority
        var waiters: [UUID: CheckedContinuation<Data, Error>] = [:]
        var task: Task<Void, Never>?
    }

    private let monitor = NWPathMonitor()
    private var started = false
    private var jobs: [URL: Job] = [:]
    private var queue: [URL] = []
    private var running = 0
    private var limit = 2
    private var constrained = true

    deinit { monitor.cancel() }

    func prefersLowData() -> Bool {
        if !started {
            started = true
            monitor.pathUpdateHandler = { [weak self] path in
                let expensive = path.isExpensive || path.isConstrained || path.usesInterfaceType(.cellular)
                Task { await self?.update(expensive) }
            }
            monitor.start(queue: DispatchQueue(label: "jmreader.network"))
        }
        return constrained
    }

    private func update(_ expensive: Bool) {
        constrained = expensive
        limit = expensive ? 2 : 4
        pump()
    }

    func data(for key: URL, priority: Priority, fetch: @escaping @Sendable () async throws -> Data) async throws -> Data {
        _ = prefersLowData()
        let waiter = UUID()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                if jobs[key] == nil {
                    jobs[key] = Job(fetch: fetch, priority: priority)
                    queue.append(key)
                } else if let old = jobs[key], priority.rawValue > old.priority.rawValue {
                    jobs[key]?.priority = priority
                }
                jobs[key]?.waiters[waiter] = continuation
                pump()
            }
        } onCancel: {
            Task { await self.cancel(waiter, key: key) }
        }
    }

    func prioritize(_ key: URL) {
        if jobs[key]?.task == nil { jobs[key]?.priority = .visible }
    }

    private func cancel(_ waiter: UUID, key: URL) {
        guard let continuation = jobs[key]?.waiters.removeValue(forKey: waiter) else { return }
        continuation.resume(throwing: CancellationError())
        if let job = jobs[key], job.waiters.isEmpty {
            jobs.removeValue(forKey: key)
            queue.removeAll { $0 == key }
            job.task?.cancel()
        }
    }

    private func pump() {
        while running < limit, let key = queue.max(by: {
            (jobs[$0]?.priority.rawValue ?? 0) < (jobs[$1]?.priority.rawValue ?? 0)
        }), let job = jobs[key] {
            queue.removeAll { $0 == key }
            running += 1
            let priority: TaskPriority = job.priority == .visible ? .userInitiated : .utility
            jobs[key]?.task = Task(priority: priority) {
                let result: Result<Data, Error>
                do {
                    try Task.checkCancellation()
                    result = .success(try await job.fetch())
                } catch {
                    result = .failure(error)
                }
                running -= 1
                if jobs[key]?.id == job.id, let completed = jobs.removeValue(forKey: key) {
                    for waiter in completed.waiters.values { waiter.resume(with: result) }
                }
                pump()
            }
        }
    }
}
