import SwiftUI

/// 「ハイコントラスト」だけの色と形。黒に近い灰色の画面に灰色の枠線、見出しは黄色、選んだ所は水色にする。
/// 真っ黒と原色の組み合わせは目がチラつくので、どの色も落ち着かせてある。色は Windows 版（App.axaml）と同じ。
@MainActor @Observable
final class Contrast {
    static let shared = Contrast()
    static let yellow = Color(hex: 0xE3D08A)
    static let cyan = Color(hex: 0x86C5D1)
    static let panel = Color(hex: 0x17191C)
    static let edge = Color(hex: 0x6D747C)
    static let frame = Color(hex: 0x5D646C)
    static let thin = Color(hex: 0x4B5158)
    static let text = Color(hex: 0xDCDFE3)
    static let soft = Color(hex: 0xA3A9B0)
    /// 水色の面に乗せる文字
    static let ink = Color(hex: 0x14171A)
    static let red = Color(hex: 0xE58A86)
    /// 選んだ所の面
    static let focus = Color(hex: 0x24272B)
    private static let key = "theme"

    /// 設定で選んだテーマ。最初は Mac の設定に合わせる
    var theme = UserDefaults.standard.string(forKey: key).flatMap(AppTheme.init) ?? .system {
        didSet { UserDefaults.standard.set(theme.rawValue, forKey: Self.key) }
    }
    var isOn: Bool { theme == .contrast }

    static func radius(_ value: CGFloat) -> CGFloat { shared.isOn ? 4 : value }
    static var star: Color { shared.isOn ? yellow : .orange }
    static var warning: Color { shared.isOn ? Color(hex: 0xDCAB76) : .orange }
}

extension AppTheme {
    /// nil は、Mac の設定に合わせる
    @MainActor var appearance: NSAppearance? {
        switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark, .contrast: NSAppearance(named: .darkAqua)
        }
    }
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
}

@MainActor
extension View {
    /// パネルや切り替えバーの面と枠。ハイコントラストでは、後ろが透けない面にする
    func face(radius: CGFloat, edge: Double) -> some View {
        let isOn = Contrast.shared.isOn, shape = RoundedRectangle(cornerRadius: Contrast.radius(radius))
        return background(isOn ? AnyShapeStyle(Contrast.panel) : AnyShapeStyle(.regularMaterial), in: shape)
            .overlay { shape.strokeBorder(isOn ? Contrast.edge : .primary.opacity(edge)).allowsHitTesting(false) }
    }

    func title() -> some View {
        foregroundStyle(Contrast.shared.isOn ? AnyShapeStyle(Contrast.yellow) : AnyShapeStyle(.primary))
    }

    /// 一番上の段のボタン。ハイコントラストでは黄色にする
    @ViewBuilder func bandIcon() -> some View {
        if Contrast.shared.isOn { foregroundStyle(Contrast.yellow) } else { self }
    }

    /// 薄い色の面。ハイコントラストでは、枠線だけにする
    func surface(_ fill: some ShapeStyle, radius: CGFloat, edge: Color = Contrast.thin) -> some View {
        let isOn = Contrast.shared.isOn, shape = RoundedRectangle(cornerRadius: Contrast.radius(radius), style: .continuous)
        return background(isOn ? AnyShapeStyle(Contrast.panel) : AnyShapeStyle(fill), in: shape)
            .overlay { if isOn { shape.strokeBorder(edge).allowsHitTesting(false) } }
    }

    /// 一番目立たせるボタン
    @ViewBuilder func prominent() -> some View {
        if Contrast.shared.isOn { buttonStyle(ContrastButton(isFilled: true)) } else { buttonStyle(.borderedProminent) }
    }

    /// パネル全体を、選んだテーマの部品にする
    @ViewBuilder func themed() -> some View {
        if Contrast.shared.isOn {
            foregroundStyle(Contrast.text, Contrast.soft, Contrast.thin).tint(Contrast.yellow).buttonStyle(ContrastButton()).menuStyle(.button).toggleStyle(ContrastSwitch())
                .labeledContentStyle(ContrastRow()).formStyle(ContrastForm())
        } else {
            formStyle(.grouped).toggleStyle(.switch)
        }
    }
}

/// 段を分ける線
struct Band: View {
    var body: some View {
        if Contrast.shared.isOn { Rectangle().fill(Contrast.edge).frame(height: 1) } else { Divider() }
    }
}

/// プルダウン。Mac の部品は枠の形を変えられないので、ハイコントラストの時だけ自前のボタンから出す
struct Choice<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    let label: (Value) -> String

    init(_ title: String, selection: Binding<Value>, options: [Value], label: @escaping (Value) -> String) {
        (self.title, _selection, self.options, self.label) = (title, selection, options, label)
    }

    var body: some View {
        if Contrast.shared.isOn {
            LabeledContent(title) {
                Menu { picker.pickerStyle(.inline).labelsHidden() } label: {
                    HStack(spacing: 6) {
                        Text(label(selection))
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                    }
                }
                .menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(title).accessibilityValue(label(selection))
            }
        } else {
            picker
        }
    }

    private var picker: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        }
    }
}

// MARK: - ハイコントラストの部品

struct ContrastButton: ButtonStyle {
    var isFilled = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isLit = isFilled || configuration.isPressed
        configuration.label
            .lineLimit(1)
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(isLit ? Contrast.ink : configuration.role == .destructive ? Contrast.red : Contrast.text)
            .background(isLit ? Contrast.cyan : Contrast.panel, in: .rect(cornerRadius: 4))
            .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(isLit ? Contrast.cyan : Contrast.thin) }
            .opacity(isEnabled ? 1 : 0.4)
            .contentShape(.rect)
    }
}

/// 枠のあるスイッチ。オンは水色の面に暗いつまみ
private struct ContrastSwitch: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button { withAnimation(.smooth(duration: 0.2)) { configuration.isOn.toggle() } } label: {
            HStack(spacing: 8) {
                configuration.label
                Spacer(minLength: 0)
                Capsule().fill(isOn ? Contrast.cyan : Contrast.panel)
                    .overlay { Capsule().strokeBorder(isOn ? Contrast.cyan : Contrast.frame) }
                    .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(isOn ? Contrast.ink : Contrast.text).padding(4) }
                    .frame(width: 38, height: 20)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "オン" : "オフ")
    }
}

private struct ContrastRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

/// 黄色の見出しの下に、枠のある箱が並ぶ設定
private struct ContrastForm: FormStyle {
    func makeBody(configuration: Configuration) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(sections: configuration.content) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        section.header.fontWeight(.semibold).title().padding(.leading, 12)
                        VStack(spacing: 0) {
                            ForEach(Array(section.content.enumerated()), id: \.element.id) { i, row in
                                if i > 0 { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }
                                row.padding(.vertical, 6).frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 12)
                        .overlay { RoundedRectangle(cornerRadius: 4).strokeBorder(Contrast.frame).allowsHitTesting(false) }
                        section.footer.padding(.leading, 12)
                    }
                }
            }
            .padding(20)
        }
    }
}
