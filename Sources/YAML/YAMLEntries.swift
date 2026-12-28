// SPDX-License-Identifier: Apache-2.0
import JSON

/// The top-level entries of one mapping, with the entries that could not be read reported.
///
/// ``YAMLParser/parseEntries(_:)-([UInt8])`` returns it for files that people write by hand, such as the
/// metadata of a document: one broken entry does not hide the others.
public struct YAMLEntries: Sendable, Equatable {
    /// One `key: value` entry.
    public struct Entry: Sendable, Equatable {
        /// The key.
        public let key: String
        /// The exact value, as ``YAMLParser/parse(_:)-([UInt8])`` returns it.
        public let value: JSON
        /// The text of a scalar value after quotes, escapes and folding but before its type is
        /// resolved: `007` and `1.10` where ``value`` is the number. Nil for a sequence, a mapping
        /// and an alias.
        public let text: String?
        /// The texts of the items when the value is a sequence of scalars only, else nil.
        public let itemTexts: [String]?
        /// The 1-based line of the key.
        public let line: Int
    }

    /// The entries that were read, in source order.
    public let entries: [Entry]
    /// Why entries are missing, in source order. Empty when the whole document is valid.
    public let errors: [YAMLError]
    /// All ``entries`` as one object.
    public let value: JSON

    /// The entry with exactly this key.
    public subscript(key: String) -> Entry? { entries.first { $0.key.utf8.elementsEqual(key.utf8) } }
}

extension YAMLParser {
    /// Parses one document whose root is a mapping, and keeps the valid entries of an invalid one.
    ///
    /// A valid document gives the same values as ``parse(_:)-([UInt8])``. When that fails, each top-level
    /// entry is parsed by itself. An entry that is still invalid is left out and reported in
    /// ``YAMLEntries/errors``. So is an entry that repeats a key, and one with an alias, whose anchor
    /// is in another entry. An empty document has no entries.
    ///
    /// - Throws: `YAMLError` when the document is valid but its root is not a mapping, when there is more
    ///   than one document, when a limit is exceeded, and when the task is cancelled. The limits count
    ///   for the whole document.
    public func parseEntries(_ bytes: [UInt8]) throws(YAMLError) -> YAMLEntries {
        do throws(YAMLError) {
            var usage = Usage()
            switch try readEntries(bytes, usage: &usage) {
            case .none, .null: return try collect([], errors: [])
            case .entries(let entries): return try collect(entries, errors: [])
            case .other(let mark): throw YAMLError(.expectedMapping, "expected a mapping at the top level", at: mark)
            }
        } catch {
            guard error.concernsOneEntry else { throw error }
        }
        return try recoverEntries(bytes)
    }

    /// Parses UTF-8 text. See ``parseEntries(_:)-([UInt8])``.
    public func parseEntries(_ text: String) throws(YAMLError) -> YAMLEntries {
        try parseEntries(Array(text.utf8))
    }

    private enum Root {
        case none
        case null(Mark)
        case entries([YAMLEntries.Entry])
        case other(Mark)
    }

    private func readEntries(_ bytes: [UInt8], usage: inout Usage) throws(YAMLError) -> Root {
        let roots = try parseNodes(bytes, usage: &usage)
        guard roots.count <= 1 else {
            throw YAMLError(.multipleDocuments, "expected a single document, found \(roots.count)", at: roots[1].mark)
        }
        guard let root = roots.first else { return .none }
        var converter = Converter(limits: limits, usage: usage)
        defer { usage = converter.usage }
        let json = try converter.convert(root)
        if case .null = json { return .null(root.mark) }
        guard case .object(let object) = json, case .mapping(let pairs) = root.kind else { return .other(root.mark) }
        // The converter keeps the members in source order and refuses a repeated key.
        return .entries(zip(pairs, object).map { pair, member in
            YAMLEntries.Entry(key: member.key.string, value: member.value, text: Self.text(of: pair.value),
                              itemTexts: Self.itemTexts(of: pair.value), line: pair.key.mark.line + 1)
        })
    }

    private static func text(of node: Node) -> String? {
        if case .scalar(let text, _) = node.kind { text } else { nil }
    }

    private static func itemTexts(of node: Node) -> [String]? {
        guard case .sequence(let items) = node.kind else { return nil }
        let texts = items.compactMap(text(of:))
        return texts.count == items.count ? texts : nil
    }

    private func recoverEntries(_ bytes: [UInt8]) throws(YAMLError) -> YAMLEntries {
        var entries: [YAMLEntries.Entry] = []
        var errors: [YAMLError] = []
        var seen = Set<JSONKey>()
        var usage = Usage()
        for part in try topLevelParts(bytes) {
            do throws(YAMLError) {
                switch try readEntries(Array(bytes[part.range]), usage: &usage) {
                case .none: continue
                case .null(let mark), .other(let mark):
                    throw YAMLError(.expectedMapping, "expected a 'key: value' entry", at: mark)
                case .entries(let read):
                    for entry in read {
                        let line = entry.line + part.firstLine
                        if seen.insert(JSONKey(entry.key)).inserted {
                            entries.append(YAMLEntries.Entry(key: entry.key, value: entry.value, text: entry.text,
                                                             itemTexts: entry.itemTexts, line: line))
                        } else {
                            errors.append(YAMLError(.duplicateKey, "duplicate mapping key \"\(entry.key)\"", line: line, column: 1))
                        }
                    }
                }
            } catch {
                guard error.concernsOneEntry || error.code == .expectedMapping else {
                    throw error.shifted(byLines: part.firstLine)
                }
                // An entry that ends too early fails on the line after it; report the entry instead.
                errors.append(error.line > part.lineCount
                    ? YAMLError(error.code, error.message, line: part.firstLine + 1, column: 1)
                    : error.shifted(byLines: part.firstLine))
            }
        }
        return try collect(entries, errors: errors)
    }

