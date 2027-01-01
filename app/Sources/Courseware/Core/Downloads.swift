import Foundation
import SwiftUI

// Lecture recordings kept on this Mac.

@MainActor final class Downloads: NSObject, ObservableObject, URLSessionDownloadDelegate {
    @Published var progress: [String: Double] = [:]  // file -> share done, while downloading
    @Published var failed: [String: String] = [:]
    @Published private(set) var tick = 0  // bumped when files appear or go
    private var tasks: [String: URLSessionDownloadTask] = [:] { didSet { Self.active = tasks.count } }
    static private(set) var active = 0
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.default
        c.httpMaximumConnectionsPerHost = 3
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    nonisolated static func has(_ v: Video) -> Bool {
        v.file.map { FileManager.default.fileExists(atPath: Library.file($0).path) } ?? false
    }
    func refresh() { tick += 1 }
    func start(_ v: Video) {
        guard let f = v.file, let u = URL(string: v.url), tasks[f] == nil, !Self.has(v) else { return }
        let t = session.downloadTask(with: u)
        t.taskDescription = f
        tasks[f] = t
        progress[f] = 0
        failed[f] = nil
        t.resume()
    }
    func cancel(_ v: Video) {
        if let f = v.file {
            tasks[f]?.cancel()
            tasks[f] = nil
            progress[f] = nil
        }
    }
    func remove(_ v: Video) {
        if let f = v.file {
            try? FileManager.default.trashItem(at: Library.file(f), resultingItemURL: nil)
            tick += 1
        }
    }

    nonisolated func urlSession(
        _ s: URLSession, downloadTask t: URLSessionDownloadTask, didWriteData: Int64, totalBytesWritten w: Int64,
        totalBytesExpectedToWrite e: Int64
    ) {
        let f = t.taskDescription ?? ""
        MainActor.assumeIsolated {
            let p = e > 0 ? (Double(w) / Double(e) * 100).rounded(.down) / 100 : 0
            if tasks[f] != nil, progress[f] != p { progress[f] = p }
        }
    }
    nonisolated func urlSession(_ s: URLSession, downloadTask t: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        let f = t.taskDescription ?? "", code = (t.response as? HTTPURLResponse)?.statusCode ?? 0
        MainActor.assumeIsolated {
            if code == 200 {
                do {
                    if FileManager.default.fileExists(atPath: Library.file(f).path) {
                        try FileManager.default.removeItem(at: Library.file(f))
                    }
                    try FileManager.default.moveItem(at: tmp, to: Library.file(f))
                } catch { failed[f] = error.localizedDescription }
            } else {
                failed[f] = "The server answered \(code)."
            }
            tasks[f] = nil
            progress[f] = nil
            tick += 1
        }
    }
    nonisolated func urlSession(_ s: URLSession, task t: URLSessionTask, didCompleteWithError e: Error?) {
        guard let e, (e as NSError).code != NSURLErrorCancelled else { return }
        let f = t.taskDescription ?? "", m = e.localizedDescription
        MainActor.assumeIsolated {
            failed[f] = m
            tasks[f] = nil
            progress[f] = nil
        }
    }
}
