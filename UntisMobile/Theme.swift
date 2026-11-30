import SwiftUI
import UIKit

// MARK: - Resource-backed palette

enum UntisPalette {
    static let brand = Color(hex: "#FF6033")
    static let navy = Color(hex: "#26396A")
    static let surface = adaptive(light: "#FFFFFF", dark: "#1C1C1E")
    static let timetableBackground = adaptive(light: "#F5F5F5", dark: "#000000")
    static let timegridBackground = adaptive(light: "#FFFFFF", dark: "#1C1C1E")
    static let title = adaptive(light: "#414D55", dark: "#F3F5F7")
    static let subtitle = adaptive(light: "#67747E", dark: "#8A96A1")
    static let text = adaptive(light: "#8A96A1", dark: "#BFC8CF")
    static let navigationTint = adaptive(light: "#8A96A1", dark: "#67747E")
    static let navigationSubtitle = adaptive(light: "#919DA6", dark: "#67747E")
    /// Day numbers and weekday letters: white in dark mode; only today uses `brand`.
    static let dateText = adaptive(light: "#414D55", dark: "#FFFFFF")
    /// Selected / pressed tab items: white in dark mode (not orange), like the Untis app.
    static let tabTint = adaptive(light: "#26396A", dark: "#FFFFFF")
    static let separator = adaptive(light: "#DCDFE5", dark: "#414D55")
    static let gridLine = adaptive(light: "#E7E9EC", dark: "#303438")

    // Untis dark-mode lesson cards are slate, not pastel subject-colour fills.
    // Subject colours remain as the narrow leading accent.
    static let lessonBackground = adaptive(light: "#EEF1F3", dark: "#62707E")
    static let lessonBorder = adaptive(light: "#D3D9DE", dark: "#56636F")
    static let lessonBar = adaptive(light: "#8A96A1", dark: "#B7C1CA")
    static let tabBarBackground = adaptive(light: "#F2F2F7", dark: "#323C46")
    static let lessonTitle = adaptive(light: "#414D55", dark: "#FFFFFF")
    static let lessonSubtitle = adaptive(light: "#687680", dark: "#FFFFFF")

    static let cancelledBackground = adaptive(light: "#FFF3F3", dark: "#81002E")
    static let cancelledBorder = adaptive(light: "#DF0047", dark: "#F03164")
    static let cancelledText = adaptive(light: "#7A1831", dark: "#FFE5EC")
    static let changeBackground = adaptive(light: "#E4FFF3", dark: "#005741")
    static let changeBorder = adaptive(light: "#00926D", dark: "#21C0A0")
    static let examBackground = adaptive(light: "#FFF7D9", dark: "#6C2B0B")
    static let examBorder = adaptive(light: "#9F532D", dark: "#FFB728")

    /// The red current-time line and its dot.
    static let nowLine = Color(hex: "#F2382F")
    /// Background of the small "⋮" and "i" badges on lesson cards.
    static let badgeBackground = adaptive(light: "#1F2A33", dark: "#000000")
    /// Fill of the badge glyphs, as hard-coded in the Untis drawables.
    static let badgeGlyph = Color(hex: "#8A96A1")
    /// `untis_ui_navigation_title`: header titles such as "08B" and "Profile".
    static let navigationTitle = adaptive(light: "#67747E", dark: "#919DA6")

    private static func adaptive(light: String, dark: String) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(hexString: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }
}

extension LessonStatus {
    /// Border / accent colour used for this status in the grid and the detail screen.
    var accent: Color {
        switch self {
        case .normal: return UntisPalette.brand
        case .cancelled: return UntisPalette.cancelledBorder
        case .roomChange, .substitution: return UntisPalette.changeBorder
        case .exam: return UntisPalette.examBorder
        }
    }

    var fill: Color {
        switch self {
        case .normal: return UntisPalette.lessonBackground
        case .cancelled: return UntisPalette.cancelledBackground
        case .roomChange, .substitution: return UntisPalette.changeBackground
        case .exam: return UntisPalette.examBackground
        }
    }
}

// MARK: - Subject colours on lesson cards

enum SubjectColour {
    /// True for "#RRGGBB" / "#AARRGGBB" (the "#" is optional).
    static func isValid(_ hex: String) -> Bool {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        return (digits.count == 6 || digits.count == 8) && digits.allSatisfy(\.isHexDigit)
    }

    /// Accent bar colour: the subject's hue made strong enough to read as a colour on the card.
    /// Near-grey colours keep the neutral Untis bar.
    static func bar(_ hex: String) -> Color {
        guard isValid(hex) else { return UntisPalette.lessonBar }
        let base = UIColor(hexString: hex)
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 1
        guard base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha),
              saturation >= 0.08 else { return UntisPalette.lessonBar }

