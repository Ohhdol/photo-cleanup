import AppKit
import ImageIO
import Photos
import PhotoCore

enum Access { case notAsked, denied, limited, allowed }

extension PhotoSource {
    func preview(_ id: String) async -> CGImage? { nil }
    func names(_ ids: [String]) async -> [String: String] { [:] }
}

/// Where photos come from. Only `PhotoKitSource` touches the real library.
protocol PhotoSource: Sendable {
    var folder: URL { get }                     // where the app keeps its own files for this source
    func access(ask: Bool) async -> Access
    func photos() async -> [Photo]
    func image(_ id: String, side: Int) async -> CGImage?
    /// The preview already on this Mac, without going online. Nil if there is none that is large enough to judge.
    func preview(_ id: String) async -> CGImage?
    /// Original file names. Slow to look up, so only asked for photos that need them.
    func names(_ ids: [String]) async -> [String: String]
    /// Favourite state now. Photos that no longer exist are missing from the answer.
    func current(_ ids: [String]) async -> [String: Bool]
    /// Returns false when the person pressed cancel in the macOS question.
    func delete(_ ids: [String]) async throws -> Bool
}

struct PhotoKitSource: PhotoSource {
    var folder: URL { URL.applicationSupportDirectory.appending(path: "PhotoCleanup") }

    func access(ask: Bool) async -> Access {
        var s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if s == .notDetermined, ask { s = await PHPhotoLibrary.requestAuthorization(for: .readWrite) }
        switch s {
        case .authorized: return .allowed
        case .limited: return .limited
        case .notDetermined: return .notAsked
        default: return .denied
        }
    }

    func photos() async -> [Photo] {
        var albums: [String: [String]] = [:]
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { c, _, _ in
            let title = c.localizedTitle ?? ""
            PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in albums[a.localIdentifier, default: []].append(title) }
        }
        let o = PHFetchOptions()
        o.includeAssetSourceTypes = [.typeUserLibrary]
        var out: [Photo] = []
        PHAsset.fetchAssets(with: .image, options: o).enumerateObjects { a, _, _ in
            autoreleasepool {
                out.append(Photo(id: a.localIdentifier, date: a.creationDate?.timeIntervalSince1970 ?? 0, width: a.pixelWidth, height: a.pixelHeight,
                                 favourite: a.isFavorite, edited: a.hasAdjustments,
                                 screenshot: a.mediaSubtypes.contains(.photoScreenshot), lat: a.location?.coordinate.latitude, lon: a.location?.coordinate.longitude,
                                 albums: albums[a.localIdentifier] ?? [], modified: a.modificationDate?.timeIntervalSince1970 ?? 0))
            }
        }
        return out
    }

    func names(_ ids: [String]) async -> [String: String] {
        var r: [String: String] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in
            autoreleasepool { r[a.localIdentifier] = PHAssetResource.assetResources(for: a).first?.originalFilename }
        }
        return r
    }

    func image(_ id: String, side: Int) async -> CGImage? { await request(id, CGSize(width: side, height: side), .aspectFit, online: true) }

    /// Photos keeps a small copy of every picture, 360 points on the short side.
    func preview(_ id: String) async -> CGImage? {
        guard let im = await request(id, CGSize(width: 360, height: 360), .aspectFill, online: false), min(im.width, im.height) >= 300 else { return nil }
        return im
    }

    private func request(_ id: String, _ size: CGSize, _ mode: PHImageContentMode, online: Bool) async -> CGImage? {
        guard let a = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return nil }
        let o = PHImageRequestOptions()
        o.deliveryMode = .highQualityFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = online
        let box = Pending()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { k in
                box.start(k)
                let r = PHImageManager.default().requestImage(for: a, targetSize: size, contentMode: mode, options: o) { im, _ in
                    box.finish(im?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                }
                box.onStop { PHImageManager.default().cancelImageRequest(r) }
                // An iCloud download that hangs must not stop the whole analysis.
                DispatchQueue.global().asyncAfter(deadline: .now() + 45) { box.stop() }
            }
        } onCancel: { box.stop() }
    }

    func current(_ ids: [String]) async -> [String: Bool] {
        var r: [String: Bool] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in r[a.localIdentifier] = a.isFavorite }
        return r
    }

    func delete(_ ids: [String]) async throws -> Bool {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil))
            }
            return true
        } catch let e as PHPhotosError where e.code == .userCancelled { return false }
    }
}

/// Answers one image request exactly once, whichever of result, timeout or cancel comes first.
private final class Pending: @unchecked Sendable {
    private let lock = NSLock()
    private var k: CheckedContinuation<CGImage?, Never>?
    private var cancel: (@Sendable () -> Void)?
    private var stopped = false
    func start(_ c: CheckedContinuation<CGImage?, Never>) {
        lock.lock(); let s = stopped; if !s { k = c }; lock.unlock()
        if s { c.resume(returning: nil) }
    }
    func onStop(_ f: @escaping @Sendable () -> Void) { lock.withLock { if k != nil { cancel = f } } }
    func finish(_ im: CGImage?) {
        lock.lock(); let c = k; k = nil; cancel = nil; lock.unlock()
        c?.resume(returning: im)
    }
    func stop() {
        lock.lock(); stopped = true; let c = k, f = cancel; k = nil; cancel = nil; lock.unlock()
        if c != nil { f?(); c?.resume(returning: nil) }
    }
}

/// A folder of test pictures with an optional photos.json. Used for trying the app without the real library.
struct FolderSource: PhotoSource {
    let pictures: URL
    let folder: URL
    init(_ dir: URL) { pictures = dir; folder = dir.appending(path: "app-data") }

    func access(ask: Bool) async -> Access { .allowed }
    func photos() async -> [Photo] {
        guard let d = try? Data(contentsOf: pictures.appending(path: "photos.json")), let p = try? JSONDecoder().decode([Photo].self, from: d) else { return [] }
        return p.filter { FileManager.default.fileExists(atPath: file($0.id).path) }
    }
    private func file(_ id: String) -> URL { pictures.appending(path: id + ".jpg") }
    func image(_ id: String, side: Int) async -> CGImage? {
        CGImageSourceCreateWithURL(file(id) as CFURL, nil).flatMap {
            CGImageSourceCreateThumbnailAtIndex($0, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side,
                                                        kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary)
        }
    }
    func current(_ ids: [String]) async -> [String: Bool] {
        let all = Dictionary(uniqueKeysWithValues: await photos().map { ($0.id, $0.favourite) })
        return Dictionary(uniqueKeysWithValues: ids.compactMap { i in all[i].map { (i, $0) } })
    }
    func delete(_ ids: [String]) async throws -> Bool {
        let bin = pictures.appending(path: "deleted")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        for i in ids { try FileManager.default.moveItem(at: file(i), to: bin.appending(path: i + ".jpg")) }
        return true
    }
}
