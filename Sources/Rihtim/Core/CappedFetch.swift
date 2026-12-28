import Foundation

/// A download that stops after `limit` bytes and hands over what came so far, so a broken or hostile
/// server can't fill the memory. `done` runs on the session's background queue.
final class CappedFetch: NSObject, URLSessionDataDelegate {
    private let limit: Int
    private let done: (Data?, URLResponse?, Error?) -> Void
    private var data = Data()

    private init(limit: Int, _ done: @escaping (Data?, URLResponse?, Error?) -> Void) {
        self.limit = limit
        self.done = done
    }

    @discardableResult
    static func start(_ request: URLRequest, in session: URLSession, limit: Int = 1_000_000,
                      _ done: @escaping (Data?, URLResponse?, Error?) -> Void) -> URLSessionDataTask {
        let task = session.dataTask(with: request)
        task.delegate = CappedFetch(limit: limit, done)
        task.resume()
        return task
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        data.append(chunk.prefix(limit - data.count))
        if data.count >= limit { dataTask.cancel() }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let error = data.count >= limit ? nil : error   // our own cancel is not a failure
        done(error == nil ? data : nil, task.response, error)
    }
}
