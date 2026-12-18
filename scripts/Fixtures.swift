// Standalone copy source for CI. This tool is not part of the installed app.
// Supplying data from outside the measured process models copying from another app.
import AppKit

let token = UUID(uuidString: CommandLine.arguments[1])!.uuidString
for (suffix, type) in [("text", NSPasteboard.PasteboardType.string), ("image", .png)] {
    let scenario = ProcessInfo.processInfo.environment["PA_SCENARIO"] ?? "all"
    if scenario == "text" && suffix != "text" { continue }
    if (scenario == "default" || scenario == "image") && suffix != "image" { continue }
    let board = NSPasteboard(name:.init("PasteAnything.ci." + token + suffix))
    board.clearContents()
    var bytes = Data(repeating:65,count:32*1024*1024)
    if suffix == "image" { bytes.replaceSubrange(0..<8,with:[137,80,78,71,13,10,26,10]) }
    precondition(board.setData(bytes, forType:type))
}
