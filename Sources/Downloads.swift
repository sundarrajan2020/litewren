import SwiftUI
import WebKit
import Combine

@MainActor final class DownloadItem: ObservableObject, Identifiable {
    let name: String, file: URL
    @Published var progress = 0.0
    @Published var received: Int64 = 0
    @Published var total: Int64 = 0
    let date = Date.now
    @Published var done = false
    @Published var failure: String?
    fileprivate var download: WKDownload?
    fileprivate var watcher: AnyCancellable?
    init(file: URL) { self.file = file; name = file.lastPathComponent }
    func cancel() { download?.cancel { _ in }; failure = "Cancelled"; download = nil }
}

/// Owns downloads, so they carry on after the tab that started them closes.
@MainActor final class Downloads: NSObject, ObservableObject, WKDownloadDelegate {
    @Published private(set) var items: [DownloadItem] = []
    var folder = URL.downloadsDirectory
    var say: (String) -> Void = { _ in }

    func add(_ item: DownloadItem) { items.insert(item, at: 0) }
    func remove(_ item: DownloadItem) { items.removeAll { $0 === item } }
    func clear() { items.removeAll { $0.done || $0.failure != nil } }
    private func item(_ d: WKDownload) -> DownloadItem? { items.first { $0.download === d } }

    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename: String, completionHandler: @escaping @MainActor (URL?) -> Void) {
        // No folders, and no leading dots, which would hide the file.
        let clean = suggestedFilename.replacingOccurrences(of: "/", with: "-").drop { $0 == "." }
        let name = (clean.isEmpty ? "download" : String(clean)) as NSString
        var target = folder.appending(path: name as String)
        var n = 2
        while FileManager.default.fileExists(atPath: target.path) || items.contains(where: { $0.file == target && !$0.done && $0.failure == nil }) {
            let ext = name.pathExtension
            target = folder.appending(path: "\(name.deletingPathExtension) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        let item = DownloadItem(file: target)
        item.download = d
        item.watcher = d.progress.publisher(for: \.fractionCompleted).receive(on: DispatchQueue.main).sink { [weak item, weak d] in
            item?.progress = $0
            item?.received = d?.progress.completedUnitCount ?? 0
            item?.total = d?.progress.totalUnitCount ?? 0
        }
        add(item)
        say("Downloading \(item.name)")
        completionHandler(target)
    }

    func downloadDidFinish(_ d: WKDownload) {
        guard let i = item(d) else { return }
        i.done = true; i.progress = 1
        i.total = ((try? FileManager.default.attributesOfItem(atPath: i.file.path))?[.size] as? Int64) ?? i.received
        i.download = nil; i.watcher = nil
        say("Saved \(i.name)")
    }

    func download(_ d: WKDownload, didFailWithError e: Error, resumeData: Data?) {
        guard let i = item(d) else { return }
        i.failure = e.localizedDescription; i.download = nil; i.watcher = nil
        say("Download failed: \(i.name)")
    }
}
