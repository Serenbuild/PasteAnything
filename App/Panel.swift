import AppKit
import CoreText

let chinese = Locale.preferredLanguages.first?.hasPrefix("zh") == true
func tr(_ zh: String, _ en: String) -> String { chinese ? zh : en }

final class Canvas: NSView {
    weak var panel: Picker?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let panel else { return }
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat,
                   _ color: NSColor, _ size: CGFloat = 13, bold: Bool = false) {
            guard let ctx = NSGraphicsContext.current?.cgContext else { return }
            let font = NSFont.systemFont(ofSize:size, weight:bold ? .semibold : .regular)
            let attributes: [NSAttributedString.Key:Any] = [.font:font, .foregroundColor:color]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string:text,attributes:attributes))
            let fit: CTLine
            if CTLineGetTypographicBounds(line,nil,nil,nil) > Double(width) {
                let end = CTLineCreateWithAttributedString(NSAttributedString(string:"…",attributes:attributes))
                fit = CTLineCreateTruncatedLine(line,Double(width),.end,end) ?? end
            } else { fit = line }
            ctx.saveGState()
            ctx.clip(to:CGRect(x:x,y:y,width:width,height:20))
            ctx.textMatrix = .identity
            ctx.translateBy(x:x,y:y+ceil(font.ascender))
            ctx.scaleBy(x:1,y:-1)
            ctx.textPosition = .zero
            CTLineDraw(fit,ctx)
            ctx.restoreGState()
        }
        NSColor.windowBackgroundColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 15, yRadius: 15).fill()
        NSColor.separatorColor.setFill()
        NSRect(x: 15, y: 40, width: 306, height: 1).fill()
        NSRect(x: 15, y: 207, width: 306, height: 1).fill()
        label("⌘", 13, 10, 24, .controlAccentColor, 16, bold: true)
        label("esc", 299, 13, 30, .secondaryLabelColor, 11)
        if panel.rows.isEmpty {
            label(panel.search.stringValue.isEmpty ? tr("复制一段文字，它就会出现在这里","Copy some text to start your history") :
                    tr("没有找到匹配项","No matches"), 27, 113, 289, .secondaryLabelColor, 14)
        }
        for (i,row) in panel.rows.enumerated() {
            let y = CGFloat(44 + i*32)
            let selected = i == panel.index
            if selected {
                NSColor.controlAccentColor.withAlphaComponent(0.14).setFill()
                NSBezierPath(roundedRect: NSRect(x: 8, y: y, width: 320, height: 31), xRadius: 8, yRadius: 8).fill()
            }
            label(row.pinned ? "★" : "☆", 14, y+6, 24, row.pinned ? .systemOrange : .secondaryLabelColor, 15)
            label(row.kind == 1 ? "Aa" : row.kind == 2 ? "↗" : "▧", 37, y+9, 24, .secondaryLabelColor, 11)
            label(row.title, 61, y+7, 230, .labelColor, 13, bold: selected)
            label("⌘\(i+1)", 296, y+8, 32, .secondaryLabelColor, 11)
        }
        label(panel.hint, 14, 215, 255, .secondaryLabelColor, 11)
        label("‹    \(panel.offset / 5 + 1)    ›", 264, 214, 71, .controlAccentColor, 13, bold: true)
    }
    override func mouseDown(with event: NSEvent) {
        guard let panel else { return }
        let p = convert(event.locationInWindow, from: nil)
        if p.y > 207 && p.x > 255 { panel.turn(p.x < 296 ? -1 : 1); return }
        guard p.y >= 44 && p.y < 204 else { return }
        let i = Int((p.y - 44) / 32)
        guard panel.rows.indices.contains(i) else { return }
        panel.index = i
        if p.x < 36 { panel.modify(1) } else { panel.pick() }
    }
    override func scrollWheel(with event: NSEvent) {
        guard event.momentumPhase.isEmpty, abs(event.scrollingDeltaY) > 0.5 else { return }
        panel?.scroll(event.scrollingDeltaY)
    }
}

