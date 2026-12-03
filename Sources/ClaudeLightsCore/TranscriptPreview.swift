import Foundation

/// What the hover tooltip shows under the session summary: Claude's own
/// recent text, oldest first (newest last).
public struct TranscriptPreview: Equatable, Sendable {
    /// Assistant `text` blocks in chronological order, plain text.
    public var texts: [String]

    public init(texts: [String] = []) { self.texts = texts }

    public var isEmpty: Bool { texts.isEmpty }

    /// The blocks as one string, a blank line between blocks.
    public var text: String { texts.joined(separator: "\n\n") }
}

/// Pure parsing of the transcript tail for the hover preview. Record shapes
/// relied on (types and keys only, observed in real transcripts):
/// - `{"type":"user","isMeta":bool,"isSidechain":bool,"message":{"content":String | [block]}}`
///   where a block is `text` / `image` / `tool_result`;
/// - `{"type":"assistant","isSidechain":bool,"message":{"content":[block]}}`
///   where a block is `text` / `thinking` / `tool_use`.
/// Everything else (`system`, `attachment`, `api-request-blob`, ...) is ignored.
public enum TranscriptPreviewParser {
    /// Collection stops once this many characters of text are gathered (far
    /// more than the tooltip can show).
    static let characterBudget = 3000

    /// Line starts that mark a user record as harness output, not a prompt.
    static let nonPromptPrefixes = [
        "<command-name>", "<command-message>", "<command-args>",
        "<local-command-", "<task-notification>", "<system-reminder>",
        "<user-prompt-submit-hook>", "<bash-input>", "<bash-stdout>", "<bash-stderr>",
        "[Request interrupted", "Caveat:",
    ]

    /// Claude's text blocks from the newest end of `data` (a transcript
    /// tail), chronological. Walks backwards over the current turn, then over
    /// the previous turn, and stops at the real user prompt before that (a
    /// turn is everything after a real prompt). Lines are parsed
    /// independently; a partial or undecodable line (the files carry binary
    /// bytes) is skipped, never fatal.
    public static func parse(_ data: Data) -> TranscriptPreview {
        scan(data).preview
    }

    /// `done` is true when the walk ended on its own terms (second prompt
    /// boundary or character budget), so a longer tail could not change it.
    static func scan(_ data: Data) -> (preview: TranscriptPreview, done: Bool) {
        var newestFirst: [String] = []
        var characters = 0
        var boundaries = 0
        var end = data.endIndex
        while end > data.startIndex {
            let start = data[data.startIndex..<end].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let line = data[start..<end]
            end = start > data.startIndex ? start - 1 : data.startIndex
            guard !line.isEmpty, let text = String(data: line, encoding: .utf8),
                  text.contains("\"user\"") || text.contains("\"assistant\""),
                  let obj = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                  obj["isSidechain"] as? Bool != true else { continue }
            switch obj["type"] as? String {
            case "user":
                if isRealPrompt(obj) {
                    boundaries += 1
                    if boundaries == 2 { return (TranscriptPreview(texts: newestFirst.reversed()), true) }
                }
            case "assistant":
                let blocks = textBlocks(from: obj)
                // Within one message the blocks are chronological; we walk backwards.
                for block in blocks.reversed() {
                    newestFirst.append(block)
                    characters += block.count
                }
                if characters >= characterBudget { return (TranscriptPreview(texts: newestFirst.reversed()), true) }
            default: break
            }
        }
        return (TranscriptPreview(texts: newestFirst.reversed()), false)
    }

    /// Reads the tail of `url` (256 KB, doubling to at most 2 MB while the
    /// walk has not reached its stop) and parses it.
    public static func load(from url: URL, initialBytes: Int = 256 * 1024,
                            maxBytes: Int = 2 * 1024 * 1024) -> TranscriptPreview {
        var size = initialBytes
        while true {
            let data = tail(of: url, maxBytes: size)
            let result = scan(data.bytes)
            // A tail that covers the whole file cannot gain anything by growing.
            if result.done || data.isWholeFile || size >= maxBytes { return result.preview }
            size = min(size * 2, maxBytes)
        }
    }

