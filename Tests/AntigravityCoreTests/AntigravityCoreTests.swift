import Foundation
import SwiftUI
import AntigravityCore

private func expect(_ condition: @autoclosure () -> Bool, _ message: String, file: StaticString = #file, line: UInt = #line) {
    if !condition() {
        fputs("FAIL [\(file):\(line)]: \(message)\n", stderr)
        exit(1)
    }
}

private func expectEqual<T: Equatable>(_ a: T, _ b: T, _ message: String = "", file: StaticString = #file, line: UInt = #line) {
    if a != b {
        fputs("FAIL [\(file):\(line)]: \(message) — expected \(b), got \(a)\n", stderr)
        exit(1)
    }
}

@main
struct AntigravityCoreTestRunner {
    static func main() throws {
        try testCleanUserRequestExtractsTagAndStripsMetadata()
        try testParseJSONLSeparatesMessagesThinkingAndTools()
        try testAnnotationReadWritePreservesFieldsAndEscapes()
        try testWorkspacePathDecodingAndSQLiteDateParsing()
        try testLoadAndDeleteConversationsAcrossRelatedFolders()
        try testResumeCommandUsesShellQuoting()
        try testMarkdownBlockParserSplitsMarkdownAndCodeFences()
        try testMarkdownBlockParserParsesHeadingsListsAndInlineCode()
        try testBoundedTranscriptCacheEvictionAndMemoryPressure()
        try testSubagentTitleParsingStripsSystemEnvelopeAndBoilerplate()
        try testSidebarGrouperNestsLinkedSubagentsAndFiltersOrphans()
        try testLiveBrainStoreReadOnlyCheck()
        print("All 12 AntigravityCore tests passed.")
    }

    static func testCleanUserRequestExtractsTagAndStripsMetadata() throws {
        let raw = """
        <USER_REQUEST>
        Hello Antigravity!
        Fix my bug.
        </USER_REQUEST>
        <ADDITIONAL_METADATA>
        Time: 2026-12-15
        </ADDITIONAL_METADATA>
        <USER_SETTINGS_CHANGE>
        Model changed
        </USER_SETTINGS_CHANGE>
        """
        expectEqual(TranscriptParser.cleanUserRequest(raw), "Hello Antigravity!\nFix my bug.")
    }

    static func testParseJSONLSeparatesMessagesThinkingAndTools() throws {
        let jsonl = """
        {"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","created_at":"2026-12-15T10:00:00Z","content":"<USER_REQUEST>\\nExplain Swift actors\\n</USER_REQUEST>"}
        {"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-15T10:00:02Z","model":"gemini-4","thinking":"Thinking deeply","tool_calls":[{"name":"read_file","args":{"Path":"\\"/tmp/foo.swift\\""}}]}
        {"step_index":2,"source":"MODEL","type":"GENERIC","created_at":"2026-12-15T10:00:03Z","content":"file contents","exit_code":0}
        {"step_index":3,"source":"MODEL","type":"PLANNER_RESPONSE","created_at":"2026-12-15T10:00:05Z","model":"gemini-4","content":"Actors isolate mutable state."}
        """

        let entries = TranscriptParser.parseJSONL(jsonl)
        expectEqual(entries.map(\.kind), [.user, .thinking, .toolCall, .toolOutput, .assistant])
        expectEqual(entries[0].text, "Explain Swift actors")
        expectEqual(entries[1].text, "Thinking deeply")
        expectEqual(entries[2].toolCalls.first?.name, "read_file")
        expectEqual(entries[3].exitCode, 0)
        expectEqual(entries[4].text, "Actors isolate mutable state.")

        let sysJSONL = """
        {"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"The following is a <SYSTEM_MESSAGE> not actually sent by the user.\\n\\n<SYSTEM_MESSAGE>\\nReal task instructions\\n</SYSTEM_MESSAGE>"}
        """
        let sysEntries = TranscriptParser.parseJSONL(sysJSONL)
        expectEqual(sysEntries.count, 1)
        expectEqual(sysEntries[0].kind, .system)
        expectEqual(sysEntries[0].text, "Real task instructions")
    }

    static func testAnnotationReadWritePreservesFieldsAndEscapes() throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let file = tmp.appendingPathComponent("test.pbtxt")
        try "pinned:true\ntitle:\"Old Title\"\n".write(to: file, atomically: true, encoding: .utf8)

