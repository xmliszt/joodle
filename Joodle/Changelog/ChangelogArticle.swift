import Foundation
import MarkdownUI

struct ChangelogMedia: Codable, Hashable {
    struct Variant: Codable, Hashable {
        let url: URL
        let width: Int?
        let height: Int?
    }

    let id: String
    let iphone: Variant?
    let ipad: Variant?
}

enum ChangelogArticleBlock: Equatable {
    case markdown(String)
    case badge(String)
    case media(ChangelogMedia.Variant, alt: String)

    static func blocks(markdown: String, media: [ChangelogMedia]?, legacyURLs: [URL], onPad: Bool) -> [Self] {
        var remaining = media ?? []
        var blocks: [Self] = []
        var lines: [String] = []
        var openFence: String?
        var hasMediaDirective = false

        func appendMarkdown() {
            let text = lines.joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !text.trimmingCharacters(in: .whitespaces).isEmpty { blocks.append(.markdown(text)) }
            lines.removeAll()
        }

        for line in markdown.components(separatedBy: "\n") {
            let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if let open = openFence {
                if text.hasPrefix(open), text.allSatisfy({ $0 == open.first }) { openFence = nil }
            } else if let marker = text.first, marker == "`" || marker == "~" {
                let fence = text.prefix(while: { $0 == marker })
                if fence.count >= 3 { openFence = String(fence) }
            } else if !line.hasPrefix("    "), !line.hasPrefix("\t"),
                      text.hasPrefix("[joodle:"), let delimiter = text.range(of: "]: #") {
                let directive = text[..<delimiter.lowerBound].dropFirst("[joodle:".count)
                if directive.hasPrefix("media ") {
                    hasMediaDirective = true
                    appendMarkdown()
                    let name = directive.dropFirst("media ".count).trimmingCharacters(in: .whitespaces)
                    if let index = remaining.firstIndex(where: { $0.id == name }) {
                        let item = remaining.remove(at: index)
                        let alt = text[delimiter.upperBound...]
                            .trimmingCharacters(in: .whitespaces)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                        if let variant = onPad ? item.ipad : item.iphone {
                            blocks.append(.media(variant, alt: alt))
                        }
                    }
                    continue
                }
                if directive.hasPrefix("badge ") {
                    appendMarkdown()
                    let title = directive.dropFirst("badge ".count).trimmingCharacters(in: .whitespaces)
                    if !title.isEmpty { blocks.append(.badge(title)) }
                    continue
                }
            }
            lines.append(line)
        }
        appendMarkdown()
        blocks = resolveMarkdownReferences(in: blocks)

        if media == nil && !hasMediaDirective {
            blocks += legacyURLs.map { .media(.init(url: $0, width: nil, height: nil), alt: "") }
        } else {
            blocks += remaining.compactMap { onPad ? $0.ipad : $0.iphone }.map { .media($0, alt: "") }
        }
        return blocks
    }

    private static func resolveMarkdownReferences(in blocks: [Self]) -> [Self] {
        let marker = "<!-- joodle-inline-\(UUID()) -->"
        var inserts: [Self] = []
        let markdown = blocks.map { block in
            if case let .markdown(text) = block { return text }
            inserts.append(block)
            return marker
        }.joined(separator: "\n\n")
        guard !markdown.isEmpty else { return [] }
        guard !inserts.isEmpty else { return [.markdown(markdown)] }
        let parts = MarkdownContent(markdown).renderMarkdown().components(separatedBy: marker)
        guard parts.count == inserts.count + 1 else { return blocks }
        return parts.enumerated().flatMap { index, part in
            let text = part.trimmingCharacters(in: .newlines)
            var result: [Self] = text.isEmpty ? [] : [.markdown(text)]
            if index < inserts.count { result.append(inserts[index]) }
            return result
        }
    }
}
