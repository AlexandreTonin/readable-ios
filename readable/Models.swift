import Foundation
import SwiftUI
import UIKit

nonisolated enum SleepPalette: String, CaseIterable, Codable, Identifiable, Sendable {
    case deepRed
    case minimalRed
    case warmAmber

    var id: String { rawValue }

    var label: String {
        switch self {
        case .deepRed:
            return "Vermelho"
        case .minimalRed:
            return "Mínimo"
        case .warmAmber:
            return "Âmbar"
        }
    }

    var rgb: (r: Double, g: Double, b: Double) {
        switch self {
        case .deepRed:
            return (139.0 / 255.0, 26.0 / 255.0, 26.0 / 255.0) // #8B1A1A
        case .minimalRed:
            return (92.0 / 255.0, 15.0 / 255.0, 15.0 / 255.0) // #5C0F0F
        case .warmAmber:
            return (184.0 / 255.0, 107.0 / 255.0, 43.0 / 255.0) // #B86B2B
        }
    }

    var color: Color {
        let components = rgb
        return Color(red: components.r, green: components.g, blue: components.b)
    }

    var uiColor: UIColor {
        let components = rgb
        return UIColor(red: components.r, green: components.g, blue: components.b, alpha: 1.0)
    }

    var coverTintColor: Color {
        switch self {
        case .deepRed:
            return Color(red: 212.0 / 255.0, green: 56.0 / 255.0, blue: 48.0 / 255.0)
        case .minimalRed:
            return Color(red: 164.0 / 255.0, green: 36.0 / 255.0, blue: 32.0 / 255.0)
        case .warmAmber:
            return Color(red: 224.0 / 255.0, green: 142.0 / 255.0, blue: 68.0 / 255.0)
        }
    }
}

nonisolated enum SleepTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case min15 = 15
    case min30 = 30
    case min45 = 45

    var id: Int { rawValue }

    var label: String {
        switch self {
        case .off:
            return "Off"
        case .min15:
            return "15m"
        case .min30:
            return "30m"
        case .min45:
            return "45m"
        }
    }

    var seconds: Int {
        rawValue * 60
    }
}

nonisolated struct BookRecord: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    let fileName: String
    let addedAt: Date
    var coverFileName: String?
    var coverChecked: Bool?
}

nonisolated struct EPUBMetadata: Sendable {
    let title: String
    let coverImageData: Data?
}

nonisolated struct ReadingPosition: Codable, Equatable, Sendable {
    var chapterIndex: Int
    var pageIndex: Int
    var characterOffset: Int

    static let start = ReadingPosition(chapterIndex: 0, pageIndex: 0, characterOffset: 0)
}

nonisolated struct TextRun: Sendable {
    let text: String
    let isBold: Bool
    let isItalic: Bool
}

nonisolated struct TextParagraph: Sendable {
    let runs: [TextRun]
    let isHeading: Bool
}

nonisolated struct EPUBChapter: Sendable {
    let id: String
    let paragraphs: [TextParagraph]
}

nonisolated struct EPUBBook: Sendable {
    let title: String
    let chapters: [EPUBChapter]
}
