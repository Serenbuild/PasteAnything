import AppKit

struct Shortcut: Equatable {
    typealias Flags = NSEvent.ModifierFlags
    let code: UInt16
    let flags: Flags
    let name: String
    static let mask: Flags = [.control, .option, .shift, .command]
    static let presets = [
        Shortcut(code:9, flags:[.control,.option], name:"V"),
        Shortcut(code:9, flags:[.shift,.command], name:"V"),
        Shortcut(code:9, flags:[.control,.command], name:"V")
    ]
    static let functionKeys: [UInt16] = [122,120,99,118,96,97,98,100,101,109,103,111,105,107,113,106,64,79,80,90]
    static let special: [UInt16:String] = [
        36:"↩",48:"⇥",49:"Space",51:"⌫",65:"Num .",67:"Num *",69:"Num +",71:"Clear",
        75:"Num /",76:"Num ↩",78:"Num −",81:"Num =",114:"Help",115:"Home",116:"PgUp",
        117:"⌦",119:"End",121:"PgDn",123:"←",124:"→",125:"↓",126:"↑"
    ]
    static func ==(a: Shortcut, b: Shortcut) -> Bool { a.code == b.code && a.flags == b.flags }
    static func symbols(_ flags: Flags) -> String {
        (flags.contains(.control) ? "⌃" : "") + (flags.contains(.option) ? "⌥" : "") +
        (flags.contains(.shift) ? "⇧" : "") + (flags.contains(.command) ? "⌘" : "")
    }
    var label: String { Self.symbols(flags) + name }
    var valid: Bool {
        guard code < 128, code != 53, !(54...63).contains(code),
              !name.isEmpty, name.count <= 12, flags.isSubset(of: Self.mask) else { return false }
        if Self.functionKeys.contains(code) { return true }
        // Avoid taking over ordinary typing, copy, cut, paste or quit across apps.
        if flags == .command && [7,8,9,12].contains(code) { return false }
        return !flags.intersection([.command,.control,.option]).isEmpty
    }
    static func read(_ defaults: UserDefaults) -> Shortcut {
        if let saved = defaults.dictionary(forKey:"openShortcut"),
           let code = saved["keyCode"] as? Int, let k = UInt16(exactly:code),
           let bits = saved["modifiers"] as? Int, bits >= 0,
           let name = saved["name"] as? String {
            let key = Shortcut(code:k,flags:Flags(rawValue:UInt(bits)),name:name)
            if key.valid { return key }
        }
        let legacy = defaults.integer(forKey:"key")
        return presets[presets.indices.contains(legacy) ? legacy : 0]
    }
    static func recorded(_ event: NSEvent) -> Shortcut? {
        let code = event.keyCode
        let flags = event.modifierFlags.intersection(mask)
        let name: String
        if let i = functionKeys.firstIndex(of:code) { name = "F\(i+1)" }
        else if let special = Self.special[code] { name = special }
        else {
            guard let raw = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers,
                  raw.count == 1, !raw.unicodeScalars.contains(where:{CharacterSet.controlCharacters.contains($0)}) else { return nil }
            name = (event.modifierFlags.contains(.numericPad) ? "Num " : "") + raw.uppercased()
        }
        let value = Shortcut(code:code,flags:flags,name:name)
        return value.valid ? value : nil
    }
}

// A failed replacement leaves the active binding and the stored preference untouched.
final class ShortcutBinding {
    let preferences: UserDefaults
    private(set) var current: Shortcut
    private(set) var available = false
    private let install: (Shortcut) -> Bool

    init(_ preferences: UserDefaults, install: @escaping (Shortcut) -> Bool) {
        self.preferences = preferences
        self.install = install
        current = Shortcut.read(preferences)
    }
    func start() { available = install(current) }
    func apply(_ key: Shortcut) -> Bool {
        guard key.valid else { return false }
        if available && key == current { return true }
        guard install(key) else { return false }
        current = key
        available = true
        preferences.set(["keyCode":Int(key.code),"modifiers":Int(key.flags.rawValue),"name":key.name],
                        forKey:"openShortcut")
        return true
    }
}

