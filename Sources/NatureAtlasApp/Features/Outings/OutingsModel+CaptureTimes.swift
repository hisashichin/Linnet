import AppKit
import NatureAtlasCore

/// A shot's time is put right on its original: kept in the library, and written beside a RAW, where Lightroom takes it from
/// for whatever it exports.
extension OutingsModel {
    /// Writes the corrected times that are not beside their RAW files yet: after a correction, and whenever the photos are read,
    /// for a disk that was away or an app that was stopped before. Whether any was written. What is said meanwhile (one taken
    /// back while thousands are being written) is written in the same go.
    @discardableResult
    func writeCaptureTimes(_ person: UUID, in app: AppModel) async -> Bool {
        guard !writesTimes else { return false }
        writesTimes = true; defer { writesTimes = false }
        var wrote = false, left: [OriginalNoteKey: PendingCaptureTime] = [:]
        while let library = try? await app.workspace.library(), let waiting = try? await library.pendingCaptureTimes(personID: person), !waiting.isEmpty, waiting != left {
            let result = await write(waiting, of: person, in: app)
            try? await library.settleCaptureTimes(result.done, personID: person)
            left = waiting.filter { result.done[$0.key] == nil }; if result.written > 0 { wrote = true }
            if result.failed > 0 { PhotoCopyStatus.shared.show(L("\(result.failed) 张 RAW 的拍摄时间未能写入 .xmp 文件，Lightroom 中仍显示修正前的时间。"), stays: true) }
        }
        return wrote
    }
    private func write(_ waiting: [OriginalNoteKey: PendingCaptureTime], of person: UUID, in app: AppModel) async -> (done: [OriginalNoteKey: PendingCaptureTime], written: Int, failed: Int) {
        let root = app.originalsFolder(person), disk = Self.disk
        // Moved in the folder since: looked for among what is known of it now.
        let moved = root == nil ? [] : await cache(root!).photos().filter { waiting[OriginalNoteKey($0)] != nil }
        return await Task.detached(priority: .utility) { () -> (done: [OriginalNoteKey: PendingCaptureTime], written: Int, failed: Int) in
            let places = Dictionary(moved.map { (OriginalNoteKey($0), $0.path) }, uniquingKeysWith: { a, _ in a })
            var done: [OriginalNoteKey: PendingCaptureTime] = [:], written = 0, failed = 0
            for (key, item) in waiting {
                let files = [root?.appendingPathComponent(item.path), places[key].flatMap { root?.appendingPathComponent($0) }, disk.appendingPathComponent(item.path)].compactMap { $0 }
                guard let raw = files.first(where: { FileManager.default.fileExists(atPath: $0.path) }) else { continue }
                do { if try XMPRating.write(captureTime: item.time, offset: item.offset, restores: item.restores, forgetsZone: item.forgetsZone == true, for: raw) { written += 1 }; done[key] = item }
                catch is XMPRatingError { done[key] = item; failed += 1 }
                catch { failed += 1 }
            }
            return (done, written, failed)
        }.value
    }

    /// Lightroom goes on with the times it has read until it is started again.
    static func tellLightroom() { if let lightroomNote { PhotoCopyStatus.shared.show(lightroomNote) } }
    static var lightroomNote: String? {
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier?.lowercased().hasPrefix("com.adobe.lightroom") == true }) else { return nil }
        return L("Lightroom 正在运行，重新启动后将读取修正后的拍摄时间。")
    }

    /// Every original known of a member: those in the originals folder, and in folders chosen for outings.
    func knownOriginals(_ person: UUID, in app: AppModel) async -> [OriginalPhoto] {
        var photos = await chosenPhotos()
        if let root = app.originalsFolder(person) { photos += await cache(root).photos() }
        return photos
    }
}
