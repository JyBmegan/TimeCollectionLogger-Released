import SwiftUI

enum TimelinePalette {
    static func color(for category: String) -> Color {
        switch category {
        case "Research": return Color(red: 0.38, green: 0.50, blue: 0.72)
        case "Exploration": return Color(red: 0.55, green: 0.45, blue: 0.70)
        case "Study": return Color(red: 0.22, green: 0.62, blue: 0.65)
        case "Trivia": return Color(red: 0.62, green: 0.58, blue: 0.52)
        case "Work": return Color(red: 0.56, green: 0.68, blue: 0.54)
        case "Entertainment", "Entertainmen": return Color(red: 0.76, green: 0.58, blue: 0.58)
        case "Web": return Color(red: 0.68, green: 0.64, blue: 0.62)
        case "Offline": return Color(red: 0.58, green: 0.58, blue: 0.58)
        default: return Color(red: 0.72, green: 0.68, blue: 0.72)
        }
    }

    /// Mobile uses the same category RGB values as the desktop widget, while
    /// keeping activity blocks solid against the lighter iOS grid.
    static func blockColor(for category: String) -> Color {
        color(for: category)
    }
}
