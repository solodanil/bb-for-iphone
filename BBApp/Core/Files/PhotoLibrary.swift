import Photos
import UIKit

/// Фото с телефона для своей сетки и для четырёх последних снимков над полем ввода.
/// Без доступа приложение открывает системную галерею: ей разрешение не нужно.
@Observable final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    struct Recent: Identifiable {
        let asset: PHAsset
        let image: UIImage
        var id: String { asset.localIdentifier }
    }

    static let shared = PhotoLibrary()
    static let recentCount = 4

    /// Все снимки, новые сверху. Система достаёт их по одному, поэтому размер галереи не важен.
    private(set) var photos: PHFetchResult<PHAsset>?
    /// Миниатюры готовы заранее: по долгому нажатию они вылетают сразу.
    private(set) var recent: [Recent] = []

    @ObservationIgnored private var isWatching = false
    @ObservationIgnored private var loading: Task<Void, Never>?

    static var isAllowed: Bool { isAllowed(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }
    static var isUndecided: Bool { PHPhotoLibrary.authorizationStatus(for: .readWrite) == .notDetermined }

    private static func isAllowed(_ status: PHAuthorizationStatus) -> Bool { status == .authorized || status == .limited }

    /// Спрашивает доступ, если его ещё не спрашивали.
    func open() async -> Bool {
        guard Self.isAllowed(await PHPhotoLibrary.requestAuthorization(for: .readWrite)) else { return false }
        prepare()
        await loading?.value
        return true
    }

    /// Сам вопрос не задаёт.
    func prepare() {
        guard Self.isAllowed, !isWatching else { return }
        isWatching = true
        PHPhotoLibrary.shared().register(self)
        fetch()
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in self.fetch() }
    }

    private func fetch() {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let found = PHAsset.fetchAssets(with: .image, options: options)
        photos = found
        let assets = (0..<min(Self.recentCount, found.count)).map(found.object(at:))
        loading?.cancel()
        loading = Task {
            var ready: [Recent] = []
            for asset in assets {
                var last: UIImage?
                for await image in Self.thumbnails(asset, side: 300) { last = image }
                if Task.isCancelled { return }
                if let last { ready.append(Recent(asset: asset, image: last)) }
            }
            recent = ready
        }
    }

    /// Сначала приходит черновая миниатюра, за ней чёткая.
    nonisolated static func thumbnails(_ asset: PHAsset, side: CGFloat) -> AsyncStream<UIImage> {
        AsyncStream { stream in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = true
            let request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFill, options: options) { image, info in
                if let image { stream.yield(image) }
                if info?[PHImageResultIsDegradedKey] as? Bool != true { stream.finish() }
            }
            stream.onTermination = { reason in
                if case .cancelled = reason { PHImageManager.default().cancelImageRequest(request) }
            }
        }
    }

    /// Снимок целиком, при необходимости из iCloud.
    nonisolated static func data(_ asset: PHAsset) async throws -> Data {
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.version = .current
        options.isNetworkAccessAllowed = true
        return try await withCheckedThrowingContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                if let data { continuation.resume(returning: data) } else { continuation.resume(throwing: AttachmentFiles.Failure.unreadable) }
            }
        }
    }
}

/// Снимок или файл уже виден в поле, но сам ещё готовится.
struct PendingFile: Identifiable {
    /// Станет id вложения, поэтому плитка в поле остаётся той же самой.
    let id: String
    var name = "Фото"
    var isImage = true
    var preview: UIImage?
    let load: () async throws -> Attachment
}
