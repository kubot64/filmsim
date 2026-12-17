import Foundation

/// Decides what an imported .cube was made for, so users do not have to pick it (and cannot
/// pick it wrong). A .cube has no field for its input log, but real files name it: Fujifilm's
/// "FLog2_to_PROVIA_...", Sony's "SLog3SGamut3.CineToLC-709...", or a TITLE / comment line.
/// Only the file name, TITLE and comment lines are read. Anything unclear or not supported is
/// refused rather than guessed: a LUT read with the wrong log shows wrong colours with no error.
public enum LUTInputDetection {
    public enum UnsupportedReason: Equatable, Sendable {
        case fLog2C
        case bothFLog2AndSLog3
        case ambiguousSLog3Gamut
        case fLog1
        case otherLog(String)
        case unknown
    }

    public enum Result: Equatable, Sendable {
        case supported(LUTInput)
        case unsupported(UnsupportedReason)
    }

    public static func detect(fileName: String, cubeText: String) -> Result {
        let text = ([fileName] + headerLines(of: cubeText)).joined(separator: "\n")
        func has(_ pattern: String) -> Bool {
            text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        // Separators seen in real names: "F-Log2", "FLog2", "F_Log2", "F Log2", "S-Gamut3.Cine".
        let sep = "[-_ .]?"
        let fLog2C = has("f\(sep)log\(sep)2\(sep)c(?![a-z])")
        let fLog2 = has("f\(sep)log\(sep)2(?![0-9])")
        let fLog1 = has("f\(sep)log(?!\(sep)[0-9])")
        let sLog3 = has("s\(sep)log\(sep)3(?![0-9])")
        let sGamut3Cine = has("s\(sep)gamut\(sep)3\(sep)cine")
        let sGamut3 = has("s\(sep)gamut\(sep)3(?!\(sep)cine)(?![0-9])")

        if fLog2C { return .unsupported(.fLog2C) }
        if fLog2 && sLog3 { return .unsupported(.bothFLog2AndSLog3) }
        if fLog2 { return .supported(.fLog2) }
        if sLog3 {
            if sGamut3Cine && !sGamut3 { return .supported(.sLog3SGamut3Cine) }
            if sGamut3 && !sGamut3Cine { return .supported(.sLog3SGamut3) }
            return .unsupported(.ambiguousSLog3Gamut)
        }
        if fLog1 { return .unsupported(.fLog1) }
        for (pattern, name) in otherLogs where has(pattern) {
            return .unsupported(.otherLog(name))
        }
        return .unsupported(.unknown)
    }

    /// Logs we recognise only to name them in the refusal.
    private static let otherLogs: [(String, String)] = [
        ("s[-_ .]?log[-_ .]?2(?![0-9])", "S-Log2"),
        ("v[-_ .]?log", "V-Log"),
        ("c[-_ .]?log", "C-Log"),
        ("n[-_ .]?log", "N-Log"),
        ("l[-_ .]?log", "L-Log"),
        ("d[-_ .]?log", "D-Log"),
        ("log[-_ .]?c(?![a-z])", "ARRI LogC"),
        ("log3g10", "RED Log3G10")
    ]

    /// TITLE and comment lines before the table. The table itself is only numbers.
    static func headerLines(of cubeText: String) -> [String] {
        var lines: [String] = []
        let body = cubeText.hasPrefix("\u{FEFF}") ? cubeText.dropFirst() : cubeText[...]
        for raw in body.split(whereSeparator: \.isNewline).prefix(200) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            // Long lines are cut: a name never needs more, and a huge line would slow every pattern.
            if line.hasPrefix("#") || line.uppercased().hasPrefix("TITLE") { lines.append(String(line.prefix(500))) }
        }
        return lines
    }
}
