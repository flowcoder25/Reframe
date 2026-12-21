import CoreGraphics
import Foundation

struct Screen: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let name: String
    let builtIn: Bool
    let model: String
    let serial: String?
    let frame: CGRect
    let visible: CGRect
}

struct WindowInfo: Codable, Equatable, Sendable {
    let bundleID: String
    let titleKey: String
    let frame: CGRect
}

struct Placement: Codable, Equatable, Sendable {
    let bundleID: String
    let titleKey: String
    let screenID: String
    let relative: CGRect
}

struct Layout: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let date: Date
    let screens: [Screen]
    let windows: [Placement]
}

struct Move: Codable, Equatable, Sendable {
    let index: Int
    let frame: CGRect
}
