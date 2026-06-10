import Foundation

public struct Person: Codable, Identifiable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var themeColorHex: String
    public var isSelf: Bool
    public var createdAt: Date

    public init(id: UUID, name: String, themeColorHex: String, isSelf: Bool, createdAt: Date) {
        self.id = id
        self.name = name
        self.themeColorHex = themeColorHex
        self.isSelf = isSelf
        self.createdAt = createdAt
    }
}
