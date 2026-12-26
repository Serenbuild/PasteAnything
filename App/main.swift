import AppKit
import ApplicationServices
import ServiceManagement

private let defaults = UserDefaults.standard
private let app = NSApplication.shared
private let testing = CommandLine.arguments.contains("--self-test")

private let controller = Controller()

private func hotkey() { if !testing { controller.toggle() } }

final class Controller: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var status: NSStatusItem!
    private let menu = NSMenu()
    private var picker: Picker?
    private let worker = DispatchQueue(label: "app.serenbuild.PasteAnything.storage", qos: .userInitiated)
    private var store: Store!
    private var tick: Timer?
    private var change = 0
    private var busy = false
    private var generation = 0
    private var pending: DispatchWorkItem?
    private var recorder: ShortcutPanel?
    private let binding = ShortcutBinding(defaults) { key in
        pa_hotkey(key.code,UInt32(key.flags.rawValue),hotkey) != 0
    }
    private var previous: NSRunningApplication?
    private var lastApp: String?
    private var paused = false
    private var fault = false
    private var confirmUntil = Date.distantPast
    private var limit: Int { [50,200,1000].contains(defaults.integer(forKey:"limit")) ? defaults.integer(forKey:"limit") : 200 }
    private var auto: Bool { defaults.bool(forKey:"auto") && AXIsProcessTrusted() }
    private var excluded: [String] { defaults.stringArray(forKey:"excluded") ?? [] }

    func applicationDidFinishLaunching(_ n: Notification) {
        if CommandLine.arguments.contains("--check-shortcut") { checkShortcut(); return }
        if testing {
            status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
            menu.delegate = self
            status.menu = menu
            binding.start()
            updateIcon()
            selfTest {
                self.menuNeedsUpdate(self.menu)
                self.menu.update()
            }
            return
        }
        do {
            let dir = try FileManager.default.url(for:.applicationSupportDirectory,in:.userDomainMask,
                appropriateFor:nil,create:true).appendingPathComponent("PasteAnything",isDirectory:true)
            try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
            let info = try dir.resourceValues(forKeys:[.isSymbolicLinkKey,.isDirectoryKey])
            guard info.isDirectory == true, info.isSymbolicLink != true else { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.setAttributes([.posixPermissions:0o700],ofItemAtPath:dir.path)
            store = Store(dir.appendingPathComponent("history.sqlite").path)
        } catch { store = nil }
        guard store != nil else {
            let alert = NSAlert()
            alert.messageText = tr("无法打开本机剪贴板历史，请检查磁盘和访问权限。","Cannot open local history. Check disk space and permissions.")
            alert.runModal(); app.terminate(nil); return
        }
        status = NSStatusBar.system.statusItem(withLength:NSStatusItem.variableLength)
        menu.delegate = self
        status.menu = menu
        binding.start()
        updateIcon()
        change = NSPasteboard.general.changeCount
        lastApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        tick = Timer.scheduledTimer(withTimeInterval:0.45,repeats:true) { [weak self] _ in
            autoreleasepool { self?.poll() }
        }
        tick?.tolerance = 0.08
    }
    private func updateIcon() {
        let icon = NSImage(size:NSSize(width:18,height:18))
        icon.lockFocus()
        NSColor.black.setStroke()
        let outline = NSBezierPath(roundedRect:NSRect(x:3,y:1.5,width:12,height:14),xRadius:2.5,yRadius:2.5)
        outline.lineWidth = 1.5
        outline.stroke()
        NSColor.black.setFill()
        NSBezierPath(roundedRect:NSRect(x:6,y:14,width:6,height:3),xRadius:1,yRadius:1).fill()
        if fault {
            NSRect(x:8,y:7,width:2,height:5).fill()
            NSRect(x:8,y:4,width:2,height:2).fill()
        } else if paused {
            for x in [6,10] { NSRect(x:CGFloat(x),y:5,width:2,height:6).fill() }
        } else {
            NSRect(x:5.5,y:9,width:7,height:1.5).fill()
            NSRect(x:5.5,y:5.5,width:5,height:1.5).fill()
        }
        icon.unlockFocus()
        icon.isTemplate = true
        status.button?.image = icon
        status.button?.setAccessibilityLabel("PasteAnything")
        status.button?.toolTip = "PasteAnything  " + (binding.available ? binding.current.label : tr("快捷键冲突","Shortcut in use"))
    }
    static func blocked(_ id: String?, exclusions: [String]) -> Bool {
        guard let id else { return true }
        return exclusions.contains(id) || ["com.apple.Passwords","com.1password.1password","com.bitwarden.desktop"].contains(id)
    }
    private func switchSource(_ next: String?) {
        if Self.blocked(lastApp, exclusions: excluded) || Self.blocked(next, exclusions: excluded)
            || defaults.bool(forKey:"strictSwitch") {
            change = NSPasteboard.general.changeCount
        }
        lastApp = next
    }
    @objc private func activated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        switchSource(app?.bundleIdentifier)
    }
    private func poll() {
        guard !paused, !busy else { return }
        let board = NSPasteboard.general
        let source = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        if source != lastApp { switchSource(source) }
        let now = board.changeCount
        guard now != change else { return }
        change = now
        guard !Self.blocked(source, exclusions: excluded),
              let value = Content.capture(board,png:defaults.bool(forKey:"png")),
              board.changeCount == now,
              source == NSWorkspace.shared.frontmostApplication?.bundleIdentifier else { return }
        let count = limit
        busy = true
        worker.async {
            let ok = self.store.save(value,limit:count)
            DispatchQueue.main.async {
                self.busy = false
                if self.fault == ok { self.fault = !ok; self.updateIcon() }
                if self.picker?.isVisible == true { self.picker?.refresh() }
            }
        }
    }
    private func recordShortcut(conflict: Bool = false) {
        picker?.dismiss()
        let panel = recorder ?? ShortcutPanel()
        recorder = panel
        panel.accept = { [weak self] key in
            guard let self, self.binding.apply(key) else { return false }
            self.updateIcon()
            return true
        }
        panel.finished = { [weak self] in self?.recorder = nil }
        panel.show(binding.current, conflict:conflict)
    }
    func toggle() {
        if let recorder { recorder.preview(binding.current); return }
        if picker?.isVisible == true { picker?.dismiss(); return }
        poll()
        previous = NSWorkspace.shared.frontmostApplication
        let p = picker ?? Picker()
        picker = p
        p.query = { [weak self] q,offset in self?.fetch(q,offset) }
        p.closed = { [weak self] in
            self?.generation += 1
            self?.pending?.cancel()
            self?.pending = nil
        }
        p.chosen = { [weak self] id in self?.restore(id) }
        p.edit = { [weak self] action,id in self?.edit(action,id) }
        p.show(auto)
    }
    private func fetch(_ q: String,_ offset: Int) {
        generation += 1
        let token = generation
        pending?.cancel()
        let job = DispatchWorkItem { [weak self] in
            guard let self, self.generation == token else { return }
            self.pending = nil
            self.worker.async {
                let clips = self.store.list(String(decoding:q.utf8.prefix(1024),as:UTF8.self),offset)
                DispatchQueue.main.async {
                    if self.generation == token { self.picker?.displayPage(clips) }
                }
            }
        }
        pending = job
        DispatchQueue.main.asyncAfter(deadline:.now() + (q.isEmpty ? 0 : 0.06),execute:job)
    }
    private func edit(_ action: Int32, _ id: Int64) {
        let count = limit
        worker.async {
            let ok = self.store.edit(action,id,limit:count)
            DispatchQueue.main.async {
                if !ok { NSSound.beep() }
                if self.picker?.isVisible == true { self.picker?.refresh() }
            }
        }
    }
    private func restore(_ id: Int64) {
        let target = previous?.processIdentifier
        let initial = NSPasteboard.general.changeCount
        worker.async {
            let value = self.store.read(id)
            DispatchQueue.main.async {
                let board = NSPasteboard.general
                guard board.changeCount == initial, let value, value.restore(board) else { NSSound.beep(); return }
                self.change = board.changeCount
                let own = self.change
                guard self.auto, let target else { return }
                DispatchQueue.main.asyncAfter(deadline:.now()+0.13) {
                    guard board.changeCount == own, self.picker?.isVisible != true,
                          NSWorkspace.shared.frontmostApplication?.processIdentifier == target,
                          let down = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:true),
                          let up = CGEvent(keyboardEventSource:nil,virtualKey:9,keyDown:false) else { return }
                    down.flags = .maskCommand; up.flags = .maskCommand
                    down.post(tap:.cghidEventTap); up.post(tap:.cghidEventTap)
                }
            }
        }
    }
    private func item(_ menu:NSMenu, _ title:String, _ tag:Int, _ check:Bool = false) {
        let entry = menu.addItem(withTitle:title,action:#selector(performMenu(_:)),keyEquivalent:"")
        entry.tag = tag
        entry.target = self
        entry.state = check ? .on : .off
    }
    private func sub(_ name:String) -> NSMenu {
        let m = NSMenu(title:name)
        let e = menu.addItem(withTitle:name,action:nil,keyEquivalent:"")
        e.submenu = m
        return m
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        item(menu,tr("打开历史记录","Open History")+"     "+(binding.available ? binding.current.label : tr("快捷键冲突","Shortcut unavailable")),1)
        item(menu,paused ? tr("继续记录","Resume") : tr("暂停记录","Pause"),2)
        menu.addItem(.separator())
        let keys = sub(tr("唤起快捷键","Shortcut"))
        item(keys,tr("自定义…","Customize…") + "     " + binding.current.label,13)
        keys.addItem(.separator())
        for (i,k) in Shortcut.presets.enumerated() {
            let suffix = i == 0 ? tr("  （默认）","  (Default)") : ""
            item(keys,k.label + suffix,10+i,binding.available && binding.current == k)
        }
        let sizes = sub(tr("保留历史","History Limit"))
        for n in [50,200,1000] { item(sizes,tr("最近 \(n) 条","Last \(n) items"),n,limit == n) }
        item(menu,tr("选中后自动粘贴","Paste on Selection"),3,auto)
        item(menu,tr("记录小图（仅 PNG ≤ 512 KiB）","Save small PNGs (≤ 512 KiB)"),4,defaults.bool(forKey:"png"))
        item(menu,tr("登录时启动","Launch at Login"),5,SMAppService.mainApp.status == .enabled)
        item(menu,tr("切换应用时跳过未记录的复制","Skip pending copies on app switch"),14,defaults.bool(forKey:"strictSwitch"))
        let privacy = sub(tr("忽略应用","Excluded Apps"))
        if let front = NSWorkspace.shared.frontmostApplication, let id = front.bundleIdentifier,
           !excluded.contains(id) {
            item(privacy,tr("忽略当前应用 · ","Exclude Current App · ")+(front.localizedName ?? id),6)
            privacy.items.last?.representedObject = id
        }
        for id in excluded {
            item(privacy,id,7,true)
            privacy.items.last?.representedObject = id
        }
        if privacy.items.isEmpty { privacy.addItem(withTitle:tr("暂无应用","No apps"),action:nil,keyEquivalent:"") }
        menu.addItem(.separator())
        item(menu,confirmUntil > Date() ? tr("再次点击确认清除","Click Again to Confirm") : tr("清除未置顶记录…","Clear Unpinned History…"),8)
        let stats = sub(tr("关于 PasteAnything","About PasteAnything"))
        let current = Double(pa_current())/1e6, high = Double(pa_peak())/1e6
        for s in ["PasteAnything  0.2.0",tr("当前内存 ","Current ")+String(format:"%.2f MB",current),
                  tr("启动以来峰值 ","Lifetime peak ")+String(format:"%.2f MB",high),
                  tr("本机存储  ·  ⌘P 置顶  ·  ⌘⌫ 删除","Local only  ·  ⌘P Pin  ·  ⌘⌫ Delete")] {
            stats.addItem(withTitle:s,action:nil,keyEquivalent:"")
        }
        item(menu,tr("退出 PasteAnything","Quit PasteAnything"),9)
    }
    @objc private func performMenu(_ sender:NSMenuItem) {
        switch sender.tag {
        case 1: DispatchQueue.main.async { self.toggle() }
        case 2: paused.toggle(); change = NSPasteboard.general.changeCount; updateIcon()
        case 3:
            if auto { defaults.set(false,forKey:"auto") }
            else {
                defaults.set(true,forKey:"auto")
                let options = ["AXTrustedCheckOptionPrompt":true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
        case 4: defaults.set(!defaults.bool(forKey:"png"),forKey:"png")
        case 5:
            do {
                if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
                else { try SMAppService.mainApp.register() }
            } catch { SMAppService.openSystemSettingsLoginItems() }
        case 6,7:
            guard let id = sender.representedObject as? String else { return }
            defaults.set(sender.tag == 6 ? excluded+[id] : excluded.filter{$0 != id},forKey:"excluded")
        case 8:
            if confirmUntil > Date() { edit(3,0); confirmUntil = .distantPast }
            else { confirmUntil = Date().addingTimeInterval(10); DispatchQueue.main.async { self.status.button?.performClick(nil) } }
        case 9: app.terminate(nil)
        case 10...12:
            if binding.apply(Shortcut.presets[sender.tag-10]) { updateIcon() }
            else { DispatchQueue.main.async { self.recordShortcut(conflict:true) } }
        case 13:
            DispatchQueue.main.async { self.recordShortcut() }
        case 14:
            defaults.set(!defaults.bool(forKey:"strictSwitch"),forKey:"strictSwitch")
            change = NSPasteboard.general.changeCount
        case 50,200,1000: defaults.set(sender.tag,forKey:"limit"); edit(4,Int64(sender.tag))
        default: break
        }
    }
    func applicationWillTerminate(_ notification:Notification) {
        tick?.invalidate()
        worker.sync { self.store = nil }
    }
}

umask(0o077)
app.setActivationPolicy(.accessory)
app.delegate = controller
app.run()
