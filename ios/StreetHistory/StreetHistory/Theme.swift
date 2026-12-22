import SwiftUI
import UIKit

/// Shared by the app and the widget. Same colours and lettering as streetlore.nyc.
enum Theme {
    static let sign = Color(uiColor: signUI)
    static let asphalt = Color(red: 0x50 / 255, green: 0x56 / 255, blue: 0x5A / 255)
    static let paint = Color(uiColor: paintUI)
    /// Sign green for text and controls, lightened in dark mode so it stays readable.
    static let accent = Color(uiColor: UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0.36, green: 0.80, blue: 0.62, alpha: 1) : signUI })

    static let signUI = UIColor(red: 0, green: 0x69 / 255, blue: 0x4B / 255, alpha: 1)
    static let paintUI = UIColor(red: 1, green: 0xC4 / 255, blue: 0, alpha: 1)

    private static let shortSuffix = [
        "avenue": "Av", "street": "St", "place": "Pl", "road": "Rd", "boulevard": "Blvd", "parkway": "Pkwy",
        "drive": "Dr", "court": "Ct", "lane": "La", "terrace": "Ter", "square": "Sq", "turnpike": "Tpke", "plaza": "Plz",
    ]

    /// "Humboldt Street" becomes ("Humboldt", "St"), the way city signs set it.
    static func signText(_ name: String) -> (main: String, suffix: String?) {
        let words = name.split(separator: " ").map(String.init)
        guard words.count > 1, let last = words.last, let short = shortSuffix[last.lowercased()] else { return (name, nil) }
        return (words.dropLast().joined(separator: " "), short)
    }

    static func uiFont(_ size: CGFloat, _ weight: UIFont.Weight) -> UIFont {
        let traits = [UIFontDescriptor.TraitKey.weight: weight]
        return UIFont(descriptor: UIFontDescriptor(fontAttributes: [.family: "Overpass", .traits: traits]), size: size)
    }
}

extension Font {
    /// Overpass at the system size for a text style, so Dynamic Type still works.
    static func sign(_ style: Font.TextStyle) -> Font {
        let size: CGFloat
        switch style {
        case .largeTitle: size = 34
        case .title: size = 28
        case .title2: size = 22
        case .title3: size = 20
        case .callout: size = 16
        case .subheadline: size = 15
        case .footnote: size = 13
        case .caption: size = 12
        case .caption2: size = 11
        default: size = 17
        }
        let font = Font.custom("Overpass", size: size, relativeTo: style)
        return style == .headline ? font.weight(.semibold) : font
    }

    static func sign(size: CGFloat) -> Font { .custom("Overpass", size: size, relativeTo: .title) }
}

/// A green street sign with the street type set small and high. Long names get a smaller sign.
struct SignPlate: View {
    let name: String
    var size: CGFloat = 34

    var body: some View {
        ViewThatFits(in: .horizontal) {
            plate(size)
            plate(size * 0.8)
            plate(size * 0.64)
            plate(size * 0.5)
        }
        .accessibilityElement()
        .accessibilityLabel(name)
    }

    private func plate(_ size: CGFloat) -> some View {
        let parts = Theme.signText(name)
        let suffix = Text(parts.suffix.map { " \($0)" } ?? "").font(.sign(size: size * 0.5).weight(.heavy)).baselineOffset(size * 0.32)
        return Text("\(Text(parts.main).font(.sign(size: size).weight(.heavy)))\(suffix)")
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.horizontal, size * 0.5)
            .padding(.top, size * 0.34)
            .padding(.bottom, size * 0.2)
            .background(Theme.sign, in: RoundedRectangle(cornerRadius: size * 0.16))
            .overlay(RoundedRectangle(cornerRadius: size * 0.1).stroke(.white, lineWidth: max(1, size * 0.07)).padding(size * 0.12))
    }
}

/// The painted line down the middle of the road.
struct RoadLine: View {
    var body: some View { Theme.paint.frame(height: 6).accessibilityHidden(true) }
}