// Key events stay local to this key window. No event tap or global keyboard monitor.
final class ShortcutPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    private let prompt = NSTextField(labelWithString:"")
    private let face = NSTextField(labelWithString:"")
    private let hint = NSTextField(labelWithString:"")
    private let submit = NSButton()
    private var candidate: Shortcut?
    var accept: ((Shortcut) -> Bool)?
    var finished: (() -> Void)?

    init() {
        super.init(contentRect:NSRect(x:0,y:0,width:370,height:166),
                   styleMask:[.titled,.closable,.nonactivatingPanel],backing:.buffered,defer:false)
        title = tr("自定义唤起快捷键","Customize Shortcut")
        isReleasedWhenClosed = false
        level = .floating
        hidesOnDeactivate = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        for (label,y,h,size) in [(prompt,127,21,13),(face,77,41,25),(hint,51,20,12)] {
            label.frame = NSRect(x:8,y:CGFloat(y),width:354,height:CGFloat(h))
            label.alignment = .center
            label.font = .systemFont(ofSize:CGFloat(size),weight:label === face ? .semibold : .regular)
            contentView?.addSubview(label)
        }
        let cancel = NSButton(title:tr("取消","Cancel"),target:self,action:#selector(cancelRecording))
        let reset = NSButton(title:tr("恢复默认","Use Default"),target:self,action:#selector(resetKey))
        submit.title = tr("保存","Save")
        submit.target = self
        submit.action = #selector(saveKey)
        submit.keyEquivalent = "\r"
        for (button,x,w) in [(reset,12,120),(cancel,171,90),(submit,264,92)] {
            button.bezelStyle = .rounded
            button.frame = NSRect(x:CGFloat(x),y:10,width:CGFloat(w),height:32)
            contentView?.addSubview(button)
        }
    }
    func show(_ key: Shortcut, conflict: Bool = false) {
        prompt.stringValue = tr("直接按下新组合键，回车保存","Press a shortcut, then Return to save")
        candidate = nil
        face.stringValue = key.label
        submit.isEnabled = false
        if conflict { showConflict() }
        else { message(tr("按 Esc 取消，或使用 F1–F20","Esc cancels. Function keys F1–F20 also work.")) }
        center()
        makeKeyAndOrderFront(nil)
    }
    private func message(_ text:String, error:Bool = false) {
        hint.stringValue = text
        hint.textColor = error ? .systemRed : .secondaryLabelColor
    }
    private func showConflict() {
        message(tr("快捷键不可用，请换一个组合","Shortcut unavailable. Try another combination."),error:true)
    }
    func preview(_ key:Shortcut) {
        candidate = key
        face.stringValue = key.label
        submit.isEnabled = true
        message(tr("按回车保存，按 Esc 取消","Return saves. Esc cancels."))
    }
    @objc private func resetKey() { preview(Shortcut.presets[0]) }
    @objc private func cancelRecording() { close() }
    @objc private func saveKey() {
        guard let key = candidate else { return }
        if accept?(key) == true { close() } else { showConflict() }
    }
    override func sendEvent(_ event:NSEvent) {
        if event.type == .flagsChanged {
            let flags = event.modifierFlags.intersection(Shortcut.mask)
            if !flags.isEmpty { face.stringValue = Shortcut.symbols(flags) + " …" }
            else if let key = candidate { face.stringValue = key.label }
            else { face.stringValue = tr("按下组合键","Press shortcut") }
            return
        }
        guard event.type == .keyDown else { super.sendEvent(event); return }
        guard !event.isARepeat else { return }
        if event.keyCode == 53 { close(); return }
        if [36,76].contains(event.keyCode) && event.modifierFlags.intersection(Shortcut.mask).isEmpty {
            saveKey(); return
        }
        if let key = Shortcut.recorded(event) { preview(key) }
        else {
            candidate = nil
            submit.isEnabled = false
            face.stringValue = tr("请重新录入","Try again")
            message(tr("请加 ⌃、⌥ 或 ⌘，避开复制、粘贴等常用键","Use ⌃, ⌥ or ⌘. Avoid copy, paste and quit."),error:true)
        }
    }
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            if let self, !self.isKeyWindow && self.isVisible { self.close() }
        }
    }
    override func close() {
        super.close()
        finished?()
    }
}
