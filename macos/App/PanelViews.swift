import AppKit
import SwiftUI

enum PageColor {
    private static let values = [0x5B8FD6, 0x8A78C9, 0x4F9D86, 0xD08A45, 0xC76A84, 0x7B8794]
    static let names = ["青", "紫", "緑", "オレンジ", "ピンク", "グレー"]

    static func ns(_ n: Int) -> NSColor {
        let v = values[min(max(n, 0), values.count - 1)]
        return NSColor(srgbRed: Double(v >> 16) / 255, green: Double(v >> 8 & 255) / 255, blue: Double(v & 255) / 255, alpha: 1)
    }

    /// ハイコントラストでは、同じ系統のまま明るくする
    private static let bright = [0x86B4E0, 0xABA8DD, 0x79C4BA, 0xDCAB76, 0xDE93A3, 0xA3A9B0]

    @MainActor static func color(_ n: Int) -> Color { Contrast.shared.isOn ? Color(hex: bright[min(max(n, 0), bright.count - 1)]) : Color(nsColor: ns(n)) }

    static func dot(_ n: Int) -> NSImage {
        NSImage(size: NSSize(width: 11, height: 11), flipped: false) { r in
            ns(n).setFill()
            NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
            return true
        }
    }
}

private let glide = Motion.glide

/// デスクトップに置く切り替えバー。左右の矢印でページを替え、名前を押すとパネルが出る。ドラッグで好きな場所へ動かせる。
struct SwitchBar: View {
    let model: PagerModel
    let open: () -> Void
    let drag: (_ ended: Bool) -> Void
    let reset: () -> Void

    var body: some View {
        let board = model.board, page = board.page
        HStack(spacing: 0) {
            BarArrow(step: -1, model: model)
            Button(action: open) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 3).fill(PageColor.color(page.color)).frame(width: 10, height: 10)
                    Text(page.name).fontWeight(.semibold).lineLimit(1).frame(maxWidth: 200).fixedSize(horizontal: page.name.count <= 12, vertical: false).transaction { $0.animation = nil }
                    if board.pages.count <= 12 {
                        HStack(spacing: 5) {
                            ForEach(Array(board.pages.enumerated()), id: \.element.id) { n, p in
                                Capsule().fill(n == board.current ? PageColor.color(p.color) : .secondary.opacity(0.45)).frame(width: n == board.current ? 18 : 7, height: 7)
                            }
                        }
                    }
                    Text("\(board.current + 1)／\(board.pages.count)").font(.callout).monospacedDigit().foregroundStyle(.secondary).transaction { $0.animation = nil }
                }
                .padding(.horizontal, 6).frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(page.name)、\(board.pages.count)ページ中\(board.current + 1)ページ目。パネルを開く")
            BarArrow(step: 1, model: model)
        }
        .padding(.horizontal, 4)
        .frame(height: DeskView.barHeight)
        .face(radius: DeskView.barHeight / 2, edge: 0.1)
        .contentShape(.capsule)
        .highPriorityGesture(DragGesture(minimumDistance: 5).onChanged { _ in drag(false) }.onEnded { _ in drag(true) })
        .contextMenu { Button("最初の位置に戻す", action: reset) }
        .fixedSize()
        .animation(glide, value: board.current)
    }
}

private struct BarArrow: View {
    let step: Int
    let model: PagerModel
    @State private var isHovered = false

