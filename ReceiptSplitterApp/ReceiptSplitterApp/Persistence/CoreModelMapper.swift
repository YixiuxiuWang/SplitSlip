import Foundation
import ReceiptSplitterCore

enum CoreModelMapper {
    static func person(from record: PersonRecord) -> Person {
        Person(id: record.id, name: record.name, themeColorHex: record.themeColorHex, isSelf: record.isSelf, createdAt: record.createdAt)
    }
}
