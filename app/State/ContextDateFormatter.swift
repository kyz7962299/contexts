import Foundation

enum ContextDateFormatter {
    static func parse(_ raw: String) -> Date? {
        guard !raw.isEmpty else { return nil }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        if let d = try? fractional.parse(raw) {
            return d
        }
        let plain = Date.ISO8601FormatStyle(includingFractionalSeconds: false)
        return try? plain.parse(raw)
    }

    static func dayLabel(for raw: String, locale: Locale = Locale(identifier: "zh-Hans")) -> String {
        let isZh = (locale.language.languageCode?.identifier ?? "zh").hasPrefix("zh")
        guard let date = parse(raw) else { return isZh ? "更早" : "Earlier" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return isZh ? "今天" : "Today" }
        if cal.isDateInYesterday(date) { return isZh ? "昨天" : "Yesterday" }
        if isZh {
            let comps = cal.dateComponents([.month, .day], from: date)
            return "\(comps.month ?? 1) 月 \(comps.day ?? 1) 日"
        }
        return date.formatted(.dateTime.month(.abbreviated).day().locale(locale))
    }

    static func clockString(for raw: String) -> String {
        guard let date = parse(raw) else { return "" }
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    static func relativeDateTime(for raw: String, locale: Locale = Locale(identifier: "zh-Hans")) -> String {
        let d = dayLabel(for: raw, locale: locale)
        let c = clockString(for: raw)
        return c.isEmpty ? d : "\(d) \(c)"
    }

    static func fullDateTime(for raw: String) -> String {
        guard let date = parse(raw) else { return raw }
        let comps = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d ", comps.year ?? 0, comps.month ?? 0, comps.day ?? 0) + clockString(for: raw)
    }
}