    var body: some View {
        Button { model.step(step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right").font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 30).background(.primary.opacity(isHovered ? 0.12 : 0), in: .rect(cornerRadius: Contrast.radius(15))).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }.accessibilityLabel(step < 0 ? "前のページ" : "次のページ")
    }
}

/// 画面の端の矢印。アイコンを持ったまま重ねると、少し待ってからページが替わる。
struct ArrowButton: View {
    let model: PagerModel
    let edge: SidePanel
    let step: Int
    @State private var isOver = false
    @State private var isHovered = false

    var body: some View {
        let wide = isOver || isHovered
        Button { model.step(step) } label: {
            Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(Contrast.shared.isOn ? Contrast.yellow : .white)
                .frame(width: wide ? 48 : 34, height: 96)
                .background(Contrast.shared.isOn ? isOver ? Contrast.focus : Contrast.panel : .black.opacity(isOver ? 0.6 : 0.38), in: .rect(cornerRadius: Contrast.radius(12)))
                .overlay { RoundedRectangle(cornerRadius: Contrast.radius(12)).strokeBorder(Contrast.shared.isOn ? isOver ? Contrast.yellow : Contrast.edge : .white.opacity(0.25)) }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .onDrop(of: [.fileURL], delegate: PageDrop(model: model, page: model.board.page.id, isOver: $isOver))
        .task(id: isOver) {
            while isOver, !model.dragging.isEmpty {
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled, isOver, !model.dragging.isEmpty, NSEvent.pressedMouseButtons & 1 != 0 else { return }
                model.step(step)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: step < 0 ? .leading : .trailing)
        .opacity((edge.isOpen || !model.dragging.isEmpty) && model.isPaging ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: edge.isOpen)
        .animation(.easeOut(duration: 0.2), value: !model.dragging.isEmpty)
        .animation(.spring(duration: 0.35, bounce: 0.3), value: wide)
        .accessibilityLabel(step < 0 ? "前のページ" : "次のページ")
    }
}

/// アイコンをドラッグしている間だけ、画面の上に横に並べるページの一覧。落とすとそのページへ移り、重ねて待つとそのページが開く。
struct DragStrip: View {
    let model: PagerModel

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Array(model.board.pages.enumerated()), id: \.element.id) { n, page in
                StripChip(model: model, page: page, index: n)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(Contrast.shared.isOn ? AnyShapeStyle(Contrast.panel) : AnyShapeStyle(.regularMaterial))
        .clipShape(.rect(bottomLeadingRadius: Contrast.radius(12), bottomTrailingRadius: Contrast.radius(12)))
        .overlay { UnevenRoundedRectangle(bottomLeadingRadius: Contrast.radius(12), bottomTrailingRadius: Contrast.radius(12)).strokeBorder(Contrast.shared.isOn ? Contrast.edge : .primary.opacity(0.15)) }
        .offset(y: model.dragging.isEmpty ? -120 : 0)
        .animation(.timingCurve(0.22, 0.9, 0.25, 1, duration: 0.3), value: !model.dragging.isEmpty)
    }
}

private struct StripChip: View {
    let model: PagerModel
    let page: Page
    let index: Int
    @State private var isOver = false

    private var edge: Color {
        guard Contrast.shared.isOn else { return isOver ? PageColor.color(page.color) : .primary.opacity(0.12) }
        return isOver ? Contrast.yellow : index == model.board.current ? Contrast.cyan : Contrast.thin
    }

    var body: some View {
        HStack(spacing: 9) {
            RoundedRectangle(cornerRadius: 3).fill(PageColor.color(page.color)).frame(width: 10, height: 10)
            Text(page.name).fontWeight(.semibold).lineLimit(1)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: 180).frame(height: StripGeometry.chip)
        .background(isOver ? AnyShapeStyle(PageColor.color(page.color).opacity(0.35)) : AnyShapeStyle(.primary.opacity(index == model.board.current ? 0.16 : 0.06)), in: .rect(cornerRadius: Contrast.radius(9)))
        .overlay { RoundedRectangle(cornerRadius: Contrast.radius(9)).strokeBorder(edge, lineWidth: isOver ? 2 : 1) }
        // 少し行き過ぎても落とせるように、画面の一番上まで受け取る
        .frame(maxHeight: .infinity, alignment: .bottom)
        .contentShape(.rect)
        .scaleEffect(isOver ? 1.05 : 1, anchor: .bottom)
        .animation(.spring(duration: 0.3, bounce: 0.25), value: isOver)
        .onDrop(of: [.fileURL], delegate: PageDrop(model: model, page: page.id, isOver: $isOver))
        .task(id: isOver) {
            guard isOver else { return }
            try? await Task.sleep(for: .milliseconds(650))
            if !Task.isCancelled, isOver, !model.dragging.isEmpty, NSEvent.pressedMouseButtons & 1 != 0 { // 手を離した後に、遅れて開かないように
                model.go(to: index) }
        }
    }
}

struct PagesPanel: View {
    let model: PagerModel
    let edge: SidePanel

    var body: some View {
        ZStack {
            switch edge.page {
            case .settings: SettingsView(updater: edge.updater) { edge.show(nil) }.transition(.move(edge: .trailing).combined(with: .opacity))
            case .review: ReviewView(desk: edge.reviews) { if edge.page == .review { edge.show(nil) } }.transition(.move(edge: .trailing).combined(with: .opacity))
            case nil: pages.transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .themed()
        .frame(width: SidePanel.width)
        .clipShape(.rect(cornerRadius: Contrast.radius(14)))
        .face(radius: 14, edge: 0.12)
        .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
        .padding(.vertical, 8).padding(.trailing, 8)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .offset(x: edge.isOpen ? 0 : SidePanel.width + 40)
        .animation(glide, value: edge.isOpen)
    }

    private var pages: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Text("ページ").font(.headline).title()
                Spacer()
                SmallButton("ページを追加", "plus") { withAnimation(glide) { model.addPage() } }.disabled(model.access != .ready)
                if edge.reviews.isAvailable { SmallButton("レビュー", "star.bubble") { edge.show(.review) } }
                SmallButton("設定", "gearshape") { edge.show(.settings) }
                SmallButton("閉じる", "xmark") { edge.close() }
            }
            .bandIcon()
            .padding(.leading, 16).padding(.trailing, 8).frame(height: 50)
            Band()
            UpdateNotice(updater: edge.updater)
            ReviewNotice(desk: edge.reviews) { edge.show(.review) }
            if model.access == .denied { AccessNote(model: model) } else { PageList(model: model) }
            Band()
            footer
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(isOn: Binding { model.board.isOn } set: { model.setOn($0) }) {
                Text("ページ分けを使用").frame(maxWidth: .infinity, alignment: .leading)
            }
            Text("オフにすると、すべてのアイコンを元のデスクトップの状態で表示します").font(.caption).foregroundStyle(.secondary)
            Toggle(isOn: Binding { model.showsBar } set: { model.showsBar = $0 }) {
                Text("デスクトップに切り替えバーを表示").frame(maxWidth: .infinity, alignment: .leading)
            }
            .disabled(!model.board.isOn).padding(.top, 6)
            if model.saveFailed {
                Label("ページの分け方を保存できませんでした", systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(Contrast.warning)
            }
        }
        .controlSize(.small)
        // 矢印やデスクトップを触っている間も、スイッチの色を変えない
        .environment(\.controlActiveState, .key)
        .padding(.horizontal, 16).padding(.vertical, 11)
    }
}

private struct SmallButton: View {
    let title: String, symbol: String, action: () -> Void
    @State private var isHovered = false
    init(_ title: String, _ symbol: String, action: @escaping () -> Void) { self.title = title; self.symbol = symbol; self.action = action }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 30, height: 30)
                .background(.primary.opacity(isHovered ? 0.1 : 0), in: .rect(cornerRadius: Contrast.radius(8))).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }.help(title).accessibilityLabel(title)
    }
}

