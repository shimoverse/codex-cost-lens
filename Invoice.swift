import Foundation
import PDFKit

// Only inspect a PDF the user chose. Keep invoice text out of preferences and logs.
enum Invoice {
    static func renewalDay(in file: URL, now: Date = Date(), calendar: Calendar = .billing) -> Int? {
        guard file.isFileURL,
              let info = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
              info.isRegularFile == true, let bytes = info.fileSize, bytes <= 5_000_000,
              let pdf = PDFDocument(url: file), !pdf.isLocked, (1...8).contains(pdf.pageCount),
              let text = pdf.string else { return nil }
        return renewalDay(in: text, now: now, calendar: calendar)
    }

    // Match the service period, never a payment, invoice issue date or due date.
    private static let month = #"(?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:t(?:ember)?)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?)\.?"#
    private static let monthDay = #"(?:\#(month) [0-9]{1,2}|[0-9]{1,2} \#(month))"#
    private static let iso = #"[0-9]{4}-[0-9]{2}-[0-9]{2}"#
    private static let period = try! NSRegularExpression(
        pattern: #"\b(\#(monthDay)(?:,? [0-9]{4})?|\#(iso)) *(?:[-–—−]| to ) *(\#(monthDay),? [0-9]{4}|\#(iso))\b"#,
        options: .caseInsensitive
    )

    private static func parts(_ text: String) -> DateComponents? {
        let fields = text.split { " ,.-".contains($0) }
        guard (2...3).contains(fields.count) else { return nil }
        if fields[0].count == 4, let year = Int(fields[0]), fields.count == 3 {
            return DateComponents(year: year, month: Int(fields[1]), day: Int(fields[2]))
        }
        let firstIsDay = Int(fields[0]) != nil
        let name = String(fields[firstIsDay ? 1 : 0].prefix(3)).lowercased()
        let months = ["jan","feb","mar","apr","may","jun","jul","aug","sep","oct","nov","dec"]
        guard let m = months.firstIndex(of: name), let d = Int(fields[firstIsDay ? 0 : 1]) else { return nil }
        return DateComponents(year: fields.count == 3 ? Int(fields[2]) : nil, month: m + 1, day: d)
    }

    static func renewalDay(in source: String, now: Date, calendar: Calendar = .billing) -> Int? {
        guard source.utf8.count <= 100_000 else { return nil }
        let text = source.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard text.range(of: #"(?i)\bChatGPT (?:Go|Plus|Pro|Max)\b"#, options: .regularExpression) != nil,
              text.range(of: #"(?i)\b(?:annual\w*|yearly|trial|refund\w*|pro[- ]?rat\w*|cancel\w*|unused time|remaining time|credit note|credits|top[- ]?up|usage reset)\b"#, options: .regularExpression) == nil else { return nil }
        let matches = period.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard matches.count == 1,
              let left = Range(matches[0].range(at: 1), in: text),
              let right = Range(matches[0].range(at: 2), in: text),
              let start = parts(String(text[left])), let end = parts(String(text[right])),
              let a = start.day, let b = end.day, end.year != nil else { return nil }

        // A Jan 31 – Feb 28 period should return to the 31st in March.
        let day = max(a, b)
        guard (1...31).contains(day) else { return nil }
        let current = Snapshot(date: now).windows(day, calendar: calendar)[0]
        func matchesDate(_ printed: DateComponents, _ date: Date) -> Bool {
            let expected = calendar.dateComponents([.year, .month, .day], from: date)
            return (printed.year == nil || printed.year == expected.year)
                && printed.month == expected.month && printed.day == expected.day
        }
        guard matchesDate(start, current.from), matchesDate(end, current.to) else { return nil }
        return day
    }
}
