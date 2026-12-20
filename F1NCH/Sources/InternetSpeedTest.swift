import Foundation

struct SpeedTestResult: Codable {
    let downloadMbps: Double
    let uploadMbps: Double
    let idleLatencyMS: Double?
    let downloadLatencyMS: Double?
    let uploadLatencyMS: Double?
    let receivedBytes: Int64?
    let sentBytes: Int64?
    let interfaceName: String?
    let finishedAt: Date
    var idleJitterMS: Double? = nil
    var provider: String? = nil
    var endpoint: String? = nil
}

enum SpeedTestPhase: String, Codable, CaseIterable {
    case latency, download, upload
}

struct SpeedTestProgress {
    let phase: SpeedTestPhase
    let elapsed: TimeInterval
    let phaseFraction: Double
    let mbps: Double?
    let latencyMS: Double?
    let receivedBytes: Int64
    let sentBytes: Int64
}

// Clients call start/cancel on the main thread and receive events on that thread.
protocol SpeedTesting: AnyObject {
    func start(progress: @escaping (SpeedTestProgress) -> Void, completion: @escaping (Result<SpeedTestResult, Error>) -> Void)
    func cancel()
}

enum SpeedTestError: LocalizedError {
    case badResponse, unexpectedLength, timedOut, incomplete

    var errorDescription: String? {
        switch self {
        case .badResponse: return "The speed-test server did not accept the request. Check your connection and try again."
        case .unexpectedLength: return "The speed-test server returned a different amount of data than requested."
        case .timedOut: return "The speed test timed out. Check your connection and try again."
        case .incomplete: return "The speed test did not finish with enough measurements."
        }
    }
}

struct SpeedTestPlan {
    let idleProbes: Int
    let sizes: [Int]
    let flows: Int
    let targetDuration: TimeInterval
    let timeout: TimeInterval

    // Three HTTPS flows at each increasing size. The sum keeps both directions below 250 MB.
    static let standard = Self(idleProbes: 6, sizes: [100_000, 250_000, 1_000_000, 4_000_000, 10_000_000, 25_000_000],
                               flows: 3, targetDuration: 0.8, timeout: 45)
}

final class InternetSpeedTest: SpeedTesting {
    private let endpoint: URL
    private let plan: SpeedTestPlan
    private var job: SpeedMeasurement?
    private var runID: UUID?
    private var operation: Task<Void, Never>?
    private var timeout: DispatchWorkItem?

    init(endpoint: URL = URL(string: "https://speed.cloudflare.com")!, plan: SpeedTestPlan = .standard) {
        self.endpoint = endpoint
        self.plan = plan
    }

    deinit {
        timeout?.cancel()
        operation?.cancel()
        job?.stop()
    }

    func cancel() {
        precondition(Thread.isMainThread)
        runID = nil
        timeout?.cancel()
        timeout = nil
        operation?.cancel()
        operation = nil
        job?.stop()
        job = nil
    }

    func start(progress: @escaping (SpeedTestProgress) -> Void,
               completion: @escaping (Result<SpeedTestResult, Error>) -> Void) {
        precondition(Thread.isMainThread)
        cancel()
        let id = UUID()
        runID = id
        let next = SpeedMeasurement(endpoint: endpoint, plan: plan) { [weak self] sample in
            guard self?.runID == id else { return }
            progress(sample)
        }
        job = next
        let deadline = DispatchWorkItem { [weak self, weak next] in
            guard let self, let next, self.job === next else { return }
            self.cancel()
            completion(.failure(SpeedTestError.timedOut))
        }
        timeout = deadline
        DispatchQueue.main.asyncAfter(deadline: .now() + plan.timeout, execute: deadline)
        operation = Task { @MainActor [weak self] in
            let outcome: Result<SpeedTestResult, Error>
            do { outcome = .success(try await next.measure()) }
            catch let error as URLError where error.code == .timedOut { outcome = .failure(SpeedTestError.timedOut) }
            catch let error as SpeedTestError { outcome = .failure(error) }
            catch { outcome = .failure(SpeedTestError.badResponse) }
            guard let self, self.job === next, !Task.isCancelled else { return }
            self.cancel()
            completion(outcome)
        }
    }
}

enum SpeedTestStatistics {
    static func percentile(_ values: [Double], _ fraction: Double) -> Double? {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return nil }
        let rank = Double(sorted.count - 1) * fraction
        let lower = Int(rank.rounded(.down))
        let upper = Int(rank.rounded(.up))
        return sorted[lower] + (sorted[upper] - sorted[lower]) * (rank - Double(lower))
    }

    static func jitter(_ values: [Double]) -> Double? {
        guard values.count > 1 else { return nil }
        let deltas = zip(values.dropFirst(), values).map { abs($0 - $1) }
        return deltas.reduce(0, +) / Double(deltas.count)
    }
}