        expectEqual(AnnotationParser.readTitle(at: file), "Old Title")
        try AnnotationParser.writeTitle("New \"Quoted\" Title", at: file)

        let updated = try String(contentsOf: file, encoding: .utf8)
        expect(updated.contains("pinned:true"), "Expected pinned:true to be preserved")
        expectEqual(AnnotationParser.readTitle(at: file), "New \"Quoted\" Title")
    }

    static func testWorkspacePathDecodingAndSQLiteDateParsing() throws {
        let decoded = SQLiteStore.parseFirstWorkspacePath(#"["file:///Users/white/Downloads/Extra%20stuff"]"#)
        expectEqual(decoded, "/Users/white/Downloads/Extra stuff")

        expect(SQLiteStore.parseSQLiteDate("0001-01-01 00:00:00+00:00") == nil, "Expected sentinel date to be nil")
        expect(SQLiteStore.parseSQLiteDate("2026-12-15 10:25:36.793271+00:00") != nil, "Expected valid date")
    }

    static func testLoadAndDeleteConversationsAcrossRelatedFolders() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agy-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let paths = AntigravityPaths(rootDir: root)
        let id = "11111111-2222-3333-4444-555555555555"
        let keepId = "aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"

        for sub in [paths.brainDir, paths.conversationsDir, paths.annotationsDir, paths.presenceDir, paths.implicitDir, paths.cacheDir] {
            try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        }

        for cid in [id, keepId] {
            let logs = paths.brainDir.appendingPathComponent(cid).appendingPathComponent(".system_generated/logs")
            try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
            let line = "{\"step_index\":0,\"source\":\"USER_EXPLICIT\",\"type\":\"USER_INPUT\",\"content\":\"<USER_REQUEST>Prompt for \(cid)</USER_REQUEST>\"}\n"
            try line.write(to: logs.appendingPathComponent("transcript_full.jsonl"), atomically: true, encoding: .utf8)
        }

        try AnnotationParser.writeTitle("Target Conv", at: paths.annotationsDir.appendingPathComponent("\(id).pbtxt"))
        try AnnotationParser.writeTitle("Keep Conv", at: paths.annotationsDir.appendingPathComponent("\(keepId).pbtxt"))
        try Data("db".utf8).write(to: paths.conversationsDir.appendingPathComponent("\(id).db"))
        try Data("wal".utf8).write(to: paths.conversationsDir.appendingPathComponent("\(id).db-wal"))
        try Data().write(to: paths.presenceDir.appendingPathComponent("\(id).lock"))
        try Data("pb".utf8).write(to: paths.implicitDir.appendingPathComponent("\(id).pb"))

        let metaJSON: [String: Any] = ["conversations": [id: ["foo": 1], keepId: ["foo": 2]]]
        try JSONSerialization.data(withJSONObject: metaJSON).write(to: paths.metadataJSON)

        let lastJSON = ["/tmp/a": id, "/tmp/b": keepId]
        try JSONSerialization.data(withJSONObject: lastJSON).write(to: paths.lastConversationsJSON)

        let history = """
        {"display":"hi","conversationId":"\(id)"}
        {"display":"stay","conversationId":"\(keepId)"}

        """
        try history.write(to: paths.historyJSONL, atomically: true, encoding: .utf8)

        let loaded = ConversationRepository.loadAllConversations(paths: paths)
        expectEqual(loaded.count, 2)
        expect(loaded.contains { $0.id == id && $0.displayTitle == "Target Conv" }, "Expected Target Conv title")

        try ConversationRepository.deleteConversations(ids: [id], paths: paths, runCLI: false)

        expect(!FileManager.default.fileExists(atPath: paths.brainDir.appendingPathComponent(id).path), "brain dir removed")
        expect(!FileManager.default.fileExists(atPath: paths.conversationsDir.appendingPathComponent("\(id).db").path), "db removed")
        expect(!FileManager.default.fileExists(atPath: paths.conversationsDir.appendingPathComponent("\(id).db-wal").path), "wal removed")
        expect(!FileManager.default.fileExists(atPath: paths.annotationsDir.appendingPathComponent("\(id).pbtxt").path), "annotation removed")
        expect(!FileManager.default.fileExists(atPath: paths.presenceDir.appendingPathComponent("\(id).lock").path), "presence removed")
        expect(!FileManager.default.fileExists(atPath: paths.implicitDir.appendingPathComponent("\(id).pb").path), "implicit removed")
        expect(FileManager.default.fileExists(atPath: paths.brainDir.appendingPathComponent(keepId).path), "other brain dir kept")

        let remainingHistory = try String(contentsOf: paths.historyJSONL, encoding: .utf8)
        expect(!remainingHistory.contains(id), "deleted id removed from history.jsonl")
        expect(remainingHistory.contains(keepId), "kept id preserved in history.jsonl")

        let updatedLast = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.lastConversationsJSON)) as? [String: String]
        expect(updatedLast?["/tmp/a"] == nil, "deleted id removed from last_conversations.json")
        expectEqual(updatedLast?["/tmp/b"], keepId)

        let updatedMeta = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.metadataJSON)) as? [String: Any]
        let convMap = updatedMeta?["conversations"] as? [String: Any]
        expect(convMap?[id] == nil, "deleted id removed from conversation_metadata.json")
        expect(convMap?[keepId] != nil, "kept id preserved in conversation_metadata.json")
    }

    static func testResumeCommandUsesShellQuoting() throws {
        let conv = Conversation(id: "abc-123", title: "Test", workspacePath: "/tmp")
        let cmd = ConversationRepository.resumeCommand(for: conv, agyPath: "/opt/homebrew/bin/agy")
        expectEqual(cmd, "cd '/tmp' && '/opt/homebrew/bin/agy' --resume 'abc-123'")
    }

    static func testMarkdownBlockParserSplitsMarkdownAndCodeFences() throws {
        let sample = """
        Here is **bold** text.

        ```swift
        let x = 1
        ```

        Trailing note.
        """
        let blocks = MarkdownBlockParser.parse(sample)
        expectEqual(blocks.count, 3)
        if case .markdown(_, let attr) = blocks[0] {
            expectEqual(String(attr.characters), "Here is bold text.")
        } else {
            expect(false, "Expected first block to be .markdown")
        }
        if case .code(_, let lang, let code) = blocks[1] {
            expectEqual(lang, "swift")
            expectEqual(code, "let x = 1")
        } else {
            expect(false, "Expected second block to be .code")
        }
        if case .markdown(_, let attr) = blocks[2] {
            expectEqual(String(attr.characters), "Trailing note.")
        } else {
            expect(false, "Expected third block to be .markdown")
        }
    }

    static func testMarkdownBlockParserParsesHeadingsListsAndInlineCode() throws {
        let sample = """
        ## Summary Section

        ### Key Changes
        - First item with `inlineCode()` inside
          wrapped continuation line
          - Nested sub-item
        1. Ordered item **bold**

        Regular paragraph text.
        """
        let blocks = MarkdownBlockParser.parse(sample)
        expectEqual(blocks.count, 6)

        if case .heading(_, let level, let attr) = blocks[0] {
            expectEqual(level, 2)
            expectEqual(String(attr.characters), "Summary Section")
        } else {
            expect(false, "Expected block 0 to be heading level 2")
        }

        if case .heading(_, let level, let attr) = blocks[1] {
            expectEqual(level, 3)
            expectEqual(String(attr.characters), "Key Changes")
        } else {
            expect(false, "Expected block 1 to be heading level 3")
        }

        if case .bulletItem(_, let indent, let marker, let attr) = blocks[2] {
            expectEqual(indent, 0)
            expectEqual(marker, "•")
            expectEqual(String(attr.characters), "First item with inlineCode() inside wrapped continuation line")
            let hasStyledCodeRun = attr.runs.contains {
                $0.inlinePresentationIntent?.contains(.code) == true &&
                $0.font != nil &&
                $0.backgroundColor != nil
            }
            expect(hasStyledCodeRun, "Expected pre-styled inline code run inside bullet item")
        } else {
            expect(false, "Expected block 2 to be top-level bulletItem")
        }

        if case .bulletItem(_, let indent, let marker, let attr) = blocks[3] {
            expectEqual(indent, 1)
            expectEqual(marker, "•")
            expectEqual(String(attr.characters), "Nested sub-item")
        } else {
            expect(false, "Expected block 3 to be nested bulletItem")
        }

        if case .bulletItem(_, let indent, let marker, let attr) = blocks[4] {
            expectEqual(indent, 0)
            expectEqual(marker, "1.")
            expectEqual(String(attr.characters), "Ordered item bold")
        } else {
            expect(false, "Expected block 4 to be ordered bulletItem")
        }

        if case .markdown(_, let attr) = blocks[5] {
            expectEqual(String(attr.characters), "Regular paragraph text.")
        } else {
            expect(false, "Expected block 5 to be .markdown paragraph")
        }
    }

    static func testBoundedTranscriptCacheEvictionAndMemoryPressure() throws {
        let cache = BoundedTranscriptCache(countLimit: 2, totalCostLimit: 4096)

        func makePayload(id: String, textSize: Int) -> CachedTranscriptPayload {
            let text = String(repeating: "a", count: textSize)
            let entry = TranscriptEntry(id: "\(id)-1", stepIndex: 1, kind: .assistant, text: text)
            let blocks = MarkdownBlockParser.parse(text)
            return CachedTranscriptPayload(id: id, entries: [entry], renderedBlocks: [entry.id: blocks])
        }

        // Count limit = 2: inserting 3 small entries evicts the oldest ("c1").
        cache.set(makePayload(id: "c1", textSize: 50))
        cache.set(makePayload(id: "c2", textSize: 50))
        cache.set(makePayload(id: "c3", textSize: 50))

        expect(!cache.contains("c1"), "Expected c1 to be evicted when exceeding countLimit=2")
        expect(cache.contains("c2"), "Expected c2 to remain in cache")
        expect(cache.contains("c3"), "Expected c3 to remain in cache")

        // Evict non-active under memory pressure keeps only activeID ("c3").
        cache.evictNonActive(keeping: "c3")
        expect(!cache.contains("c2"), "Expected c2 to be evicted on memory pressure")
        expect(cache.contains("c3"), "Expected active c3 to stay cached on memory pressure")

        // Cost limit = 4096: inserting c4 (~2600B) alongside c3 (~560B) stays under limit,
        // then inserting c5 (~2600B) exceeds 4096 so older c3 is evicted while c5 remains.
        cache.set(makePayload(id: "c4", textSize: 600))
        expect(cache.contains("c4"), "Expected c4 under totalCostLimit to remain cached")

        cache.set(makePayload(id: "c5", textSize: 600))
        expect(!cache.contains("c3"), "Expected older c3 to be evicted when combined cost exceeds totalCostLimit")
        expect(cache.contains("c5"), "Expected newest c5 to remain cached")
    }

    static func testSubagentTitleParsingStripsSystemEnvelopeAndBoilerplate() throws {
        let jsonl = """
        {"step_index":0,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"The following is a <SYSTEM_MESSAGE>\\n\\n<SYSTEM_MESSAGE>\\n[Message] timestamp=2026-12-17T10:49:03Z sender=system priority=MESSAGE_PRIORITY_HIGH content=[swarm] new board message #5\\n</SYSTEM_MESSAGE>"}
        {"step_index":1,"source":"SYSTEM","type":"SYSTEM_MESSAGE","content":"<SYSTEM_MESSAGE>\\n[Message] timestamp=2026-12-17T10:49:03Z sender=parent-1 priority=MESSAGE_PRIORITY_HIGH content=You have just started. Your assignment (recorded on the board as #5 for @integrator):\\n\\n@integrator You own index.html and style.css ONLY.\\n</SYSTEM_MESSAGE>"}
        """
        let entries = TranscriptParser.parseJSONL(jsonl)
        expectEqual(entries.count, 2)
        expectEqual(entries[0].text, "[swarm] new board message #5")
        expect(entries[1].text.hasPrefix("You have just started."), "Expected [Message] envelope to be stripped")

        let title = TranscriptParser.extractSubagentTitleSummary(from: entries, agentName: "integrator")
        expectEqual(title, "@integrator — You own index.html and style.css ONLY.")
    }

    static func testSidebarGrouperNestsLinkedSubagentsAndFiltersOrphans() throws {
        let now = Date()
        let parent = Conversation(
            id: "parent-1",
            title: "Web Swinging Game",
            stepCount: 20,
            lastModified: now,
            diskSizeBytes: 1000
        )
        let linkedChild = Conversation(
            id: "child-1",
            title: "",
            preview: "@city — Build procedural city",
            stepCount: 12,
            lastModified: now.addingTimeInterval(-10),
            diskSizeBytes: 400,
            parentConversationId: "parent-1",
            nestingDepth: 1,
            agentName: "city"
        )
        let orphanChild = Conversation(
            id: "orphan-1",
            title: "",
            preview: "@verifier — QA check",
            stepCount: 5,
            lastModified: now.addingTimeInterval(-20),
            diskSizeBytes: 200,
            parentConversationId: "deleted-parent",
            nestingDepth: 1,
            agentName: "verifier"
        )

        let active = [parent, linkedChild, orphanChild]

        // Default: collapsed parent, orphan hidden.
        let collapsed = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "",
            showSubagents: false,
            expandedParentIDs: []
        )
        expectEqual(collapsed.items.map(\.id), ["parent-1"])
        expectEqual(collapsed.items[0].subagentCount, 1)
        expectEqual(collapsed.items[0].isExpanded, false)
        expectEqual(collapsed.activeTopLevelCount, 1)
        expectEqual(collapsed.activeSubagentCount, 2)

        // Expanded parent: child appears nested under parent; orphan still hidden.
        let expanded = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "",
            showSubagents: false,
            expandedParentIDs: ["parent-1"]
        )
        expectEqual(expanded.items.map(\.id), ["parent-1", "child-1"])
        expectEqual(expanded.items[1].isNestedChild, true)

        // Show subagents ON: linked subagents stay nested under their parent (expanded)
        // and orphan subagents appear at top level so ownership is immediately clear.
        let subagentsOnly = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "",
            showSubagents: true,
            expandedParentIDs: []
        )
        expectEqual(subagentsOnly.items.map(\.id), ["parent-1", "child-1", "orphan-1"])
        expectEqual(subagentsOnly.items[0].isExpanded, true)
        expectEqual(subagentsOnly.items[1].isNestedChild, true)
        expectEqual(subagentsOnly.items[2].isNestedChild, false)
        expectEqual(subagentsOnly.visibleTopLevelCount, 2)

        // Collapsing a parent in showSubagents ON mode hides its child rows while keeping the parent badge.
        let subagentsCollapsed = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "",
            showSubagents: true,
            expandedParentIDs: [],
            collapsedInSubagentModeIDs: ["parent-1"]
        )
        expectEqual(subagentsCollapsed.items.map(\.id), ["parent-1", "orphan-1"])
        expectEqual(subagentsCollapsed.items[0].isExpanded, false)

        // Search with showSubagents ON filters within subagents while preserving parent context for linked ones.
        let subagentSearch = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "QA",
            showSubagents: true,
            expandedParentIDs: []
        )
        expectEqual(subagentSearch.items.map(\.id), ["orphan-1"])

        let linkedSearch = SidebarGrouper.buildSidebarLayout(
            activeConversations: active,
            sortOption: .newest,
            searchText: "procedural",
            showSubagents: true,
            expandedParentIDs: []
        )
        expectEqual(linkedSearch.items.map(\.id), ["parent-1", "child-1"])

        // Incinerator cascade includes parent + linked child, not orphan.
        let cascade = SidebarGrouper.cascadeIDs(for: "parent-1", in: active)
        expectEqual(cascade, Set(["parent-1", "child-1"]))
    }

    static func testLiveBrainStoreReadOnlyCheck() throws {
        let livePaths = AntigravityPaths()
        let convs = ConversationRepository.loadAllConversations(paths: livePaths)
        expect(!convs.isEmpty, "Expected at least 1 conversation in ~/.gemini/antigravity-cli/brain")
        let namedCount = convs.filter { $0.displayTitle != "(untitled)" }.count
        expect(namedCount > 0, "Expected named conversations from summaries/annotations")
        for c in convs.prefix(5) {
            print("  sample:", c.id, c.displayTitle, "steps=\(c.stepCount)", "ws=\(c.workspaceName ?? "nil")")
        }
        expect(convs.contains { $0.stepCount > 0 }, "Expected at least 1 conversation with stepCount > 0")
        expect(convs.contains { $0.workspaceName != nil }, "Expected at least 1 conversation with workspaceName")
        if let sample = convs.first(where: { $0.hasTranscript }) {
            let dir = livePaths.brainDir.appendingPathComponent(sample.id, isDirectory: true)
            let entries = TranscriptParser.loadTranscript(brainDir: dir)
            expect(!entries.isEmpty, "Expected non-empty transcript entries for \(sample.id)")
        }
        print("Read-only check: loaded \(convs.count) conversations from brain/, \(namedCount) named.")
    }
}
