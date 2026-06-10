import UIKit

enum PhotoImportSource: String, CaseIterable, Sendable {
    case camera
    case photoLibrary
}

protocol PhotoImportServicing {
    func image(from source: PhotoImportSource) async throws -> UIImage?
}

struct DeferredPhotoImportService: PhotoImportServicing {
    func image(from source: PhotoImportSource) async throws -> UIImage? {
        nil
    }
}