    private func collect(_ entries: [YAMLEntries.Entry], errors: [YAMLError]) throws(YAMLError) -> YAMLEntries {
        let members = entries.map { JSONMember(JSONKey($0.key), value: $0.value) }
        return YAMLEntries(entries: entries, errors: errors,
                           value: .object(try Converter(limits: limits).object(members, at: .start)))
    }

    /// The lines of one top-level entry. `firstLine` is 0-based.
    private struct Part {
        var range: Range<Int>
        var firstLine: Int
        var lineCount: Int
    }

    /// Splits the only document of `bytes` at every line that can start an entry.
    private func topLevelParts(_ bytes: [UInt8]) throws(YAMLError) -> [Part] {
        var parts: [Part] = []
        var start = 0, startLine = 0
        var indent: Int?  // of the first entry
        var isPrologue = true  // only blank lines, comments and directives so far
        var isEnded = false
        var lineStart = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        var line = 0

        func finishPart(at end: Int) throws(YAMLError) {
            guard end > start else { return }
            // Every entry has nodes, so this also bounds the number of errors.
            guard parts.count < limits.maxNodes else {
                throw YAMLError(.nodeLimitExceeded, "more than \(limits.maxNodes) nodes", line: startLine + 1, column: 1)
            }
            parts.append(Part(range: start..<end, firstLine: startLine, lineCount: line - startLine))
        }

        while lineStart < bytes.count {
            var end = lineStart
            while end < bytes.count, bytes[end] != 0x0A, bytes[end] != 0x0D { end += 1 }
            var next = min(end + 1, bytes.count)
            if end + 1 < bytes.count, bytes[end] == 0x0D, bytes[end + 1] == 0x0A { next += 1 }
            let content = bytes[lineStart..<end]
            let spaces = content.prefix { $0 == 0x20 }.count
            let first = content.dropFirst(spaces).first

            if first == nil || first == 0x23 {
                // A blank line or a comment belongs to the entry before it.
            } else if Self.isMarker(content, 0x2D) {
                guard isPrologue else {
                    throw YAMLError(.multipleDocuments, "expected a single document", line: line + 1, column: 1)
                }
                isPrologue = false
                // Keep what follows on the same line, such as `--- {a: 1}`.
                let rest = content.dropFirst(3).allSatisfy { $0 == 0x20 || $0 == 0x09 }
                (start, startLine) = rest ? (next, line + 1) : (lineStart, line)
            } else if Self.isMarker(content, 0x2E) {
                if !isEnded { try finishPart(at: lineStart) }
                (isPrologue, isEnded) = (false, true)
            } else if isEnded {
                throw YAMLError(.multipleDocuments, "expected a single document", line: line + 1, column: 1)
            } else if !(isPrologue && content.first == 0x25) {
                isPrologue = false
                if let indent, spaces <= indent, !Self.continuesEntry(content.dropFirst(spaces)) {
                    try finishPart(at: lineStart)
                    (start, startLine) = (lineStart, line)
                }
                indent = indent ?? spaces
            }
            lineStart = next
            line += 1
        }
        if !isEnded { try finishPart(at: bytes.count) }
        return parts
    }

    /// Whether a line starts with `---` or `...` as a document marker.
    private static func isMarker(_ line: ArraySlice<UInt8>, _ character: UInt8) -> Bool {
        guard line.count >= 3, line.prefix(3).allSatisfy({ $0 == character }) else { return false }
        return isBlankOrEnd(line.dropFirst(3).first)
    }

    /// Whether a line at the indentation of the entries belongs to the entry before it: a sequence item,
    /// the value of an explicit key, a tab or the end of a flow collection.
    private static func continuesEntry(_ line: ArraySlice<UInt8>) -> Bool {
        switch line.first {
        case 0x09, 0x5D, 0x7D: true
        case 0x2D, 0x3A: isBlankOrEnd(line.dropFirst().first)
        default: false
        }
    }

    private static func isBlankOrEnd(_ byte: UInt8?) -> Bool { byte == nil || byte == 0x20 || byte == 0x09 }
}

extension YAMLError {
    /// Whether other entries of the same mapping can still be read. Limits and cancellation end the call.
    fileprivate var concernsOneEntry: Bool {
        switch code {
        case .invalidEncoding, .syntax, .duplicateKey, .nonStringKey, .unsupportedTag, .invalidTaggedValue,
            .nonFiniteNumber, .numberOutOfRange, .undefinedAlias:
            true
        default: false
        }
    }
}
