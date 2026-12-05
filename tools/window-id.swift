// Prints the on-screen windows of an app: "id<TAB>width x height<TAB>title".
// usage: swift tools/window-id.swift <owner name> [pid]
import CoreGraphics
import Foundation

let owner = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Vigie"
let pid = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) : nil
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowOwnerName as String] as? String) == owner && (w[kCGWindowLayer as String] as? Int) == 0 {
    if let pid, (w[kCGWindowOwnerPID as String] as? Int) != pid { continue }
    let b = w[kCGWindowBounds as String] as? [String: Any] ?? [:]
    guard let height = b["Height"] as? Double, height > 60 else { continue }
    print("\(w[kCGWindowNumber as String] ?? 0)\t\(b["Width"] ?? 0) x \(b["Height"] ?? 0)\t\(w[kCGWindowName as String] ?? "")")
}
