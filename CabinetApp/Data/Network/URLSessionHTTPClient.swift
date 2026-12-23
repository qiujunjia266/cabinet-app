import Foundation

struct URLSessionHTTPClient: Sendable {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func send(
        to url: URL,
        headers: [String: String],
        body: Data,
        timeout: TimeInterval
    ) async throws -> (Data, HTTPURLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        for (key, value) in headers {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let holder = TaskHolder()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = self.session.dataTask(with: request) { data, response, error in
                    if let error = error {
                        continuation.resume(throwing: Self.mapTransportError(error))
                        return
                    }
                    guard let http = response as? HTTPURLResponse else {
                        continuation.resume(throwing: NetworkError.networkUnavailable)
                        return
                    }
                    if let failure = Self.mapHTTPStatus(http, data: data ?? Data()) {
                        continuation.resume(throwing: failure)
                        return
                    }
                    continuation.resume(returning: (data ?? Data(), http))
                }
                holder.set(task)
                task.resume()
            }
        } onCancel: {
            holder.cancel()
        }
    }

    static func buildURL(baseURLString: String, path: String) throws -> URL {
        let trimmed = baseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.isEmpty, let url = URL(string: trimmed + path) else {
            throw NetworkError.invalidBaseURL(baseURLString)
        }
        return url
    }

    private static func mapTransportError(_ error: Error) -> NetworkError {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return .cancelled
            case .timedOut:
                return .timeout
            case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost,
                 .cannotConnectToHost, .dnsLookupFailed:
                return .networkUnavailable
            default:
                return .networkUnavailable
            }
        }
        return .networkUnavailable
    }

    private static func mapHTTPStatus(_ response: HTTPURLResponse, data: Data) -> NetworkError? {
        switch response.statusCode {
        case 200..<300:
            return nil
        case 401, 403:
            return .unauthorized(status: response.statusCode)
        case 429:
            return .rateLimited(retryAfter: parseRetryAfter(response.value(forHTTPHeaderField: "Retry-After")))
        default:
            let text = String(data: data.prefix(512), encoding: .utf8) ?? ""
            return .serverError(status: response.statusCode, message: RedactedLogger.redacted(text))
        }
    }

    private static func parseRetryAfter(_ raw: String?) -> TimeInterval? {
        guard let raw, !raw.isEmpty else { return nil }
        if let seconds = Double(raw.trimmingCharacters(in: .whitespaces)) {
            return max(0, seconds)
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: raw) {
            return max(0, date.timeIntervalSinceNow)
        }
        return nil
    }

    private final class TaskHolder: @unchecked Sendable {
        private let mutex = NSLock()
        private var task: URLSessionDataTask?
        private var cancelled = false

        func set(_ task: URLSessionDataTask) {
            mutex.lock()
            self.task = task
            let shouldCancel = cancelled
            mutex.unlock()
            if shouldCancel { task.cancel() }
        }

        func cancel() {
            mutex.lock()
            cancelled = true
            let current = task
            mutex.unlock()
            current?.cancel()
        }
    }
}
