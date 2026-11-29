import AddictBridge
import AppKit
import SwiftUI

nonisolated enum LookupPalette {
    static let background = adaptive(light: 0xf7f2e8, dark: 0x1a1d1b)
    static let surface = adaptive(light: 0xfffdf8, dark: 0x232725)
    static let line = adaptive(light: 0xe3dbca, dark: 0x383d39)
    static let foreground = adaptive(light: 0x1f2420, dark: 0xede6d8)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
                green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255,
                alpha: 1
            )
        })
    }
}

struct LookupResultView: View {
    var article: Article?

    var body: some View {
        ScrollView {
            if let article {
                VStack(alignment: .leading, spacing: 12) {
                    if let headword = article.headword {
                        Text(headword).font(.system(size: 28, weight: .semibold, design: .serif))
                    }
                    if let message = article.message {
                        Text(message)
                    }
                    if !article.definitions.isEmpty {
                        Text(article.definitionsLabel).font(.system(size: 11, weight: .semibold))
                        ForEach(article.definitions.indices, id: \.self) { index in
                            Text(article.definitions[index])
                        }
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(LookupPalette.foreground)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 14)
                .padding(.horizontal, 16)
                .background(LookupPalette.surface, in: RoundedRectangle(cornerRadius: 10))
                .overlay {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(LookupPalette.line)
                }
            }
        }
    }
}
