import AppKit

/// デスクトップでのキー操作。Finder と同じ組み合わせにする。
extension DeskView {
    override var acceptsFirstResponder: Bool { model.isShowing }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let keys = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard window?.isKeyWindow == true, model.isShowing, editing == nil, keys.contains(.command), let key = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let urls = chosenURLs
        switch (key, keys) {
        case ("a", [.command]): selected = Set(model.items(of: model.board.page).map(\.name))
        case ("a", [.command, .option]): selected = []
        case ("c", [.command]) where !urls.isEmpty: FileWork.copyNames(urls)
        case ("v", [.command]): FileWork.paste(into: model.folder.url, moves: false)
        case ("v", [.command, .option]): FileWork.paste(into: model.folder.url, moves: true)
        case ("d", [.command]) where !urls.isEmpty: FileWork.duplicate(urls)
        case ("i", [.command]): FileWork.info(urls.isEmpty ? [model.folder.url] : urls)
        case ("o", [.command]), ("\u{F701}", [.command]): urls.forEach { NSWorkspace.shared.open($0) }
        case ("y", [.command]) where !urls.isEmpty: Preview.shared.open(urls)
        case ("r", [.command]) where !urls.isEmpty: NSWorkspace.shared.activateFileViewerSelecting(urls)
        case ("a", [.command, .control]) where !urls.isEmpty: FileWork.aliases(urls)
        case ("\u{7F}", [.command]) where !urls.isEmpty && !selected.contains(where: { $0.hasPrefix("/") }): FileWork.trash(urls)
        case ("e", [.command]): for url in urls where selected.contains(url.path(percentEncoded: false)) { FileWork.eject(url) }
        case ("n", [.command]): NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser)
        case ("n", [.command, .shift]): newFolder(at: nil)
        case ("z", [.command]): FileWork.undo()
        case ("z", [.command, .shift]): FileWork.redo()
        case ("c", [.command, .option]) where !urls.isEmpty: FileWork.copyPaths(urls)
        case ("n", [.command, .control]) where urls.count > 1: gather()
        // デスクトップを選んでいる時に、アプリを終了したり隠したりしない
        case ("q", _), ("w", _), ("h", _), ("m", _): NSSound.beep()
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }

    override func keyDown(with event: NSEvent) {
        guard model.isShowing, editing == nil else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 36, 76: if selected.count == 1, let name = selected.first { rename(name) } else { NSSound.beep() }
        case 49: if !chosenURLs.isEmpty { Preview.shared.open(chosenURLs) }
        case 53: selected = []
        case 123...126: step(event.keyCode, extends: event.modifierFlags.contains(.shift))
        case 48: next(event.modifierFlags.contains(.shift) ? -1 : 1)
        default:
            guard event.modifierFlags.isDisjoint(with: [.command, .control]), let text = event.characters, text.unicodeScalars.allSatisfy({ $0.value > 32 && !(0xF700...0xF8FF).contains($0.value) }) else { return super.keyDown(with: event) }
            find(text, at: event.timestamp)
        }
    }

    var chosenURLs: [URL] { selected.sorted { $0.localizedStandardCompare($1) == .orderedAscending }.compactMap(model.url) }

    private var byName: [String] {
        model.items(of: model.board.page).map(\.name).sorted { (model.entries[$0]?.label ?? $0).localizedStandardCompare(model.entries[$1]?.label ?? $1) == .orderedAscending }
    }

    private func step(_ key: UInt16, extends: Bool) {
        let places = model.grid(for: model.board.page).places(of: model.items(of: model.board.page))
        guard let from = anchor.flatMap({ places[$0] }), selected.contains(anchor ?? "") else {
            if let first = places.min(by: { ($0.value.column, $0.value.row) < ($1.value.column, $1.value.row) }) { selected = [first.key]; anchor = first.key }
            return
        }
        // 列は右から数えるので、左へ行くほど増える
        let found = places.compactMap { name, c -> (String, Int)? in
            let (along, aside) = switch key {
            case 123: (c.column - from.column, c.row - from.row)
            case 124: (from.column - c.column, c.row - from.row)
            case 125: (c.row - from.row, c.column - from.column)
            default: (from.row - c.row, c.column - from.column)
            }
            return along > 0 && abs(aside) <= along ? (name, along * 10 + abs(aside) * 25) : nil
        }.min { $0.1 < $1.1 }
        guard let found else { return }
        selected = extends ? selected.union([found.0]) : [found.0]
        anchor = found.0
    }

    private func next(_ by: Int) {
        let names = byName
        guard !names.isEmpty else { return }
        let at = anchor.flatMap { names.firstIndex(of: $0) }.map { ($0 + by + names.count) % names.count } ?? 0
        selected = [names[at]]
        anchor = names[at]
    }

    /// 名前の先頭の文字を打って選ぶ
    private func find(_ text: String, at time: TimeInterval) {
        typed = (time - typed.time < 1 ? typed.text + text : text, time)
        guard let name = byName.first(where: { (model.entries[$0]?.label ?? $0).range(of: typed.text, options: [.anchored, .caseInsensitive, .widthInsensitive]) != nil }) else { return }
        selected = [name]
        anchor = name
    }

    // MARK: サービスメニュー

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        // iPhone で撮った写真や、スキャンした書類を受け取れる
        // 送る側の種類も一緒に聞かれることがあるので、受け取る側だけで答える
        if let returnType, NSImage.imageTypes.contains(returnType.rawValue) || returnType == .pdf {
            wasAsked = true
            return importTo == nil ? nil : self
        }
        return (sendType == .fileURL || sendType == .init("NSFilenamesPboardType")) && returnType == nil && !chosenURLs.isEmpty ? self : super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    @objc func readSelection(from pboard: NSPasteboard) -> Bool { FileWork.save(pboard, in: importTo ?? model.folder.url) }

    @objc func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        pboard.clearContents()
        return pboard.writeObjects(chosenURLs as [NSURL])
    }
}
