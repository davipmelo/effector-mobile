import Foundation
import Photos

/// Access to the Photos library: reading a photo's original data by its identifier (so the
/// Gallery can reopen it) and adding exports.
enum PhotoLibrary {
    enum LibraryError: LocalizedError {
        case noAccess, missing, unreadable, cannotSave

        var errorDescription: String? {
            switch self {
            case .noAccess: "Effector can't see this photo. To reopen photos from your history, allow Full Access to Photos in Settings."
            case .missing: "This photo is no longer in your library."
            case .unreadable: "This photo could not be opened."
            case .cannotSave: "Effector can't add photos to your library. Allow it in Settings › Apps › Effector › Photos."
            }
        }
    }

    static var readStatus: PHAuthorizationStatus { PHPhotoLibrary.authorizationStatus(for: .readWrite) }

    /// Asks for read access (once). Full access is what lets the Gallery reopen any photo.
    static func requestRead() async -> PHAuthorizationStatus {
        let s = readStatus
        guard s == .notDetermined else { return s }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// The photo's data as the Photos app shows it (edits made in Photos included), from iCloud
    /// if needed.
    static func data(for assetId: String) async throws -> Data {
        guard readStatus == .authorized || readStatus == .limited else { throw LibraryError.noAccess }
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [assetId], options: nil).firstObject else {
            // with limited access, "not found" usually means "not shared with Effector"
            throw readStatus == .limited ? LibraryError.noAccess : LibraryError.missing
        }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.version = .current
        options.deliveryMode = .highQualityFormat
        return try await withCheckedThrowingContinuation { cont in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, info in
                if let data { cont.resume(returning: data) }
                else { cont.resume(throwing: (info?[PHImageErrorKey] as? Error) ?? LibraryError.unreadable) }
            }
        }
    }

    /// Identifiers (of these) that still exist. Only meaningful with full access.
    static func existing(_ ids: [String]) -> Set<String> {
        var out = Set<String>()
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in out.insert(a.localIdentifier) }
        return out
    }

    /// When each photo was taken (as the Photos app has it), for the ones Effector can see.
    static func creationDates(_ ids: [String]) -> [String: Date] {
        guard readStatus == .authorized || readStatus == .limited, !ids.isEmpty else { return [:] }
        var out: [String: Date] = [:]
        PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in
            if let d = a.creationDate { out[a.localIdentifier] = d }
        }
        return out
    }

    static func save(jpeg: Data) async throws {
        var status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined { status = await PHPhotoLibrary.requestAuthorization(for: .addOnly) }
        guard status == .authorized || status == .limited else { throw LibraryError.cannotSave }
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with: .photo, data: jpeg, options: nil)
        }
    }
}
