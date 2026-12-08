// Vuelca el árbol de accesibilidad de una app. Uso: swift ax_dump.swift <nombre-de-proceso> [salida.txt] [profundidad]
import ApplicationServices
import AppKit

let args = CommandLine.arguments
guard args.count >= 2 else { print("uso: ax_dump.swift <proceso> [salida] [prof]"); exit(1) }
let maxDepth = args.count > 3 ? Int(args[3]) ?? 40 : 40
guard let app = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName == args[1] || $0.bundleIdentifier == args[1] }) else {
    print("no encontré el proceso \(args[1])"); exit(1)
}
let root = AXUIElementCreateApplication(app.processIdentifier)
// Chromium/WebView2 solo construye el árbol si se le pide
AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
Thread.sleep(forTimeInterval: 1.5)

func attr(_ e: AXUIElement, _ a: String) -> AnyObject? {
    var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
}
var out = ""; var count = 0
func walk(_ e: AXUIElement, _ d: Int) {
    guard d <= maxDepth, count < 20000 else { return }
    count += 1
    var parts: [String] = []
    for k in ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXValue", "AXHelp", "AXIdentifier", "AXDOMIdentifier", "AXSelected"] {
        if let v = attr(e, k) {
            let s = (v as? [Any]).map { "\($0)" } ?? "\(v)"
            if !s.isEmpty { parts.append("\(k.dropFirst(2))=\(s.prefix(160))") }
        }
    }
    if let c = attr(e, "AXDOMClassList") as? [String], !c.isEmpty { parts.append("class=\(c.joined(separator: " "))") }
    out += String(repeating: "  ", count: d) + parts.joined(separator: " | ") + "\n"
    for c in (attr(e, "AXChildren") as? [AXUIElement]) ?? [] { walk(c, d + 1) }
}
walk(root, 0)
let path = args.count > 2 ? args[2] : "ax_\(args[1]).txt"
try? out.write(toFile: path, atomically: true, encoding: .utf8)
print("\(count) nodos -> \(path)")
