import Foundation

extension Locale {
    func text(_ key: String) -> String {
        let code = language.languageCode?.identifier ?? "zh"
        let lprojName = code.hasPrefix("zh") ? "zh-Hans" : "en"
        if let path = Bundle.main.path(forResource: lprojName, ofType: "lproj"),
           let bundle = Bundle(path: path) {
            return bundle.localizedString(forKey: key, value: key, table: nil)
        }
        return NSLocalizedString(key, value: key, comment: "")
    }

    var isZhLocale: Bool {
        (language.languageCode?.identifier ?? "zh").hasPrefix("zh")
    }

    func localizeBackendAction(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }
        if isZhLocale {
            return trimmed.replacingOccurrences(of: "已过时", with: "过时")
        }
        switch trimmed {
        case "接入原件", "关联项目与记录依据", "修正整合记录", "调整项目关联",
             "状态改为「有效」", "状态改为「过时」", "状态改为「已过时」", "状态改为「有误」",
             "载入示例预设", "本地文件", "手动粘贴", "全局", "通用 Agent":
            return text(trimmed)
        default:
            return text(trimmed)
        }
    }

    func localizeActivitySummary(_ raw: String) -> String {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !isZhLocale else { return s }

        if s == "查看全局与项目列表" { return "Listed global & active projects" }
        if s == "查看工作区路标" { return "Inspected workspace map" }
        if s == "目标与关键路径已由 Agent 同步更新" { return text(s) }
        if s == "更新项目地图" { return "Updated project map" }

        if let m = s.wholeMatch(of: /扫描并同步\s*(\d+)\s*份工作区资料/) {
            return "Scanned & synced \(m.1) workspace files"
        }
        if let m = s.wholeMatch(of: /(?:加入|接入)\s*(\d+)\s*份资料/) {
            return "Added \(m.1) references"
        }
        if let m = s.wholeMatch(of: /关联\s*(\d+)\s*场会话/) {
            return "Linked \(m.1) sessions"
        }
        if let m = s.wholeMatch(of: /读取原件「(.*)」/) {
            return "Read \"\(m.1)\""
        }
        if let m = s.wholeMatch(of: /检索「(.*)」命中\s*(\d+)\s*条/) {
            return "Searched \"\(m.1)\" (\(m.2) hits)"
        }
        if let m = s.wholeMatch(of: /(?:存入粘贴|粘贴原话)「(.*)」/) {
            return "Pasted \"\(m.1)\""
        }
        if let m = s.wholeMatch(of: /(?:擦除|抹除)「(.*)」/) {
            return "Removed \"\(m.1)\""
        }
        if let m = s.wholeMatch(of: /标注资料「(.*)」/) {
            return "Tagged \"\(m.1)\""
        }
        if let m = s.wholeMatch(of: /整合\s*\+(\d+)\s*条判断\s*·\s*(\d+)\s*锚点/) {
            return "Collected +\(m.1) decisions · \(m.2) anchors"
        }
        if let m = s.wholeMatch(of: /更新路标\s*\((\d+)\s*锚点\)/) {
            return "Updated project map (\(m.1) anchors)"
        }
        if let m = s.wholeMatch(of: /写入关键判断（替换\s*(\d+)\s*条）/) {
            return "Added key decision (superseded \(m.1))"
        }
        if let m = s.wholeMatch(of: /调整记忆状态\s*\((.*)\)/) {
            return "Updated decision status (\(m.1))"
        }
        return text(s)
    }

    static func formatDuration(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let m = total / 60
        let s = total % 60
        if m >= 60 {
            let h = m / 60
            let remM = m % 60
            return String(format: "%d:%02d:%02d", h, remM, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