    private static func tail(of url: URL, maxBytes: Int) -> (bytes: Data, isWholeFile: Bool) {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let fileSize = try? handle.seekToEnd() else { return (Data(), true) }
        defer { try? handle.close() }
        let offset = fileSize > UInt64(maxBytes) ? fileSize - UInt64(maxBytes) : 0
        try? handle.seek(toOffset: offset)
        guard var data = try? handle.readToEnd() else { return (Data(), true) }
        if offset > 0 { // drop the partial first line
            data = data.firstIndex(of: 0x0A).map { Data(data[($0 + 1)...]) } ?? Data()
        }
        return (data, offset == 0)
    }

    /// True for a user record that is something the person typed, not tool
    /// output or harness text.
    static func isRealPrompt(_ obj: [String: Any]) -> Bool {
        guard obj["isMeta"] as? Bool != true,
              let message = obj["message"] as? [String: Any] else { return false }
        let raw: String
        if let s = message["content"] as? String {
            raw = s
        } else if let blocks = message["content"] as? [[String: Any]] {
            // tool_result-only lines have no text block and fall out here.
            raw = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: "\n")
        } else { return false }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && !nonPromptPrefixes.contains(where: trimmed.hasPrefix)
    }

    /// The non-empty plain text of each `text` block of an assistant record.
    static func textBlocks(from obj: [String: Any]) -> [String] {
        guard obj["isApiErrorMessage"] as? Bool != true,
              let message = obj["message"] as? [String: Any],
              let blocks = message["content"] as? [[String: Any]] else { return [] }
        return blocks.compactMap { block -> String? in
            guard block["type"] as? String == "text", let t = block["text"] as? String else { return nil }
            let plain = plainText(t)
            return plain.isEmpty ? nil : plain
        }
    }

    // MARK: plain text and line limiting

    /// ANSI escapes removed, light markdown dropped (`**`, backticks, leading
    /// `#`, code-fence lines), runs of blank lines collapsed, ends trimmed.
    public static func plainText(_ s: String) -> String {
        var t = s.replacingOccurrences(
            of: #"\x{1B}\[[0-9;?]*[ -/]*[@-~]|\x{1B}\][^\x{07}\x{1B}]*(\x{07}|\x{1B}\\)"#,
            with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: "\r\n", with: "\n")
        var lines: [String] = []
        for var line in t.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { continue }
            line = line.replacingOccurrences(of: #"^\s{0,3}#{1,6}\s+"#, with: "", options: .regularExpression)
            line = line.replacingOccurrences(of: "**", with: "")
                .replacingOccurrences(of: "`", with: "")
                .trimmingCharacters(in: .whitespaces)
            if line.isEmpty, lines.last?.isEmpty ?? true { continue } // collapse blank runs
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// Keeps the newest part of `text` so it occupies at most `maxLines`
    /// visual lines, starting with "…" when older text was cut (the cut falls
    /// on a word boundary). `lineCount` reports how many lines a string takes
    /// at the caller's font and wrap width (the AppKit shell measures it),
    /// which keeps this pure and testable.
    public static func limitTail(_ text: String, maxLines: Int, lineCount: (String) -> Int) -> String {
        guard maxLines > 0 else { return "" }
        if lineCount(text) <= maxLines { return text }
        let chars = Array(text)
        func candidate(_ n: Int) -> String { // the newest n characters, word-aligned
            var from = chars.count - n
            if from > 0, !chars[from - 1].isWhitespace {
                while from < chars.count, !chars[from].isWhitespace { from += 1 }
            }
            return "…" + String(chars[from...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var lo = 0, hi = chars.count // largest suffix length that fits
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineCount(candidate(mid)) <= maxLines { lo = mid } else { hi = mid - 1 }
        }
        return candidate(lo)
    }
}
