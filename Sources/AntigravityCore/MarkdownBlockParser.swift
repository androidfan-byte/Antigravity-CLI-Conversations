import Foundation
import SwiftUI

public enum RenderedBlock: Identifiable, Hashable, Sendable {
    case markdown(id: Int, attributed: AttributedString)
    case heading(id: Int, level: Int, attributed: AttributedString)
    case bulletItem(id: Int, indentLevel: Int, marker: String, attributed: AttributedString)
    case plain(id: Int, text: String)
    case code(id: Int, language: String, code: String)

    public var id: Int {
        switch self {
        case .markdown(let id, _): return id
        case .heading(let id, _, _): return id
        case .bulletItem(let id, _, _, _): return id
        case .plain(let id, _): return id
        case .code(let id, _, _): return id
        }
    }
}

public enum MarkdownBlockParser {
    private static let inlineCodeFont = Font.system(.callout, design: .monospaced)
    private static let inlineCodeBackground = Color.primary.opacity(0.10)

    public static func parse(_ text: String) -> [RenderedBlock] {
        var result: [RenderedBlock] = []
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var currentMarkdown: [Substring] = []
        var currentCode: [Substring] = []
        var activeBullet: (indentLevel: Int, marker: String, lines: [Substring])?
        var inCode = false
        var codeLang = ""
        var nextID = 0

        func parseStyledInline(_ source: String) -> AttributedString? {
            guard var attributed = try? AttributedString(
                markdown: source,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) else {
                return nil
            }
            for run in attributed.runs where run.inlinePresentationIntent?.contains(.code) == true {
                attributed[run.range].font = inlineCodeFont
                attributed[run.range].foregroundColor = .primary
                attributed[run.range].backgroundColor = inlineCodeBackground
            }
            return attributed
        }

        func flushMarkdown() {
            guard !currentMarkdown.isEmpty else { return }
            let md = currentMarkdown.map(String.init).joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            currentMarkdown.removeAll(keepingCapacity: true)
            guard !md.isEmpty else { return }
            if let attributed = parseStyledInline(md) {
                result.append(.markdown(id: nextID, attributed: attributed))
            } else {
                result.append(.plain(id: nextID, text: md))
            }
            nextID += 1
        }

        func flushBullet() {
            guard let bullet = activeBullet else { return }
            activeBullet = nil
            let body = bullet.lines.map(String.init).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return }
            let attributed = parseStyledInline(body) ?? AttributedString(body)
            result.append(.bulletItem(id: nextID, indentLevel: bullet.indentLevel, marker: bullet.marker, attributed: attributed))
            nextID += 1
        }

        func flushCode() {
            let code = currentCode.map(String.init).joined(separator: "\n")
            currentCode.removeAll(keepingCapacity: true)
            result.append(.code(id: nextID, language: codeLang, code: code))
            codeLang = ""
            nextID += 1
        }

        for line in lines {
            let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" })
            let leadingSpaceCount = leadingSpaces.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
            let trimmedLeading = line.dropFirst(leadingSpaces.count)

            if trimmedLeading.hasPrefix("```") {
                if !inCode {
                    flushBullet()
                    flushMarkdown()
                    codeLang = trimmedLeading.dropFirst(3).trimmingCharacters(in: .whitespaces)
                    inCode = true
                } else {
                    flushCode()
                    inCode = false
                }
                continue
            }

            if inCode {
                currentCode.append(line)
                continue
            }

            if trimmedLeading.isEmpty {
                flushBullet()
                flushMarkdown()
                continue
            }

            if let heading = parseHeadingLine(trimmedLeading) {
                flushBullet()
                flushMarkdown()
                let attributed = parseStyledInline(heading.text) ?? AttributedString(heading.text)
                result.append(.heading(id: nextID, level: heading.level, attributed: attributed))
                nextID += 1
                continue
            }

            if let listItem = parseListLine(trimmedLeading, leadingSpaces: leadingSpaceCount) {
                flushMarkdown()
                flushBullet()
                activeBullet = (listItem.indentLevel, listItem.marker, [listItem.text])
                continue
            }

            if activeBullet != nil {
                if leadingSpaceCount >= 2 {
                    activeBullet?.lines.append(trimmedLeading)
                    continue
                } else {
                    flushBullet()
                }
            }

            currentMarkdown.append(line)
        }

        if inCode {
            flushCode()
        } else {
            flushBullet()
            flushMarkdown()
        }

        return result
    }

    private static func parseHeadingLine(_ trimmedLeading: Substring) -> (level: Int, text: String)? {
        let hashes = trimmedLeading.prefix(while: { $0 == "#" })
        let level = hashes.count
        guard (1...6).contains(level) else { return nil }
        let rest = trimmedLeading.dropFirst(level)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (level, text)
    }

    private static func parseListLine(
        _ trimmedLeading: Substring,
        leadingSpaces: Int
    ) -> (indentLevel: Int, marker: String, text: Substring)? {
        let indentLevel = min(leadingSpaces / 2, 4)

        if trimmedLeading.hasPrefix("- ") || trimmedLeading.hasPrefix("* ") || trimmedLeading.hasPrefix("+ ") {
            let content = trimmedLeading.dropFirst(2).drop(while: { $0 == " " || $0 == "\t" })
            guard !content.isEmpty else { return nil }
            return (indentLevel, "•", content)
        }

        let digits = trimmedLeading.prefix(while: { $0.isNumber })
        if !digits.isEmpty, digits.count <= 3 {
            let afterDigits = trimmedLeading.dropFirst(digits.count)
            if afterDigits.hasPrefix(". ") {
                let content = afterDigits.dropFirst(2).drop(while: { $0 == " " || $0 == "\t" })
                guard !content.isEmpty else { return nil }
                return (indentLevel, "\(digits).", content)
            }
        }

        return nil
    }
}
