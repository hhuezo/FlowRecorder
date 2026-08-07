import CoreGraphics
import Foundation

struct DisplaySource: Identifiable, Hashable, Sendable {
    let id: CGDirectDisplayID
    let name: String
    let width: Int
    let height: Int

    var subtitle: String {
        "\(width) × \(height)"
    }
}