        let strong = min(1, max(0.55, saturation * 4))
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            return UIColor(hue: hue, saturation: strong, brightness: dark ? 0.92 : 0.74, alpha: 1)
        })
    }

    /// Card background: the (pastel) subject colour in light mode. Dark mode keeps the Untis slate
    /// card so the white text stays readable.
    static func fill(_ hex: String) -> Color {
        guard isValid(hex) else { return UntisPalette.lessonBackground }
        let light = UIColor(hexString: hex)
        // Dark text (#414D55) needs a light background for 4.5:1 contrast; strong colours keep the neutral card.
        guard relativeLuminance(light) >= 0.5 else { return UntisPalette.lessonBackground }
        return Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(hexString: "#62707E") : light
        })
    }

    private static func relativeLuminance(_ color: UIColor) -> CGFloat {
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        func linear(_ value: CGFloat) -> CGFloat {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}

// MARK: - Colour helpers

extension Color {
    init(hex: String) {
        self.init(uiColor: UIColor(hexString: hex))
    }

    func darker(by amount: CGFloat) -> Color {
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return Color(red: max(0, red - amount), green: max(0, green - amount), blue: max(0, blue - amount), opacity: alpha)
    }
}

extension UIColor {
    convenience init(hexString: String) {
        let cleaned = hexString.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var value: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&value)

        let red: CGFloat
        let green: CGFloat
        let blue: CGFloat
        let alpha: CGFloat

        if cleaned.count == 8 {
            alpha = CGFloat((value >> 24) & 0xFF) / 255
            red = CGFloat((value >> 16) & 0xFF) / 255
            green = CGFloat((value >> 8) & 0xFF) / 255
            blue = CGFloat(value & 0xFF) / 255
        } else {
            alpha = 1
            red = CGFloat((value >> 16) & 0xFF) / 255
            green = CGFloat((value >> 8) & 0xFF) / 255
            blue = CGFloat(value & 0xFF) / 255
        }
        self.init(red: red, green: green, blue: blue, alpha: alpha)
    }
}

// MARK: - Icons (bundled Untis artwork, with an SF Symbol fallback if an image is missing)

struct UntisIcon: View {
    let asset: String
    let symbol: String
    var template: Bool = true

    var body: some View {
        if UIImage(named: asset) != nil {
            Image(asset)
                .resizable()
                .renderingMode(template ? Image.TemplateRenderingMode.template : Image.TemplateRenderingMode.original)
                .scaledToFit()
        } else {
            Image(systemName: symbol)
                .resizable()
                .scaledToFit()
        }
    }
}

// MARK: - Liquid Glass with a material fallback for iOS 16–25 (navigation chrome only)

struct UntisLiquidGlassCapsule: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    Capsule().stroke(Color.white.opacity(0.16), lineWidth: 0.8)
                }
                .shadow(color: Color.black.opacity(0.22), radius: 13, x: 0, y: 5)
        }
    }
}

// MARK: - Cached date formatters

enum UntisFormat {
    static let weekdayShort = make("EEE")
    static let monthShort = make("MMM")
    static let dayMonth = make("d MMM")
    static let fullDate = make("EEEE, d MMMM yyyy")
    static let detailDate = make("EEE | dd.MM.yy")

    /// "09:40" → "9:40", the way Untis writes times on the detail page.
    static func shortClock(_ clock: String) -> String {
        clock.hasPrefix("0") && clock.count == 5 ? String(clock.dropFirst()) : clock
    }

    private static func make(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = format
        return formatter
    }
}


// MARK: - Menu / list label with an official Untis icon

struct UntisLabel: View {
    let title: String
    let icon: String

    init(_ title: String, icon: String) {
        self.title = title
        self.icon = icon
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(icon)
        }
    }
}


extension View {
    /// Keeps a sheet opaque (no system glass) where the OS allows it.
    @ViewBuilder
    func opaqueSheetBackground(_ color: Color) -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(color)
        } else {
            self
        }
    }
}


// MARK: - Calendar tab icon that shows today's day number

@MainActor
enum TabIcon {
    private static var cache: [Int: UIImage] = [:]

    /// The official calendar outline with the day of the month drawn inside (e.g. 9, 28).
    static func timetable(day: Int) -> UIImage? {
        if let cached = cache[day] { return cached }

        let content = ZStack {
            Image("untis_ic_timetable")
                .renderingMode(.template)
                .resizable()
                .frame(width: 28, height: 28)
            Text("\(day)")
                .font(.system(size: day >= 10 ? 10 : 11, weight: .bold))
                .offset(y: 4.5)
        }
        .frame(width: 28, height: 28)
        .foregroundStyle(Color.black)

        let renderer = ImageRenderer(content: content)
        renderer.scale = UIScreen.main.scale
        guard let image = renderer.uiImage else { return nil }
        let template = image.withRenderingMode(.alwaysTemplate)
        cache[day] = template
        return template
    }
}
