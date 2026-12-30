import Foundation

struct MaskedTranslationInput: Sendable {
    let text: String
    let usesHTML: Bool
    private let linkMap: [String: String]
    private let emojiMap: [String: String]

    init(text: String, linkMap: [String: String], emojiMap: [String: String]) {
        self.text = text
        self.linkMap = linkMap
        self.emojiMap = emojiMap
        self.usesHTML = !linkMap.isEmpty || !emojiMap.isEmpty
    }

    /// Restores masked `<a href="n" />` and `<emoji doc-id="n">...</emoji>` slots back to their
    /// original text (or forced glossary targets). Safe to call on partial streaming outputs.
    func unmask(_ output: String) -> String {
        guard usesHTML, !output.isEmpty else { return output }
        var result = output

        // 1. Restore <emoji doc-id="mN">...</emoji>
        if !emojiMap.isEmpty,
           let emojiRegex = try? NSRegularExpression(pattern: #"<emoji\s+doc-id="([^"]+)"\s*>.*?</emoji>"#, options: [.dotMatchesLineSeparators]) {
            let ns = result as NSString
            let matches = emojiRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var rebuilt = result
                for match in matches.reversed() {
                    let idRange = match.range(at: 1)
                    let key = (rebuilt as NSString).substring(with: idRange)
                    if let replacement = emojiMap[key],
                       let swiftRange = Range(match.range, in: rebuilt) {
                        rebuilt.replaceSubrange(swiftRange, with: replacement)
                    }
                }
                result = rebuilt
            }
        }

        // 2. Restore <a href="uN" /> or <a href="uN"/>
        if !linkMap.isEmpty,
           let linkRegex = try? NSRegularExpression(pattern: #"<a\s+href="([^"]+)"\s*/>"#) {
            let ns = result as NSString
            let matches = linkRegex.matches(in: result, range: NSRange(location: 0, length: ns.length))
            if !matches.isEmpty {
                var rebuilt = result
                for match in matches.reversed() {
                    let idRange = match.range(at: 1)
                    let key = (rebuilt as NSString).substring(with: idRange)
                    if let replacement = linkMap[key],
                       let swiftRange = Range(match.range, in: rebuilt) {
                        rebuilt.replaceSubrange(swiftRange, with: replacement)
                    }
                }
                result = rebuilt
            }
        }

        // 3. Hide any incomplete synthetic tag fragment at the tail during streaming.
        if let tailRegex = try? NSRegularExpression(pattern: #"<(?:emoji\b[^>]*|a\s+href=[^>]*)$"#) {
            let range = NSRange(result.startIndex..<result.endIndex, in: result)
            result = tailRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }

        return result
    }
}

enum TranslationTextPipeline {
    private static let nonJoiningPersianChars: Set<Character> = [
        "ا", "آ", "أ", "إ", "د", "ذ", "ر", "ز", "ژ", "و", "ؤ", "ء"
    ]

    private static let vietnameseChatShorthand: [String: String] = [
        "ko": "không",
        "k0": "không",
        "khong": "không",
        "dc": "được",
        "đc": "được",
        "duoc": "được",
        "đh": "đơn hàng",
        "kh": "khách hàng",
        "sp": "sản phẩm",
        "nv": "nhân viên",
        "trc": "trước",
        "ntn": "như thế nào",
        "mng": "mọi người",
        "mn": "mọi người",
        "vs": "với",
        "đg": "đang",
        "cx": "cũng",
        "bnh": "bao nhiêu",
        "ck": "chuyển khoản",
        "tn": "tin nhắn",
        "ib": "nhắn tin",
        "tks": "cảm ơn",
        "ths": "cảm ơn",
        "oke": "được",
        "okela": "được",
        "sl": "số lượng",
        "sz": "kích cỡ"
    ]

    /// Removes URLs, emails, `@mentions`, `#tickets`, and code spans so language detection
    /// only measures actual prose characters.
    static func stripNonProseForDetection(_ text: String) -> String {
        let patterns = [
            #"```[\s\S]*?```"#,
            #"`[^`\n]+`"#,
            #"https?://[^\s<>()\[\]"']+"#,
            #"www\.[^\s<>()\[\]"']+"#,
            #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
            #"@[A-Za-z0-9._-]+"#,
            #"#[A-Za-z0-9_-]+"#,
            #"\b[A-Z]{2,6}[-_]\d{2,}\b"#
        ]
        var cleaned = text
        for pattern in patterns {
            cleaned = replacing(pattern: pattern, in: cleaned, with: " ")
        }
        let condensed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        return condensed.isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : condensed
    }