private struct AccessNote: View {
    let model: PagerModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("デスクトップへのアクセスが許可されていません", systemImage: "lock").fontWeight(.semibold)
            Text("「システム設定」の「プライバシーとセキュリティ」→「ファイルとフォルダ」で、DesktopPagerの「デスクトップフォルダ」をオンにしてください。").foregroundStyle(.secondary)
            HStack {
                Button("設定を開く") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") { NSWorkspace.shared.open(url) }
                }
                Button("再確認") { Task { await model.reload() } }
            }
            Spacer()
        }
        .padding(16).frame(maxHeight: .infinity)
    }
}

private struct PageList: View {
    let model: PagerModel

    var body: some View {
        ScrollView {
            VStack(spacing: 2) {
                ForEach(Array(model.board.pages.enumerated()), id: \.element.id) { n, page in
                    if model.editing == page.id {
                        PageEditor(model: model, page: page).id(page.id)
                    } else {
                        PageRow(model: model, page: page, index: n)
                    }
                }
            }
            .padding(8)
            .animation(glide, value: model.board.pages.map(\.id))
            .animation(glide, value: model.editing)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct PageRow: View {
    static let height: CGFloat = 58
    let model: PagerModel
    let page: Page
    let index: Int
    @State private var isOver = false
    @State private var isHovered = false
    @State private var startIndex: Int?

    var body: some View {
        let isCurrent = model.board.isOn && model.board.current == index
        HStack(spacing: 0) {
            Button { model.go(to: index) } label: {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill").font(.system(size: 28)).foregroundStyle(PageColor.color(page.color).gradient).frame(width: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(page.name).fontWeight(.semibold).lineLimit(1)
                        Text("\(model.count(of: page))個").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8).frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            SmallButton("編集", "pencil") { model.editing = page.id }
            if index == 0 {
                // 最初のページは本物のデスクトップなので、いつも一番上
                Image(systemName: "house").foregroundStyle(.secondary).frame(width: 30, height: 30).help("元のデスクトップ。すべてのアイコンを表示します").accessibilityLabel("元のデスクトップ")
            } else {
            Image(systemName: "line.3.horizontal").foregroundStyle(.secondary).frame(width: 30, height: 30).contentShape(.rect)
                .gesture(reorder)
                .help("ドラッグで並べ替え")
                .accessibilityLabel("\(page.name)の並べ替え")
                .accessibilityAdjustableAction { model.movePage(page.id, to: index + ($0 == .increment ? 1 : -1)) }
            }
        }
        .padding(.trailing, 4)
        .frame(height: Self.height)
        .background(.primary.opacity(isCurrent ? 0.12 : isHovered ? 0.06 : 0), in: .rect(cornerRadius: Contrast.radius(10)))
        .overlay { if isOver || isCurrent && Contrast.shared.isOn { RoundedRectangle(cornerRadius: Contrast.radius(10)).strokeBorder(Contrast.shared.isOn ? isOver ? Contrast.yellow : Contrast.cyan : .accentColor, lineWidth: isOver ? 2 : 1.5) } }
        .opacity(startIndex == nil ? 1 : 0.6)
        .onHover { isHovered = $0 }
        .onDrop(of: [.fileURL], delegate: PageDrop(model: model, page: page.id, isOver: $isOver))
    }

    private var reorder: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                let start = startIndex ?? index
                startIndex = start
                let place = min(max(start + Int((value.translation.height / (Self.height + 2)).rounded()), 0), model.board.pages.count - 1)
                if place != index { model.movePage(page.id, to: place) }
            }
            .onEnded { _ in startIndex = nil }
    }
}

private struct PageEditor: View {
    let model: PagerModel
    let page: Page
    @State private var name = ""
    @State private var color = 0
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("ページの名前", text: $name).textFieldStyle(.roundedBorder).focused($isFocused)
                .onSubmit(save)
                .onExitCommand { model.editing = nil }
            HStack(spacing: 9) {
                ForEach(0..<Board.colors, id: \.self) { n in
                    Button { color = n } label: {
                        Circle().fill(PageColor.color(n)).frame(width: 22, height: 22)
                            .padding(3).overlay { if n == color { Circle().strokeBorder(PageColor.color(n), lineWidth: 2) } }
                    }
                    .buttonStyle(.plain).accessibilityLabel(PageColor.names[n]).accessibilityAddTraits(n == color ? .isSelected : [])
                }
            }
            HStack {
                Button("保存", action: save).prominent()
                Button("キャンセル") { model.editing = nil }
                Spacer()
                if model.board.pages.first?.id != page.id {
                    Button("削除", role: .destructive) { model.removePage(page.id) }.help("中のアイコンは、最初のページに戻ります")
                }
            }
        }
        .padding(12)
        .surface(.primary.opacity(0.06), radius: 10)
        .onAppear { name = page.name; color = page.color; isFocused = true }
    }

    private func save() { model.edit(page.id, name: name, color: color) }
}

/// ページへ落とす所。ファイルは動かさないので、コピーの「＋」は出さない
private struct PageDrop: DropDelegate {
    let model: PagerModel
    let page: UUID
    @Binding var isOver: Bool

    func validateDrop(info: DropInfo) -> Bool { !model.dragging.isEmpty }
    func dropEntered(info: DropInfo) { isOver = true }
    func dropExited(info: DropInfo) { isOver = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        isOver = false
        guard !model.dragging.isEmpty else { return false }
        model.drop(to: page)
        return true
    }
}
