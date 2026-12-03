import XCTest
@testable import ClaudeLightsCore

final class TranscriptPreviewTests: XCTestCase {
    private func data(_ lines: [String]) -> Data { Data((lines.joined(separator: "\n") + "\n").utf8) }
    private func user(_ text: String, extra: String = "") -> String {
        #"{"type":"user"\#(extra),"message":{"role":"user","content":"\#(text)"}}"#
    }
    private func assistant(_ blocks: String) -> String {
        #"{"type":"assistant","message":{"role":"assistant","content":[\#(blocks)]}}"#
    }
    private func text(_ t: String) -> String { #"{"type":"text","text":"\#(t)"}"# }
    private let toolUse = #"{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls"}}"#
    private let thinking = #"{"type":"thinking","thinking":"hmm"}"#
    private let toolResult = #"{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t1","content":"files"}]}}"#

    func testTextsAreChronologicalAcrossCurrentAndPreviousTurn() {
        let p = TranscriptPreviewParser.parse(data([
            user("ancient"), assistant(text("ancient reply")),
            user("first question"), assistant(text("first answer")),
            user("second question"), assistant(text("second answer")),
        ]))
        // Current turn plus the previous turn; the turn before that is not reached.
        XCTAssertEqual(p.texts, ["first answer", "second answer"])
    }

    func testUserPromptsAreNeverIncluded() {
        let p = TranscriptPreviewParser.parse(data([user("my long question"), assistant(text("answer"))]))
        XCTAssertEqual(p.texts, ["answer"])
        XCTAssertFalse(p.text.contains("question"))
    }

    func testToolResultOnlyUserLinesAreNotBoundaries() {
        let p = TranscriptPreviewParser.parse(data([
            user("real prompt"), assistant(text("a")), assistant(toolUse), toolResult,
            assistant(text("b")), toolResult, assistant(text("c")),
        ]))
        XCTAssertEqual(p.texts, ["a", "b", "c"])
    }

    func testMixedContentBlocksTakeOnlyText() {
        let p = TranscriptPreviewParser.parse(data([
            assistant(text("older reply")),
            assistant("\(thinking),\(text("visible part")),\(toolUse)"),
            assistant(toolUse),
            assistant(thinking),
        ]))
        XCTAssertEqual(p.texts, ["older reply", "visible part"])
    }

    func testTextBlocksOfOneMessageStayInOrder() {
        let p = TranscriptPreviewParser.parse(data([assistant("\(text("one")),\(toolUse),\(text("two"))")]))
        XCTAssertEqual(p.texts, ["one", "two"])
        XCTAssertEqual(p.text, "one\n\ntwo")
    }

    func testSidechainAndApiErrorTextIsSkipped() {
        let p = TranscriptPreviewParser.parse(data([
            assistant(text("kept")),
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"sub agent"}]}}"#,
            #"{"type":"assistant","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"API Error"}]}}"#,
        ]))
        XCTAssertEqual(p.texts, ["kept"])
    }

    func testMetaCommandAndInterruptedLinesAreNotBoundaries() {
        let p = TranscriptPreviewParser.parse(data([
            user("the real one"), assistant(text("one")),
            user("<command-name>/model</command-name>"),
            user("<local-command-stdout>Set model</local-command-stdout>"),
            user("<system-reminder>remember</system-reminder>"),
            user("meta but plain", extra: #","isMeta":true"#),
            #"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"[Request interrupted by user]"}]}}"#,
            #"{"type":"user","isSidechain":true,"message":{"role":"user","content":"sub agent prompt"}}"#,
            #"{"type":"system","subtype":"local_command","content":"x"}"#,
            assistant(text("two")),
        ]))
        XCTAssertEqual(p.texts, ["one", "two"])
    }

    func testPromptAsTextBlocksWithImageIsABoundary() {
        let line = #"{"type":"user","message":{"role":"user","content":[{"type":"image","source":{}},{"type":"text","text":"look at this"}]}}"#
        let p = TranscriptPreviewParser.parse(data([
            user("p0"), assistant(text("t0")), user("p1"), assistant(text("t1")), line, assistant(text("t2")),
        ]))
        XCTAssertEqual(p.texts, ["t1", "t2"])
    }

    func testCharacterBudgetStopsTheWalk() {
        let big = String(repeating: "x", count: 2000)
        let p = TranscriptPreviewParser.parse(data([
            assistant(text("dropped")), assistant(text(big)), assistant(text(big)),
        ]))
        XCTAssertEqual(p.texts, [big, big])
    }

    func testInvalidUTF8LineIsSkipped() {
        var d = Data((assistant(text("before")) + "\n").utf8)
        d.append(contentsOf: Array(#"{"type":"assistant","message":{"content":[{"type":"text","text":"bad "#.utf8))
        d.append(contentsOf: [0xFF, 0xFE, 0x80])
        d.append(contentsOf: Array("\"}]}}\n".utf8))
        d.append(Data((assistant(text("good reply")) + "\n").utf8))
        d.append(contentsOf: [0xC3, 0x28, 0x0A]) // binary junk line
        XCTAssertEqual(TranscriptPreviewParser.parse(d).texts, ["before", "good reply"])

        var onlyBad = Data(#"{"type":"assistant","message":{"content":[{"type":"text","text":"x"#.utf8)
        onlyBad.append(0xFF)
        onlyBad.append(contentsOf: Array("\"}]}}\n".utf8))
        XCTAssertTrue(TranscriptPreviewParser.parse(onlyBad).isEmpty)
    }

    func testEmptyAndGarbageTranscripts() {
        XCTAssertTrue(TranscriptPreviewParser.parse(Data()).isEmpty)
        XCTAssertTrue(TranscriptPreviewParser.parse(Data("\n\nnot json\n{\"type\":\"user\"\n".utf8)).isEmpty)
    }

    func testPlainTextStripsAnsiAndMarkdown() {
        let raw = "\u{1B}[31mred\u{1B}[0m **bold** `code`\n# Heading\n```swift\nlet x = 1\n```\n\n\n\nend\n"
        XCTAssertEqual(TranscriptPreviewParser.plainText(raw), "red bold code\nHeading\nlet x = 1\n\nend")
    }

    func testPlainTextStripsOSCEscape() {
        XCTAssertEqual(TranscriptPreviewParser.plainText("a\u{1B}]0;title\u{07}b"), "ab")
    }

    func testLimitTailKeepsNewestWithEllipsisAtTop() {
        // A fake measure: 10 characters per line, newlines break.
        let count: (String) -> Int = { s in
            s.split(separator: "\n", omittingEmptySubsequences: false)
                .reduce(0) { $0 + max(1, ($1.count + 9) / 10) }
        }
        XCTAssertEqual(TranscriptPreviewParser.limitTail("short", maxLines: 2, lineCount: count), "short")
        let long = (1...12).map { "w\($0)" }.joined(separator: " ") // newest word is w12
        let out = TranscriptPreviewParser.limitTail(long, maxLines: 2, lineCount: count)
        XCTAssertTrue(out.hasPrefix("…"))
        XCTAssertTrue(out.hasSuffix("w12"))
        XCTAssertLessThanOrEqual(count(out), 2)
        XCTAssertFalse(out.contains("w1 "))
        let multi = "a\nb\nc\nd"
        XCTAssertEqual(TranscriptPreviewParser.limitTail(multi, maxLines: 2, lineCount: count), "…c\nd")
    }

    func testLoadGrowsTailAndDropsPartialFirstLine() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tp-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: url) }
        var lines = [user("early prompt"), assistant(text("early reply"))]
        let filler = assistant(toolUse)
        lines += Array(repeating: filler, count: 20)
        try data(lines).write(to: url)
        // 1 KB tail misses the reply; growing finds it.
        let p = TranscriptPreviewParser.load(from: url, initialBytes: 1024, maxBytes: 8 * 1024)
        XCTAssertEqual(p.texts, ["early reply"])
        // Capped growth: 1 KB max cannot reach it.
        XCTAssertTrue(TranscriptPreviewParser.load(from: url, initialBytes: 512, maxBytes: 1024).isEmpty)
        XCTAssertTrue(TranscriptPreviewParser.load(from: url.appendingPathExtension("missing")).isEmpty)
    }
}
