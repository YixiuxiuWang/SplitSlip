import Foundation
import SwiftData

@Model
final class PersonRecord {
    @Attribute(.unique) var id: UUID
    var name: String
    var themeColorHex: String
    var isSelf: Bool
    var createdAt: Date

    init(id: UUID = UUID(), name: String, themeColorHex: String, isSelf: Bool, createdAt: Date = .now) {
        self.id = id
        self.name = name
        self.themeColorHex = themeColorHex
        self.isSelf = isSelf
        self.createdAt = createdAt
    }
}
