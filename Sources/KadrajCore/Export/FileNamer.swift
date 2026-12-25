import Foundation

public enum FileNamer {
    /// "Kadraj 2026-11-08 at 14.03.22.png"
    public static func fileName(date: Date, ext: String, prefix: String = "Kadraj", timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        return "\(prefix) \(formatter.string(from: date)).\(ext)"
    }

    public static let defaultTemplate = "Kadraj {date} at {time}"

    /// Fills in `{date}` and `{time}`. Characters that don't belong in a file name are replaced;
    /// a template that leaves nothing usable falls back to the default.
    public static func fileName(template: String, date: Date, ext: String, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        func part(_ format: String) -> String {
            formatter.dateFormat = format
            return formatter.string(from: date)
        }
        func fill(_ template: String) -> String {
            String(template.map { "/:\\\n\r".contains($0) ? "-" : $0 })
                .replacingOccurrences(of: "{date}", with: part("yyyy-MM-dd"))
                .replacingOccurrences(of: "{time}", with: part("HH.mm.ss"))
                .trimmingCharacters(in: CharacterSet(charactersIn: ".").union(.whitespaces)) // a leading dot hides the file
        }
        var name = fill(template)
        if name.isEmpty { name = fill(defaultTemplate) }
        while name.utf8.count > 200 { name.removeLast() } // the file system allows 255 bytes
        return "\(name).\(ext)"
    }

    /// Returns `directory/fileName`, or `name (2).ext`, `name (3).ext`… if it is taken.
    public static func uniqueURL(directory: URL, fileName: String, exists: (URL) -> Bool) -> URL {
        let candidate = directory.appendingPathComponent(fileName)
        guard exists(candidate) else { return candidate }
        let base = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        var n = 2
        while true {
            let name = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            let url = directory.appendingPathComponent(name)
            if !exists(url) { return url }
            n += 1
        }
    }
}