private final class SpeedMeasurement: NSObject, URLSessionTaskDelegate {
    private struct Flow {
        let task: URLSessionTask
        let size: Int
    }

    private let endpoint: URL
    private let plan: SpeedTestPlan
    private let progress: (SpeedTestProgress) -> Void
    private let started = ProcessInfo.processInfo.systemUptime
    private var bulk = [URLSession]()
    private var probe: URLSession!
    private var flowTasks = [Flow]()
    private var groupID = 0
    private var phase = SpeedTestPhase.latency
    private var phaseFraction = 0.0
    private var payloadReceived: Int64 = 0
    private var payloadSent: Int64 = 0
    private var loadedLatencies = [Double]()
    private var edge: String?

    init(endpoint: URL, plan: SpeedTestPlan, progress: @escaping (SpeedTestProgress) -> Void) {
        self.endpoint = endpoint
        self.plan = plan
        self.progress = progress
        super.init()
        bulk = (0..<plan.flows).map { _ in makeSession() }
        probe = makeSession()
    }

    private func makeSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 9
        config.timeoutIntervalForResource = 12
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    // Fixed measurement origin. A redirect or captive portal is a failure.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func stop() {
        bulk.forEach { $0.invalidateAndCancel() }
        probe.invalidateAndCancel()
    }

    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }

    @MainActor private func publish(mbps: Double? = nil, latency: Double? = nil) {
        guard !Task.isCancelled else { return }
        let received = phase == .download ? transferred(upload: false) : 0
        let sent = phase == .upload ? transferred(upload: true) : 0
        progress(SpeedTestProgress(phase: phase, elapsed: clock - started, phaseFraction: phaseFraction,
                                   mbps: mbps, latencyMS: latency, receivedBytes: payloadReceived + received,
                                   sentBytes: payloadSent + sent))
    }

    @MainActor private func transferred(upload: Bool) -> Int64 {
        flowTasks.reduce(0) { sum, flow in
            let count = upload ? flow.task.countOfBytesSent : flow.task.countOfBytesReceived
            return sum + min(Int64(flow.size), max(0, count))
        }
    }

    @MainActor private func request(size: Int, upload: Bool = false, lane: Int? = nil) -> URLRequest {
        let path = upload ? "__up" : "__down"
        var url = endpoint
        if let lane, endpoint.host == "speed.cloudflare.com",
           var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) {
            parts.host = "t\(lane).speed.cloudflare.com"
            url = parts.url ?? endpoint
        }
        url = url.appendingPathComponent(path).appending(queryItems: [URLQueryItem(name: "bytes", value: String(size))])
        var request = URLRequest(url: url)
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        if upload {
            request.httpMethod = "POST"
            request.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    @MainActor private func check(_ response: URLResponse, bytes: Int, expected: Int) throws {
        guard let response = response as? HTTPURLResponse, response.statusCode == 200 else { throw SpeedTestError.badResponse }
        guard bytes == expected else { throw SpeedTestError.unexpectedLength }
        if edge == nil, let code = response.value(forHTTPHeaderField: "cf-meta-colo") ??
            response.value(forHTTPHeaderField: "cf-ray")?.split(separator: "-").last.map(String.init),
           code.range(of: "^[A-Z]{3}$", options: .regularExpression) != nil {
            edge = code
        }
    }

    @MainActor private func latency() async throws -> Double {
        let start = clock
        let (data, response) = try await probe.data(for: request(size: 0))
        let ms = (clock - start) * 1_000
        try check(response, bytes: data.count, expected: 0)
        return ms
    }

    @MainActor private func transfer(size: Int, upload: Bool, lane: Int, body: Data?) async throws {
        try Task.checkCancellation()
        let request = request(size: size, upload: upload, lane: lane)
        let (data, response) = try await withCheckedThrowingContinuation { (reply: CheckedContinuation<(Data, URLResponse), Error>) in
            let completion: @Sendable (Data?, URLResponse?, Error?) -> Void = { data, response, error in
                if let error { reply.resume(throwing: error) }
                else if let data, let response { reply.resume(returning: (data, response)) }
                else { reply.resume(throwing: SpeedTestError.badResponse) }
            }
            let session = bulk[lane]
            let task = body.map { session.uploadTask(with: request, from: $0, completionHandler: completion) } ??
                session.dataTask(with: request, completionHandler: completion)
            flowTasks.append(Flow(task: task, size: size))
            task.resume()
        }
        try check(response, bytes: data.count, expected: upload ? 0 : size)
        if upload, let response = response as? HTTPURLResponse,
           let count = response.value(forHTTPHeaderField: "cf-meta-upload-bytes"), Int(count) != size {
            throw SpeedTestError.unexpectedLength
        }
    }

    @MainActor private func transferGroup(size: Int, upload: Bool, rung: Int) async throws -> (Double, TimeInterval) {
        groupID += 1
        let body = upload ? Data(count: size) : nil
        let previousFraction = phaseFraction
        let total = Int64(size) * Int64(plan.flows)
        let begin = clock
        var windows = [Double]()
        let ticker = Task { @MainActor in
            var lastBytes: Int64 = 0
            var lastTime = begin
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled else { return }
                let current = transferred(upload: upload)
                let now = clock
                let delta = current - lastBytes
                if current > 0, lastBytes < total, delta >= 0, now > lastTime {
                    let rate = Double(delta) * 8 / (now - lastTime) / 1_000_000
                    windows.append(rate)
                    phaseFraction = previousFraction + Double(current) / Double(total) / Double(plan.sizes.count)
                    publish(mbps: rate)
                }
                lastBytes = current
                lastTime = now
            }
        }
        defer { ticker.cancel(); flowTasks.removeAll() }
        try await withThrowingTaskGroup(of: Void.self) { tasks in
            for lane in 0..<plan.flows {
                tasks.addTask { try await self.transfer(size: size, upload: upload, lane: lane, body: body) }
            }
            do { for try await _ in tasks {} }
            catch { tasks.cancelAll(); stop(); throw error }
        }
        let duration = max(0.001, clock - begin)
        flowTasks.removeAll()
        if upload { payloadSent += total } else { payloadReceived += total }
        let average = Double(total) * 8 / duration / 1_000_000
        phaseFraction = Double(rung + 1) / Double(plan.sizes.count)
        publish(mbps: average)
        // Use full 300 ms windows once the ramp yields enough samples. The
        // first window includes connection and HTTP startup.
        let rate = windows.count >= 4 ? SpeedTestStatistics.percentile(Array(windows.dropFirst()), 0.9) ?? average : average
        return (rate, duration)
    }

    @MainActor private func bandwidth(upload: Bool) async throws -> (Double, Double?) {
        phase = upload ? .upload : .download
        phaseFraction = 0
        loadedLatencies.removeAll()
        publish()
        let observer = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { return }
                let count = transferred(upload: upload)
                guard !flowTasks.isEmpty else { continue }
                let cohort = groupID
                guard let ms = try? await latency(), !Task.isCancelled, groupID == cohort,
                      !flowTasks.isEmpty else { continue }
                let current = transferred(upload: upload)
                // The upload counter is the number of bytes handed to the
                // connection. A POST can still be in flight after it plateaus.
                let uploadInFlight = upload && current > 0 && flowTasks.contains { $0.task.state == .running }
                guard current > count || uploadInFlight else { continue }
                loadedLatencies.append(ms)
                publish(latency: ms)
            }
        }
        defer { observer.cancel() }
        var mbps: Double?
        var previous: Double?
        for (rung, size) in plan.sizes.enumerated() {
            let (rate, duration) = try await transferGroup(size: size, upload: upload, rung: rung)
            mbps = rate
            // Ramp through the small warmups. Stop once a measurable load
            // window has stabilized, or the fixed payload budget is reached.
            if duration >= 2.5 { break }
            if rung >= 3, duration >= plan.targetDuration, let previous,
               rate <= previous * 1.35 { break }
            previous = rate
        }
        guard let mbps else { throw SpeedTestError.incomplete }
        phaseFraction = 1
        publish()
        return (mbps, SpeedTestStatistics.percentile(loadedLatencies, 0.5))
    }

    @MainActor func measure() async throws -> SpeedTestResult {
        publish()
        _ = try await latency() // Exclude the first DNS/TLS handshake from the warmed HTTP baseline.
        var baseline = [Double]()
        for index in 1...plan.idleProbes {
            try Task.checkCancellation()
            let delay = try await latency()
            baseline.append(delay)
            phaseFraction = Double(index) / Double(plan.idleProbes)
            publish(latency: delay)
            if index < plan.idleProbes { try await Task.sleep(nanoseconds: 130_000_000) }
        }
        let down = try await bandwidth(upload: false)
        let up = try await bandwidth(upload: true)
        let host = endpoint.host ?? "speed.cloudflare.com"
        return SpeedTestResult(downloadMbps: down.0, uploadMbps: up.0,
                               idleLatencyMS: SpeedTestStatistics.percentile(baseline, 0.5),
                               downloadLatencyMS: down.1, uploadLatencyMS: up.1,
                               receivedBytes: payloadReceived, sentBytes: payloadSent, interfaceName: nil,
                               finishedAt: Date(), idleJitterMS: SpeedTestStatistics.jitter(baseline),
                               provider: "Cloudflare", endpoint: edge.map { host + " · " + $0 } ?? host)
    }
}
