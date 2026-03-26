import Foundation
import UniformTypeIdentifiers
import CoreTransferable

struct TabDragData: Codable, Transferable, Sendable {
    let tabID: UUID
    let sourcePaneID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .json)
    }
}
