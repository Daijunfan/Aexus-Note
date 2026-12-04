import Foundation

extension AexusCanvasDSL {
    static func escapeXMLAttribute(_ raw: String) -> String {
        guard raw.utf8.contains(where: { $0 == 0x26 || $0 == 0x22 || $0 == 0x3C || $0 == 0x3E }) else {
            return raw
        }
        return DrawioLabelSanitizer.escapeXMLAttribute(raw)
    }

    static func escapeHTMLText(_ raw: String) -> String {
        guard raw.utf8.contains(where: { $0 == 0x26 || $0 == 0x3C || $0 == 0x3E }) else {
            return raw
        }
        return DrawioLabelSanitizer.escapeHTMLText(raw)
    }
}
