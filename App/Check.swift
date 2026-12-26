import AppKit

// Only called by the signed executable's --self-test mode. Never touches the general pasteboard.
func selfTest(menu: () -> Void) {
    func sample(_ phase: String) {
        print("\(phase) current=\(pa_current()) peak=\(pa_peak()) bytes")
        fflush(stdout)
    }
    func require(_ result: Bool, _ label: String) {
        if !result { print("Failed: \(label)"); exit(1) }
    }
    require(Controller.blocked(nil, exclusions: []), "unknown source")
    require(Controller.blocked("test.private", exclusions: ["test.private"]), "excluded source")
    require(!Controller.blocked("test.normal", exclusions: []), "normal source")
    let board = NSPasteboard.withUniqueName()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    let db = Store(url.appendingPathComponent("check.sqlite").path)!
    sample("startup")
    for _ in 0..<5 { autoreleasepool { menu() } }
    sample("menu")
    for i in 0..<1000 {
        autoreleasepool {
            let value = Content()
            value.kind = 1
            value.title = "记录 \(i)"
            value.bytes = Data("Record \(i) 中文".utf8)
            require(db.save(value,limit:1000),"save")
        }
    }
    sample("1000-text")
    autoreleasepool {
        let page = db.list("记录",0)
        require(page.count == 9,"page")
        require(db.read(page[0].id)!.restore(board),"restore text")
        require(board.string(forType:.string) == "Record 999 中文","text contents")
        require(Content.capture(board,png:false) == nil,"self marker")
        board.clearContents()
        board.setString("secret",forType:.string)
        board.setString("",forType:NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
        require(Content.capture(board,png:true) == nil,"concealed")
        board.clearContents()
        let visible = NSPasteboardItem(), privateItem = NSPasteboardItem()
        visible.setString("fixture", forType: .string)
        privateItem.setString("hidden", forType: .string)
        privateItem.setString("1", forType: .init("org.nspasteboard.concealedtype"))
        require(board.writeObjects([visible,privateItem]),"mixed clipboard")
        require(Content.capture(board,png:false) == nil,"mixed items are private")
        board.clearContents()
        board.setString("你好 🌿",forType:.string)
        require(db.save(Content.capture(board,png:false)!,limit:1000),"unicode")
        require(db.list("🌿",0).count == 1,"search")
        board.clearContents()
        board.writeObjects([url.appendingPathComponent("a b") as NSURL,url.appendingPathComponent("你好") as NSURL])
        let files = Content.capture(board,png:false)
        require(files?.kind == 2 && files!.restore(board) && board.pasteboardItems?.count == 2,"file references")
        board.clearContents()
        var png = Data([137,80,78,71,13,10,26,10])
        png.append(Data(repeating:1,count:512*1024-8))
        board.setData(png,forType:.png)
        require(Content.capture(board,png:false) == nil,"skip PNG")
        require(db.save(Content.capture(board,png:true)!,limit:1000),"PNG bytes")
        require(db.read(db.list("PNG",0)[0].id)!.restore(board) && board.data(forType:.png) == png,"PNG round trip")
    }
    board.releaseGlobally()
    sample("clipboard")
    let p = Picker()
    p.query = { q,start in p.displayPage(db.list(q,start)) }
    for i in 0..<100 {
        autoreleasepool {
            p.show(false)
            p.displayIfNeeded()
            p.turn(1)
            p.displayIfNeeded()
            p.search.stringValue = "中文"
            p.refresh()
            p.displayIfNeeded()
            if i == 0 { sample("panel") }
            p.dismiss()
            // Let AppKit finish deferred window work between bursts of interactions.
            if i % 10 == 9 { RunLoop.current.run(until:Date(timeIntervalSinceNow:0.02)) }
            if i == 9 || i == 49 { sample("after-\(i+1)-opens") }
        }
    }
    p.query = nil
    sample("after-100-opens")
    if let name = ProcessInfo.processInfo.environment["PA_TEST_TOKEN"], let token = UUID(uuidString:name) {
        let scenario = ProcessInfo.processInfo.environment["PA_SCENARIO"] ?? "all"
        for suffix in ["image","text"] where scenario == "all" || scenario == suffix || (scenario == "default" && suffix == "image") {
            autoreleasepool {
                let external = NSPasteboard(name:.init("PasteAnything.ci." + token.uuidString + suffix))
                require(external.types?.contains(suffix == "image" ? .png : .string) == true,"fixture type")
                require(Content.capture(external,png:false) == nil,"oversize rejected")
                if suffix == "image" {
                    sample("32MiB-image-default")
                    if scenario != "default" {
                        require(Content.capture(external,png:true) == nil,"oversize PNG rejected")
                    }
                }
                if scenario != "default" {
                    require(Content().load(external,type: suffix == "image" ? .png : .string) == -1,"size guard")
                }
                external.releaseGlobally()
            }
            sample("32MiB-" + suffix + "-" + scenario)
            autoreleasepool {
                let small = NSPasteboard.withUniqueName()
                small.setString("back to normal",forType:.string)
                require(Content.capture(small,png:false)?.title == "back to normal","recovery")
                small.releaseGlobally()
            }
            RunLoop.current.run(until:Date(timeIntervalSinceNow:0.15))
            sample("post-copy-" + scenario)
        }
    }
    try? FileManager.default.removeItem(at:url)
    require(pa_current() > 0 && pa_peak() > 0,"footprint measurement")
    print(pa_peak() <= 20_000_000 ? "Within 20 MB for this run" : "OVER 20 MB — development build only")
    exit(pa_peak() <= 20_000_000 ? 0 : 2)
}

// Exercise the same recorder window using synthetic local events, without reading the clipboard.
func checkShortcut() {
    func check(_ value: Bool, _ step: String) {
        if !value { print("Failed: " + step); exit(1) }
    }
    let suite = "PasteAnything.test." + UUID().uuidString
    let prefs = UserDefaults(suiteName:suite)!
    for i in 0...2 {
        prefs.set(i,forKey:"key")
        check(Shortcut.read(prefs) == Shortcut.presets[i],"legacy preset")
    }
    let binding = ShortcutBinding(prefs) { $0.code != 123 }
    binding.start()
    let original = binding.current
    let panel = ShortcutPanel()
    panel.accept = { binding.apply($0) }
    func send(_ code:UInt16,_ flags:NSEvent.ModifierFlags,_ text:String) {
        let event = NSEvent.keyEvent(with:.keyDown,location:.zero,modifierFlags:flags,
            timestamp:0,windowNumber:panel.windowNumber,context:nil,characters:text,
            charactersIgnoringModifiers:text,isARepeat:false,keyCode:code)!
        panel.sendEvent(event)
    }
    panel.show(original)
    send(11,[],"b")
    send(36,[],"\r")
    check(panel.isVisible && binding.current == original,"reject unmodified typing")
    send(9,.command,"v")
    send(36,[],"\r")
    check(panel.isVisible && binding.current == original,"protect paste")
    send(123,.option,"←")
    send(36,[],"\r")
    check(panel.isVisible && binding.current == original && Shortcut.read(prefs) == original,"conflict rollback")
    send(11,[.control,.shift,.capsLock],"B")
    send(36,[],"\r")
    let custom = Shortcut(code:11,flags:[.control,.shift],name:"B")
    check(!panel.isVisible && binding.current == custom && Shortcut.read(prefs) == custom,"capture and persist")
    panel.show(binding.current)
    send(122,.function,"F1")
    send(53,[],"")
    check(Shortcut.read(prefs) == custom && !panel.isVisible,"escape")
    panel.show(binding.current)
    send(122,.function,"F1")
    send(36,[],"\r")
    check(Shortcut.read(prefs).label == "F1","function key")
    check(binding.apply(Shortcut.presets[0]) && Shortcut.read(prefs).label == "⌃⌥V","reset")
    prefs.removePersistentDomain(forName:suite)
    let flags = UInt32(Shortcut.mask.rawValue)
    // The host may reserve individual combinations. Require two distinct successful
    // bindings, a rejected duplicate, and re-registration of the released first key.
    var keys = [UInt16]()
    for code: UInt16 in [11,45,46,38,37,40,32,34,31,35] {
        if pa_hotkey(code,flags,{}) != 0 { keys.append(code) }
        if keys.count == 2 { break }
    }
    check(keys.count == 2,"register and replace two available native shortcuts")
    check(pa_hotkey(keys[1],flags,{}) == 0,"reject duplicate exclusive registration")
    check(pa_hotkey(keys[0],flags,{}) != 0,"reuse released native shortcut")
    print("Passed shortcut checks: presets, protected keys, conflict, capture, persistence, Esc, F1, reset, native registration")
    exit(0)
}
