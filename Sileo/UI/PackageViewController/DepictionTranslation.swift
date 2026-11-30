import Foundation
import NaturalLanguage
import os

/// Only native depiction text fragments go to Apple system translation. Markup,
/// code, link destinations and the original repository data stay untouched.
enum DepictionTranslation {
    static let settingKey = "AutoTranslateDepictions"
    static let changed = Notification.Name(settingKey)
    static let defaultTarget = "zh-Hans"

    enum Mode: CaseIterable {
        case original, translated, compared

        var title: String {
            switch self {
            case .original: return String(localizationKey: "Depiction_Translation_Original")
            case .translated: return String(localizationKey: "Depiction_Translation_Translated")
            case .compared: return String(localizationKey: "Depiction_Translation_Compared")
            }
        }
    }

    struct Result {
        let translated: [String: Any]
        let compared: [String: Any]
        let incomplete: Bool
    }
    private static let cache: NSCache<NSString, NSString> = {
        let cache = NSCache<NSString, NSString>()
        cache.countLimit = 500
        return cache
    }()
    private static var knownPairs: [[String]]?
    private static let protectedInline = try! NSRegularExpression(pattern:
        #"https?://[^\s<>]+|&(?:#[0-9]+|#x[0-9A-Fa-f]+|[A-Za-z][A-Za-z0-9]+);|\\[[:punct:]]|[*_~]+|\|"#)
    private static let prefix = try! NSRegularExpression(pattern:
        #"^(?:[ \t]*)(?:(?:#{1,6}|>|[-+*]|[0-9]+[.)])[ \t]+)*"#)
    private static let fixedLine = try! NSRegularExpression(pattern:
        #"^\s*(?:\[[^\]]+\]:|<|[-=_*]{3,}\s*$|\|?(?:[ :|-]+)\|\s*$)"#)

    static var supportedPlatform: Bool {
#if targetEnvironment(macCatalyst) || targetEnvironment(simulator)
        return false
#else
        if #available(iOS 15.0, *) { return true }
        return false
#endif
    }

    static var isEnabled: Bool {
        supportedPlatform && UserDefaults.standard.bool(forKey: settingKey)
    }

    static func verify(_ completion: @escaping (Bool) -> Void) {
        availablePairs { pairs in
            completion(pairs?.contains(where: { $0.count == 2 && score($0[1], defaultTarget) > 0 }) == true)
        }
    }

    static func languages(choosingSource: Bool, source: String?, target: String,
                          completion: @escaping ([String]) -> Void) {
        availablePairs { pairs in
            let options = (pairs ?? []).compactMap { pair -> String? in
                guard pair.count == 2 else { return nil }
                if choosingSource {
                    return score(pair[1], target) > 0 ? pair[0] : nil
                }
                return source.map { score(pair[0], $0) > 0 } != false ? pair[1] : nil
            }
            completion(Set(options).sorted())
        }
    }

    static func languageName(_ identifier: String) -> String {
        Locale.current.localizedString(forIdentifier: identifier) ?? identifier
    }

    static func matchesLanguage(_ lhs: String, _ rhs: String) -> Bool {
        score(lhs, rhs) > 0
    }

    private static func availablePairs(_ completion: @escaping ([[String]]?) -> Void) {
        if let pairs = knownPairs { completion(pairs); return }
        SileoSystemTranslationPairs { pairs in
            if let pairs = pairs { knownPairs = pairs }
            completion(pairs)
        }
    }

    private static func parts(_ identifier: String) -> Locale {
        Locale(identifier: Locale.canonicalIdentifier(from: identifier))
    }

    private static func script(of locale: Locale) -> String? {
        if let script = locale.scriptCode { return script }
        if locale.languageCode == "zh" {
            return ["TW", "HK", "MO"].contains(locale.regionCode ?? "") ? "Hant" : "Hans"
        }
        return nil
    }

    private static func score(_ actual: String, _ wanted: String) -> Int {
        let lhs = parts(actual), rhs = parts(wanted)
        guard let language = lhs.languageCode, language == rhs.languageCode else { return 0 }
        if let a = script(of: lhs), let b = script(of: rhs), a != b { return 0 }
        return lhs.identifier == rhs.identifier ? 2 : 1
    }

    private struct Piece {
        let text: String
        let source: String
    }

    /// How a translated answer has to be written back into its container.
    private enum Flavor {
        case plain, markdown, html
    }

    @available(iOS 15.0, *)
    private static let log = Logger(subsystem: "org.coolstar.SileoStore", category: "DepictionTranslation")

    /// One line per fragment the engine would not translate, so a page that
    /// stays partly English can be traced in the device log.
    @available(iOS 15.0, *)
    private static func failed(_ piece: Piece, pair: [String]?) {
        let line = "untranslated pair=\(pair?.joined(separator: ">") ?? "none") language=\(piece.source)"
        log.notice("\(line, privacy: .public)")
    }

    /// Owned by the page. All registration and explicit cancellation run on the main queue.
    final class Work {
        private var cancellations: [Int: () -> Void] = [:]
        private(set) var cancelled = false

        func register(_ key: Int, _ cancel: (() -> Void)?) {
            if cancelled { cancel?(); return }
            cancellations[key] = cancel
        }

        func cancel() {
            cancelled = true
            let pending = cancellations
            cancellations.removeAll()
            for cancel in pending.values { cancel() }
        }

        deinit {
            let pending = cancellations
            if !pending.isEmpty {
                DispatchQueue.main.async { for cancel in pending.values { cancel() } }
            }
        }
    }

    /// Keep original prose for failed fragments when system translation is unavailable.
    /// Stop submitting work when the request is no longer current. Hand translated
    /// text back through `progress` after processing a tab, without waiting for the
    /// rest of the page or subsequent retries.
    static func translate(_ depiction: [String: Any], source: String?, target: String,
                          work: Work, isCurrent pageIsCurrent: @escaping () -> Bool,
                          progress: ((Result) -> Void)? = nil, completion: @escaping (Result?, Bool) -> Void) {
        let isCurrent = { [weak work] in work?.cancelled == false && pageIsCurrent() }
        let register: (Int, (() -> Void)?) -> Void = { [weak work] key, cancel in
            if let work = work { work.register(key, cancel) } else { cancel?() }
        }
        guard isCurrent(), SileoSystemTranslationAvailable() else { completion(nil, true); return }
        var seen = Set<String>()
        var fragments = [String]()
        var fragmentGroup = [Int]()
        var pieces = [Piece]()
        var pieceGroup = [Int]()
        let placeholder = String(localizationKey: "Package_Changelogs_Unavailable")
        let noDescription = String(localizationKey: "Package_No_Description_Available")
        guard #available(iOS 15.0, *) else { completion(nil, true); return }
        let recognizer = NLLanguageRecognizer()
        func detect(_ text: String) -> String? {
            recognizer.reset()
            recognizer.processString(text)
            guard let detected = recognizer.dominantLanguage, detected != .undetermined,
                  recognizer.languageHypotheses(withMaximum: 1)[detected, default: 0] >= 0.55 else { return nil }
            return detected.rawValue
        }
        let tabs = depictionGroups(depiction)
        func collect(_ text: String, group: Int) -> String {
            if text.contains(where: \.isLetter), text != placeholder, text != noDescription,
               seen.insert(text).inserted {
                fragments.append(text)
                fragmentGroup.append(group)
            }
            return text
        }
        for (index, tab) in tabs.enumerated() {
            _ = rewrite(tab) { text, _ in collect(text, group: index) }
            // A tab's own button title sits outside its views.
            if let name = tab["tabname"] as? String, !name.isEmpty {
                _ = translateText(name) { collect($0, group: index) }
            }
        }
        let pageLanguage = source == nil ? detect(fragments.prefix(24).joined(separator: "\n")) : nil
        var hasUnknownSource = false
        for (index, text) in fragments.enumerated() {
            let detected = source ?? detect(text) ?? pageLanguage
            guard let detected = detected else { hasUnknownSource = true; continue }
            guard !matchesLanguage(detected, target) else { continue }
            // Do not use an English page-wide fallback to translate existing Chinese.
            let han = text.unicodeScalars.contains { (0x3400...0x9FFF).contains($0.value) || (0x20000...0x323AF).contains($0.value) }
            if source == nil, parts(target).languageCode == "zh",
               parts(detected).languageCode == "zh" || (han && detected != "ja" && detected != "ko") { continue }
            pieces.append(Piece(text: text, source: detected))
            pieceGroup.append(fragmentGroup[index])
        }
        guard !pieces.isEmpty else { completion(nil, hasUnknownSource); return }
        availablePairs { available in
            guard isCurrent() else { return }
            let pairs = available ?? []
            var translations = [String: String]()
            var incomplete = hasUnknownSource
            func buildResult() -> Result {
                let replace: (String, Flavor) -> String = { text, flavor in
                    // A valid reply may intentionally leave a term unchanged.
                    // Preserve its exact markup and don't duplicate it in comparison mode.
                    guard let answer = translations[text], answer != text else { return text }
                    switch flavor {
                    case .plain: return answer
                    case .markdown: return escapeMarkdown(answer)
                    case .html: return escapeHTML(answer)
                    }
                }
                return Result(translated: rewrite(depiction, replace: replace),
                              compared: rewrite(depiction, compared: true, replace: replace),
                              incomplete: incomplete)
            }
            func finish() {
                guard !translations.isEmpty else { completion(nil, incomplete); return }
                completion(buildResult(), incomplete)
            }
            // Interleave tab fragments in submission order, but always render the
            // original depiction tree. Callback order never determines text order.
            let groups = Dictionary(grouping: pieces.indices) { pieceGroup[$0] }
            var queue = [Int]()
            var liveGroups = groups.keys.sorted()
            var row = 0
            while !liveGroups.isEmpty {
                liveGroups = liveGroups.filter { row < (groups[$0]?.count ?? 0) }
                for group in liveGroups { if let list = groups[group] { queue.append(list[row]) } }
                row += 1
            }
            var remaining = groups.mapValues { $0.count }
            var position = 0
            var busy = Set<Int>()
            var retry = false
            var serial = false
            func pump() {
                guard isCurrent() else { return }
                if position == queue.count, busy.isEmpty {
                    // Audit the source inventory rather than trusting a completion
                    // counter. Retry every unresolved piece serially on lane zero.
                    let missing = pieces.indices.filter { translations[pieces[$0].text] == nil }
                    if !retry, !missing.isEmpty {
                        queue = missing
                        position = 0
                        retry = true
                    } else {
                        incomplete = hasUnknownSource || !missing.isEmpty
                        finish()
                        return
                    }
                }
                if serial && !busy.isEmpty { return }
                for lane in 0..<((serial || retry) ? 1 : 2) where !busy.contains(lane) && position < queue.count {
                    let index = queue[position]
                    position += 1
                    busy.insert(lane)
                    submit(index, lane)
                }
            }
            func submit(_ index: Int, _ lane: Int) {
                let piece = pieces[index]
                func advance() {
                    DispatchQueue.main.async {
                        guard isCurrent() else { return }
                        busy.remove(lane)
                        if !retry {
                            let group = pieceGroup[index]
                            remaining[group, default: 0] -= 1
                            if remaining[group] == 0, !translations.isEmpty,
                               translations.count < pieces.count { progress?(buildResult()) }
                        }
                        pump()
                    }
                }
                let pair = pairs.filter { $0.count == 2 && score($0[0], piece.source) > 0 && score($0[1], target) > 0 }
                    .max { score($0[0], piece.source) * 4 + score($0[1], target) < score($1[0], piece.source) * 4 + score($1[1], target) }
                guard let pair = pair else {
                    failed(piece, pair: nil)
                    advance()
                    return
                }
                let key = ("system:" + pair[0] + ">" + pair[1] + "\n" + piece.text) as NSString
                func record(_ translated: String) {
                    translations[piece.text] = translated
                    advance()
                }
                if let answer = cache.object(forKey: key) {
                    record(answer as String)
                    return
                }
                func request(_ onlyOffline: Bool) {
                    let speculative = !serial && !retry && pieces.count > 1
                    guard isCurrent() else { return }
                    let cancel = SileoSystemTranslateOnLane(lane != 0, speculative, piece.text, pair[0], pair[1], onlyOffline) { answer in
                        register(lane, nil)
                        guard isCurrent() else { return }
                        if let cleanAnswer = answer?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !cleanAnswer.isEmpty {
                            cache.setObject(cleanAnswer as NSString, forKey: key)
                            record(cleanAnswer)
                        } else if speculative {
                            serial = true
                            queue.append(index)
                            remaining[pieceGroup[index], default: 0] += 1
                            advance()
                        } else if !onlyOffline {
                            // This piece, not the rest of the page: one failure used to
                            // send every later fragment to an offline model that most
                            // devices do not have.
                            request(true)
                        } else {
                            failed(piece, pair: pair)
                            advance()
                        }
                    }
                    register(lane, cancel)
                }
                request(false)
            }
            pump()
        }
    }

    /// The tabs a depiction shows, so each one's text can be finished and drawn
    /// on its own; anything else is one group.
    private static func depictionGroups(_ depiction: [String: Any]) -> [[String: Any]] {
        if depiction["class"] as? String == "DepictionTabView",
           let tabs = depiction["tabs"] as? [[String: Any]], !tabs.isEmpty {
            return tabs
        }
        return [depiction]
    }

    private static func rewrite(_ depiction: [String: Any], compared: Bool = false,
                                replace: (String, Flavor) -> String) -> [String: Any] {
        var result = depiction
        switch depiction["class"] as? String {
        case "DepictionMarkdownView":
            if let markdown = depiction["markdown"] as? String {
                // useRawFormat carries HTML rather than Markdown, and the engine is
                // asked for the text between the tags only.
                let raw = depiction["useRawFormat"] as? Bool == true
                let translated: String
                if raw {
                    translated = rewriteHTML(markdown) { replace($0, .html) }
                } else {
                    translated = rewriteMarkdown(markdown) { replace($0, .markdown) }
                }
                if translated != markdown {
                    result["markdown"] = translated
                    if compared { return comparison(original: depiction, translated: result) }
                }
            }
        case "DepictionLabelView":
            if let text = depiction["text"] as? String {
                let translated = translateText(text) { replace($0, .plain) }
                if translated != text {
                    result["text"] = translated
                    result["_sileoTranslatedLabel"] = true
                    if compared { return comparison(original: depiction, translated: result) }
                }
            }
        case "DepictionTabView":
            if let tabs = depiction["tabs"] as? [[String: Any]] {
                result["tabs"] = tabs.map { tab -> [String: Any] in
                    var copy = rewrite(tab, compared: compared, replace: replace)
                    // The tab button's own title is the only prose outside a view.
                    if let name = tab["tabname"] as? String, !name.isEmpty {
                        let translated = translateText(name) { replace($0, .plain) }
                        if translated != name { copy["tabname"] = translated }
                    }
                    return copy
                }
            }
        case "DepictionSubheaderView":
            // Havoc puts the one-line summary a page opens with in a subheader,
            // not in the Markdown body. Section headers stay as written.
            if let title = depiction["title"] as? String {
                let translated = translateText(title) { replace($0, .plain) }
                if translated != title {
                    result["title"] = translated
                    if compared { return comparison(original: depiction, translated: result) }
                }
            }
        case "DepictionStackView", "DepictionAutoStackView", "DepictionLayerView":
            if let views = depiction["views"] as? [[String: Any]] {
                result["views"] = views.map { rewrite($0, compared: compared, replace: replace) }
            }
        case "DepictionMinVersionForceView":
            if let view = depiction["view"] as? [String: Any] {
                result["view"] = rewrite(view, compared: compared, replace: replace)
            }
        default:
            break
        }
        return result
    }

    private static func comparison(original: [String: Any], translated: [String: Any]) -> [String: Any] {
        var stack: [String: Any] = ["class": "DepictionStackView", "views": [original, translated]]
        // A Markdown or label node can itself be a tab, not just a child of one.
        stack["tabname"] = original["tabname"]
        stack["tintColor"] = original["tintColor"]
        return stack
    }

    private static let htmlOpaqueElements: Set<String> = ["script", "style", "pre", "code", "textarea"]

    /// A raw-format depiction holds HTML, not Markdown. Only the text between tags
    /// is sent to the engine; every tag, attribute, comment and code block is kept
    /// exactly as it was, so links, emphasis and selection keep working.
    private static func rewriteHTML(_ html: String, replace: (String) -> String) -> String {
        var output = ""
        var index = html.startIndex
        while index < html.endIndex {
            guard let open = html[index...].firstIndex(of: "<") else {
                output += translateText(String(html[index...]), replace: replace)
                break
            }
            if open > index {
                output += translateText(String(html[index..<open]), replace: replace)
            }
            if html[open...].hasPrefix("<!--") {
                guard let end = html[open...].range(of: "-->") else {
                    output += String(html[open...])
                    break
                }
                output += String(html[open..<end.upperBound])
                index = end.upperBound
                continue
            }
            // An attribute may hold a ">" inside quotes; the tag ends past it.
            var cursor = html.index(after: open)
            var quote: Character?
            while cursor < html.endIndex {
                let character = html[cursor]
                if let current = quote {
                    if character == current { quote = nil }
                } else if character == "\"" || character == "'" {
                    quote = character
                } else if character == ">" {
                    break
                }
                cursor = html.index(after: cursor)
            }
            guard cursor < html.endIndex else {
                output += String(html[open...])
                break
            }
            let tagEnd = html.index(after: cursor)
            let tag = html[open..<tagEnd]
            output += String(tag)
            index = tagEnd
            guard let name = htmlElementName(tag), htmlOpaqueElements.contains(name) else { continue }
            // Code and style contents are not prose: copy them through untouched.
            let closer = "</" + name
            // An unclosed opaque element consumes the remaining input. Do not
            // pass its code or style text to an external translation provider.
            guard let closing = html[index...].range(of: closer, options: .caseInsensitive) else {
                output += String(html[index...])
                break
            }
            var stop = closing.upperBound
            while stop < html.endIndex, html[stop] != ">" { stop = html.index(after: stop) }
            if stop < html.endIndex { stop = html.index(after: stop) }
            output += String(html[index..<stop])
            index = stop
        }
        return output
    }

    private static func htmlElementName(_ tag: Substring) -> String? {
        let name = tag.dropFirst().prefix { !$0.isWhitespace && $0 != "/" && $0 != ">" }
        return name.isEmpty ? nil : name.lowercased()
    }

    private static func escapeHTML(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // Protect complete inline constructs; prose on either side remains translatable.
    private static let markdownInline = try! NSRegularExpression(pattern:
        #"(?<!`) (`+) (?!`) .*? (?<!`) \1 (?!`) | !?\[[^\[\]\\]*\](?:\((?:[^()\\]|\\.|\([^()]*\))*\)|\[[^\]]*\])"#,
        options: .allowCommentsAndWhitespace)

    private static func rewriteMarkdown(_ markdown: String, replace: (String) -> String) -> String {
        var fence: (marker: Character, length: Int)?
        // A code span can cross a newline. Leave any such span untouched,
        // including lines that do not themselves contain a backtick.
        var inlineCodeLength: Int?
        return markdown.components(separatedBy: "\n").map { line in
            let body = line.drop(while: \.isWhitespace)
            if let marker = body.first, marker == "`" || marker == "~" {
                let count = body.prefix(while: { $0 == marker }).count
                if count >= 3 {
                    if let open = fence {
                        if marker == open.marker && count >= open.length && body.dropFirst(count).allSatisfy(\.isWhitespace) { fence = nil }
                    } else {
                        fence = (marker, count)
                    }
                    return line
                }
            }
            let wasInCode = inlineCodeLength != nil
            if fence == nil {
                var ticks = 0
                var escaped = false
                for character in line + " " {
                    if character == "`", !escaped {
                        ticks += 1
                        continue
                    }
                    if ticks > 0 {
                        if inlineCodeLength == nil { inlineCodeLength = ticks }
                        else if inlineCodeLength == ticks { inlineCodeLength = nil }
                        ticks = 0
                    }
                    escaped = character == "\\" && !escaped && inlineCodeLength == nil
                }
            }
            let span = NSRange(line.startIndex..., in: line)
            // Keep block HTML, reference definitions, indented code and multi-line
            // code spans opaque. Translate the gaps around recognized inline syntax.
            guard fence == nil, !wasInCode, inlineCodeLength == nil, !line.hasPrefix("    "), !line.hasPrefix("\t"),
                  fixedLine.firstMatch(in: line, range: span) == nil else { return line }
            let start = prefix.firstMatch(in: line, range: span).flatMap { Range($0.range, in: line)?.upperBound } ?? line.startIndex
            let ranges = markdownInline.matches(in: line, range: NSRange(start..., in: line)).compactMap { Range($0.range, in: line) }
            var cursor = start
            var proseRanges = [Range<String.Index>]()
            for range in ranges {
                proseRanges.append(cursor..<range.lowerBound)
                cursor = range.upperBound
            }
            proseRanges.append(cursor..<line.endIndex)
            // If a construct is too complex to recognize, preserve the entire line.
            guard !proseRanges.contains(where: { line[$0].contains(where: { "<>[]`".contains($0) }) }) else { return line }
            var output = String(line[..<start])
            for (position, gap) in proseRanges.enumerated() {
                output += translateText(String(line[gap]), replace: replace)
                if position < ranges.count { output += String(line[ranges[position]]) }
            }
            return output
        }.joined(separator: "\n")
    }

    private static func translateText(_ text: String, replace: (String) -> String) -> String {
        func prose(_ fragment: Substring) -> String {
            guard let first = fragment.firstIndex(where: { !$0.isWhitespace }),
                  let last = fragment.lastIndex(where: { !$0.isWhitespace }) else { return String(fragment) }
            let end = fragment.index(after: last)
            var output = String(fragment[..<first])
            var start = first
            while start < end {
                var limit = start
                var budget = 0
                var space: String.Index?
                var sentence: String.Index?
                while limit < end {
                    let char = fragment[limit]
                    budget += String(char).utf16.count
                    if budget > 1500, limit > start { break }
                    if char.isWhitespace, budget >= 750 { space = limit }
                    let next = fragment.index(after: limit)
                    if budget >= 750, ".!?。！？".contains(char),
                       next == end || fragment[next].isWhitespace { sentence = next }
                    limit = next
                }
                let stop = limit == end ? end : (sentence ?? space ?? limit)
                output += replace(String(fragment[start..<stop]))
                start = stop
                while start < end, fragment[start].isWhitespace {
                    output.append(fragment[start])
                    fragment.formIndex(after: &start)
                }
            }
            return output + String(fragment[end...])
        }
        var start = text.startIndex
        var result = ""
        for match in protectedInline.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result += prose(text[start..<range.lowerBound]) + String(text[range])
            start = range.upperBound
        }
        return result + prose(text[start...])
    }

    private static func escapeMarkdown(_ text: String) -> String {
        let syntax = Set("\\`*_{}[]<>#|~!()+-.&")
        return text.split(whereSeparator: \.isNewline).joined(separator: " ").reduce(into: "") { result, char in
            if syntax.contains(char) { result.append("\\") }
            result.append(char)
        }
    }
}