final class Picker: NSPanel, NSTextFieldDelegate {
    override var canBecomeKey: Bool { true }
    let canvas = Canvas(frame: NSRect(x: 0, y: 0, width: 336, height: 238))
    let search = NSTextField(frame: NSRect(x: 37, y: 9, width: 252, height: 24))
    var rows: [Clip] = []
    var index = 0
    var offset = 0
    var more = false
    var hint = ""
    var query: ((String,Int)->Void)?
    var chosen: ((Int64)->Void)?
    var edit: ((Int32,Int64)->Void)?
    var closed: (()->Void)?
    private var lastScroll = 0.0
    private var cleanupScheduled = false
    init() {
        super.init(contentRect: canvas.frame, styleMask: [.borderless,.nonactivatingPanel], backing: .buffered, defer: false)
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        animationBehavior = .none
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        contentView = canvas
        canvas.panel = self
        search.placeholderString = tr("搜索剪贴板","Search clipboard")
        search.font = .systemFont(ofSize: 14)
        search.drawsBackground = false
        search.isBordered = false
        search.focusRingType = .none
        search.delegate = self
        canvas.addSubview(search)
        initialFirstResponder = search
    }
    func show(_ automatic: Bool) {
        hint = automatic ? tr("↩ 粘贴     ☆ 置顶     ⌘⌫ 删除","↩ Paste     ☆ Pin     ⌘⌫ Delete") :
            tr("↩ 复制后按 ⌘V 粘贴   ☆ 置顶   ⌘⌫ 删除","↩ Copy, then ⌘V     ☆ Pin     ⌘⌫ Delete")
        let point = NSEvent.mouseLocation
        if let screen = (NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main)?.visibleFrame {
            let x = min(max(point.x-frame.width/2,screen.minX+6),screen.maxX-frame.width-6)
            let y = max(screen.minY+6,min(point.y-frame.height-9,screen.maxY-frame.height-6))
            setFrameOrigin(NSPoint(x:x,y:y))
        }
        makeKeyAndOrderFront(nil)
        makeFirstResponder(search)
        (search.currentEditor() as? NSTextView)?.allowsUndo = false
        refresh()
    }
    func refresh() { query?(search.stringValue,offset) }
    func displayPage(_ clips:[Clip]) {
        if clips.isEmpty && offset > 0 { offset -= 5; refresh(); return }
        rows = Array(clips.prefix(5))
        more = clips.count > 5
        index = min(index, max(0, rows.count-1))
        canvas.needsDisplay = true
    }
    func dismiss() {
        guard isVisible else { return }
        orderOut(nil)
        search.stringValue = ""
        rows.removeAll()
        offset = 0
        index = 0
        more = false
        closed?()
        if !cleanupScheduled {
            cleanupScheduled = true
            DispatchQueue.main.async { [weak self] in
                self?.cleanupScheduled = false
                if self?.isVisible == false { pa_trim_if_needed() }
            }
        }
    }
    override func resignKey() {
        super.resignKey()
        if isVisible { DispatchQueue.main.async { [weak self] in
            if self?.isKeyWindow == false { self?.dismiss() }
        } }
    }
    func pick() {
        guard rows.indices.contains(index) else { return }
        let id = rows[index].id
        dismiss()
        chosen?(id)
    }
    func modify(_ action: Int32) {
        guard rows.indices.contains(index) else { return }
        edit?(action,rows[index].id)
    }
    func turn(_ step:Int) {
        if step > 0 ? !more : offset == 0 { return }
        offset += step*5
        index = step > 0 ? 0 : 4
        rows.removeAll()
        more = false
        refresh()
    }
    func move(_ step:Int) {
        guard !rows.isEmpty else { return }
        if rows.indices.contains(index+step) { index += step; canvas.needsDisplay = true }
        else { turn(step) }
    }
    func scroll(_ dy:CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        if now-lastScroll > 0.07 { move(dy < 0 ? 1 : -1); lastScroll = now }
    }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .keyDown && event.modifierFlags.contains(.command) {
            if event.keyCode == 51 { modify(2); return }
            if event.charactersIgnoringModifiers == "p" { modify(1); return }
            if let n = Int(event.charactersIgnoringModifiers ?? ""), rows.indices.contains(n-1) {
                index = n-1; pick(); return
            }
        }
        super.sendEvent(event)
    }
    func controlTextDidChange(_ obj:Notification) {
        offset = 0; index = 0; rows.removeAll(); more = false; refresh()
    }
    func control(_ control:NSControl, textView:NSTextView, doCommandBy selector:Selector) -> Bool {
        if textView.hasMarkedText() { return false }
        switch NSStringFromSelector(selector) {
        case "moveUp:": move(-1)
        case "moveDown:": move(1)
        case "insertNewline:": pick()
        case "cancelOperation:": dismiss()
        case "pageDown:","scrollPageDown:": turn(1)
        case "pageUp:","scrollPageUp:": turn(-1)
        default: return false
        }
        return true
    }
}