    /// Joins mid-sentence soft line wraps (common in PDFs, narrow chat columns, and terminals)
    /// while preserving real paragraph breaks (`\n\n`), list items, quotes, headings, and fenced code.
    static func unwrapSoftNewlines(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard normalized.contains("\n") else { return normalized }

        let lines = normalized.components(separatedBy: "\n")
        var output: [String] = []
        var inCodeBlock = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                output.append(line)
                continue
            }
            if inCodeBlock || trimmed.isEmpty || output.isEmpty {
                output.append(line)
                continue
            }

            let prev = output[output.count - 1]
            let prevTrimmed = prev.trimmingCharacters(in: .whitespaces)
            if prevTrimmed.isEmpty || prevTrimmed.hasPrefix("```") || isStructuralLine(trimmed) || isHeadingOrQuote(prevTrimmed) {
                output.append(line)
                continue
            }

            if shouldJoin(previousLine: prevTrimmed, nextLine: trimmed) {
                output[output.count - 1] = prevTrimmed + " " + trimmed
            } else {
                output.append(line)
            }
        }
        return output.joined(separator: "\n")
    }

    private static func isStructuralLine(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ")
            || line.hasPrefix("+ ") || line.hasPrefix("> ") || line.hasPrefix("#")
            || line.hasPrefix("[") {
            return true
        }
        // Numbered lists ("1. ", "2) ") or chat timestamps ("14:22 ")
        if let regex = try? NSRegularExpression(pattern: #"^(?:\d{1,3}[.)]\s|\d{1,2}:\d{2}\b)"#),
           regex.firstMatch(in: line, range: NSRange(line.startIndex..<line.endIndex, in: line)) != nil {
            return true
        }
        return false
    }

    private static func isHeadingOrQuote(_ line: String) -> Bool {
        line.hasPrefix("#") || line.hasPrefix("> ")
    }

    private static func shouldJoin(previousLine: String, nextLine: String) -> Bool {
        guard let lastChar = previousLine.last else { return false }
        let terminalPunctuation: Set<Character> = [".", "!", "?", "؟", ":", ";", "…", "。", "！", "？"]
        if terminalPunctuation.contains(lastChar) {
            return false
        }
        if let firstNext = nextLine.first, firstNext.isLowercase {
            return true
        }
        return previousLine.count >= 28
    }

    /// Expands common lowercase Vietnamese workplace/Zalo chat abbreviations without touching
    /// uppercase acronyms (`SPX`, `COD`, `KH`), URLs, mentions, or code spans.
    static func expandVietnameseChatShorthand(_ text: String) -> String {
        guard !text.isEmpty else { return text }
        let protectedRanges = findNonProseRanges(in: text)
        guard let tokenRegex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_/@#.])[\p{L}\p{N}]+(?![\p{L}\p{N}_])"#) else {
            return text
        }
        let ns = text as NSString
        let matches = tokenRegex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var result = text
        for match in matches.reversed() {
            if protectedRanges.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
                continue
            }
            let rawToken = (result as NSString).substring(with: match.range)
            // Never touch ALL-CAPS acronyms like SPX, COD, KH, NV, SP, IB.
            let isAllCaps = rawToken.count >= 2 && rawToken == rawToken.uppercased() && rawToken != rawToken.lowercased()
            if isAllCaps { continue }

            let lower = rawToken.lowercased()
            guard let expanded = vietnameseChatShorthand[lower] else { continue }
            let replacement: String
            if let first = rawToken.first, first.isUppercase, let expFirst = expanded.first {
                replacement = String(expFirst).uppercased() + expanded.dropFirst()
            } else {
                replacement = expanded
            }
            if let swiftRange = Range(match.range, in: result) {
                result.replaceSubrange(swiftRange, with: replacement)
            }
        }
        return result
    }

    /// Normalizes input text prior to offline translation.
    static func normalizeInput(
        _ text: String,
        source: AIResponseLanguage,
        expandVietnameseShorthand: Bool = true
    ) -> String {
        var result = unwrapSoftNewlines(text)
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if source == .persian {
            result = result
                .replacingOccurrences(of: "\u{064A}", with: "ی")
                .replacingOccurrences(of: "\u{0649}", with: "ی")
                .replacingOccurrences(of: "\u{0643}", with: "ک")
        }

        if source == .vietnamese && expandVietnameseShorthand {
            result = expandVietnameseChatShorthand(result)
        }

        return result
    }

    // MARK: - Native TinyTranslate Entity & Glossary Masking

    /// Masks URLs (`<a href="uN" />`), code spans, emails, `@mentions`, order/ticket IDs, and
    /// user glossary terms (`<emoji doc-id="mN">...</emoji>`) using TinyTranslate's native
    /// atomic HTML slots (`is_html = 1`).
    static func maskEntities(
        _ text: String,
        glossary: [GlossaryTerm] = []
    ) -> MaskedTranslationInput {
        guard !text.isEmpty else {
            return MaskedTranslationInput(text: text, linkMap: [:], emojiMap: [:])
        }

        // Avoid conflicting with raw HTML tags that already look like TinyTranslate's own tags.
        var working = text
        var linkMap: [String: String] = [:]
        var emojiMap: [String: String] = [:]
        var linkIdx = 0
        var emojiIdx = 0
        let maxLinks = 16
        let maxEmojis = 24

        func maskPattern(
            _ pattern: String,
            options: NSRegularExpression.Options = [],
            useLinkSlot: Bool = false,
            replacementFor: ((String) -> String)? = nil
        ) {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: options) else { return }
            let protected = existingTagRanges(in: working)
            let ns = working as NSString
            let matches = regex.matches(in: working, range: NSRange(location: 0, length: ns.length))
            guard !matches.isEmpty else { return }

            for match in matches.reversed() {
                if protected.contains(where: { NSIntersectionRange($0, match.range).length > 0 }) {
                    continue
                }
                guard let swiftRange = Range(match.range, in: working) else { continue }
                let raw = String(working[swiftRange])
                guard !raw.isEmpty else { continue }
                let restored = replacementFor?(raw) ?? raw

                if useLinkSlot && linkIdx < maxLinks {
                    let key = "u\(linkIdx)"
                    linkIdx += 1
                    linkMap[key] = restored
                    working.replaceSubrange(swiftRange, with: "<a href=\"\(key)\" />")
                } else if emojiIdx < maxEmojis {
                    let key = "m\(emojiIdx)"
                    emojiIdx += 1
                    emojiMap[key] = restored
                    working.replaceSubrange(swiftRange, with: "<emoji doc-id=\"\(key)\">X</emoji>")
                }
            }
        }

        // 1. Fenced & inline code -> atomic slots (overflowing to <emoji> if >16 links)
        maskPattern(#"```[\s\S]*?```"#, useLinkSlot: true)
        maskPattern(#"`[^`\n]+`"#, useLinkSlot: true)

        // 2. Standalone URLs -> TinyTranslate native <a href="..." /> atomic substantive slots
        maskPattern(#"https?://[^\s<>()\[\]"',;]+"#, useLinkSlot: true)
        maskPattern(#"\bwww\.[^\s<>()\[\]"',;]+"#, useLinkSlot: true)

        // 3. Emails, @mentions, #tickets, order/tracking codes -> native <a href="..." /> substantive slots
        //    (Substantive <uN> slots are treated as real nouns by TinyTranslate, avoiding decorative emoji drops.)
        maskPattern(#"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#, useLinkSlot: true)
        maskPattern(#"(?<![\w])@[A-Za-z0-9._-]{2,}"#, useLinkSlot: true)
        maskPattern(#"(?<![\w])#[A-Za-z0-9_-]{2,}"#, useLinkSlot: true)
        maskPattern(#"\b[A-Z]{2,6}[-_]\d{2,}\b"#, useLinkSlot: true)

        // 4. Custom Glossary terms (longest first to prevent partial overlap)
        let sortedTerms = glossary
            .filter { !$0.source.isEmpty }
            .sorted { $0.source.count > $1.source.count }

        for term in sortedTerms where (linkIdx < maxLinks || emojiIdx < maxEmojis) {
            let escaped = NSRegularExpression.escapedPattern(for: term.source)
            let startsWord = term.source.first.map { $0.isLetter || $0.isNumber } ?? false
            let endsWord = term.source.last.map { $0.isLetter || $0.isNumber } ?? false
            let prefix = startsWord ? #"(?<![\p{L}\p{N}_])"# : ""
            let suffix = endsWord ? #"(?![\p{L}\p{N}_])"# : ""
            let targetValue = term.effectiveTarget
            maskPattern(
                "\(prefix)\(escaped)\(suffix)",
                options: [.caseInsensitive],
                useLinkSlot: true
            ) { _ in targetValue }
        }

        return MaskedTranslationInput(text: working, linkMap: linkMap, emojiMap: emojiMap)
    }

    // MARK: - Persian Typography Post-Processor (Virastar-style)

    /// Polishes Persian output with proper half-spaces (ZWNJ), native `ی`/`ک`, and clean punctuation
    /// while leaving URLs, emails, code spans, `@mentions`, and English segments untouched.
    static func polishPersianTypography(_ text: String) -> String {
        guard !text.isEmpty else { return text }

        // Temporarily shelter non-prose spans (URLs, code, emails, @mentions)
        let protectedRanges = findNonProseRanges(in: text)
        var placeholders: [(token: String, value: String)] = []
        var s = text
        if !protectedRanges.isEmpty {
            for (idx, range) in protectedRanges.reversed().enumerated() {
                if let swiftRange = Range(range, in: s) {
                    let token = "\u{E000}P\(idx)\u{E001}"
                    placeholders.append((token, String(s[swiftRange])))
                    s.replaceSubrange(swiftRange, with: token)
                }
            }
        }

        // 1. Standard Persian Ye & Kaf
        s = s
            .replacingOccurrences(of: "\u{064A}", with: "ی")
            .replacingOccurrences(of: "\u{0649}", with: "ی")
            .replacingOccurrences(of: "\u{0643}", with: "ک")

        // 2. Half-space after می / نمی before a Persian verb stem (excluding common standalone particles)
        let nonVerbParticles: Set<String> = ["و", "یا", "در", "به", "از", "با", "را", "که", "تا", "بر", "هم", "این", "آن"]
        if let miRegex = try? NSRegularExpression(pattern: #"(?<![\u0621-\u06CC\u200C])(ن?می)[ ]+([\u0621-\u06CC]{2,})"#) {
            let ns = s as NSString
            let matches = miRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let verb = (s as NSString).substring(with: match.range(at: 2))
                if nonVerbParticles.contains(verb) { continue }
                let prefix = (s as NSString).substring(with: match.range(at: 1))
                if let swiftRange = Range(match.range, in: s) {
                    s.replaceSubrange(swiftRange, with: "\(prefix)\u{200C}\(verb)")
                }
            }
        }

        // 3. Half-space before plural/comparative suffixes (`ها`, `های`, `هایی`, `تر`, `ترین`) after joining Persian letters
        if let suffixRegex = try? NSRegularExpression(
            pattern: #"([\u0621-\u06CC])[ ]+(هایشان|هایمان|هایتان|هایش|هایت|هایم|هایی|های|ها|ترین|تر)(?=$|[\s،.؟!؛:)\]}»"'—\-])"#
        ) {
            let ns = s as NSString
            let matches = suffixRegex.matches(in: s, range: NSRange(location: 0, length: ns.length))
            for match in matches.reversed() {
                let prevStr = (s as NSString).substring(with: match.range(at: 1))
                let sufStr = (s as NSString).substring(with: match.range(at: 2))
                guard let prevChar = prevStr.first else { continue }
                let joiner = nonJoiningPersianChars.contains(prevChar) ? "" : "\u{200C}"
                if let swiftRange = Range(match.range, in: s) {
                    s.replaceSubrange(swiftRange, with: "\(prevStr)\(joiner)\(sufStr)")
                }
            }
        }

        // 4. Convert ASCII `?` / `,` following Persian script (even with stray space before it) into `؟` / `،`
        s = replacing(pattern: #"([\u0600-\u06FF])[ \t]*\?"#, in: s, with: "$1؟")
        s = replacing(pattern: #"([\u0600-\u06FF])[ \t]*,(?=\s|$)"#, in: s, with: "$1،")

        // 5. Remove stray spaces before Persian/sentence punctuation and normalize horizontal spaces
        s = replacing(pattern: #"[ \t]+([،.؟!؛:])"#, in: s, with: "$1")
        s = replacing(pattern: #"([،؛])(?=[\u0600-\u06FF\p{L}])"#, in: s, with: "$1 ")
        s = replacing(pattern: #"[ \t]{2,}"#, in: s, with: " ")

        // Restore sheltered non-prose spans
        for item in placeholders {
            s = s.replacingOccurrences(of: item.token, with: item.value)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    private static func existingTagRanges(in text: String) -> [NSRange] {
        guard let regex = try? NSRegularExpression(
            pattern: #"<emoji\s+doc-id="[^"]+"\s*>.*?</emoji>|<a\s+href="[^"]+"\s*/>"#,
            options: [.dotMatchesLineSeparators]
        ) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
    }

    private static func findNonProseRanges(in text: String) -> [NSRange] {
        let combined = #"```[\s\S]*?```|`[^`\n]+`|https?://[^\s<>()\[\]"',;]+|\bwww\.[^\s<>()\[\]"',;]+|[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}|(?<![\w])@[A-Za-z0-9._-]{2,}|(?<![\w])#[A-Za-z0-9_-]{2,}"#
        guard let regex = try? NSRegularExpression(pattern: combined) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map(\.range)
    }

    private static func replacing(pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}
