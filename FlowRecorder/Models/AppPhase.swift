import Foundation

/// Estados de alto nivel de la app.
enum AppPhase: Equatable {
    case idle
    case configuring
    case countdown(Int)
    case recording
    case saved(url: URL)
    case editing
}
