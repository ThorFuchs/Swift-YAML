// SPDX-License-Identifier: Apache-2.0
import JSON
import Testing
import YAML

struct EntriesTests {
    @Test("a valid mapping gives the values of parse, the source texts and lines")
    func valid() throws {
        let text = "title: Äther\nnumber: 007\nversion: 1.10\ntags: [a, 1.0]\nnested:\n  a: 1\nempty:\nsame: &x hi\nagain: *x\n"
        let read = try YAMLParser().parseEntries(text)
        #expect(read.errors.isEmpty)
        #expect(read.value == (try YAMLParser().parse(text)))
        #expect(read["number"]?.text == "007")
        #expect(read["version"]?.text == "1.10")
        #expect(read["tags"]?.itemTexts == ["a", "1.0"])
        #expect(read["nested"]?.text == nil && read["nested"]?.itemTexts == nil)
        #expect(read["again"]?.text == nil && read["again"]?.value == .string("hi"))
        #expect(read.entries.map(\.line) == [1, 2, 3, 4, 5, 7, 8, 9])
    }

    @Test("a broken entry is reported at its line and the others are kept")
    func recovery() throws {
        let read = try YAMLParser().parseEntries("title: A\nfoo: [1, 2\nbad: a: b\nlist:\n- x\n- y\nprose\ntitle: B\nlang: de\n")
        #expect(read.entries.map(\.key) == ["title", "list", "lang"])
        #expect(read["title"]?.text == "A")
        #expect(read["list"]?.itemTexts == ["x", "y"])
        #expect(read.errors.map(\.code) == [.syntax, .syntax, .expectedMapping, .duplicateKey])
        #expect(read.errors.map(\.line) == [2, 3, 7, 8])
        #expect(read.value.objectValue?.count == 3)
    }

    @Test("recovery keeps explicit keys, comments, indented roots, block scalars and CR line breaks intact")
    func recoveryBoundaries() throws {
        func read(_ text: String) throws -> YAMLEntries { try YAMLParser().parseEntries(text) }
        let explicit = try read("? a\n: 1\nbad: a: b\n")
        #expect(explicit.value == (try json(#"{"a":1}"#)))
        #expect(explicit.errors.map(\.line) == [3])

        let indented = try read("  a: 1\n  bad: a: b\n  c:\n    d: 2\n")
        #expect(indented.value == (try json(#"{"a":1,"c":{"d":2}}"#)))
        #expect(indented.errors.map(\.line) == [2])

        let block = try read("bad: a: b\n# note\nabstract: |\n  one\n\n  title: no\nlast: x\n")
        #expect(block.value == (try json(#"{"abstract":"one\n\ntitle: no\n","last":"x"}"#)))
        #expect(block.entries.map(\.line) == [3, 7])

        for lineBreak in ["\r", "\r\n"] {
            let read = try read("\u{FEFF}a: 1\nbad: a: b\nc: 2\n".replacing("\n", with: lineBreak))
            #expect(read.entries.map(\.line) == [1, 3])
            #expect(read.errors.map(\.line) == [2])
        }
    }

    @Test("recovery accepts document markers around one document and rejects a second one")
    func recoveryMarkers() throws {
        let read = try YAMLParser().parseEntries("%YAML 1.2\n# note\n---\na: 1\nbad: a: b\n...\n# end\n")
        #expect(read.entries.map(\.line) == [4])
        #expect(read.errors.map(\.line) == [5])
        for text in ["a: 1\n---\nb: 2\n", "bad: a: b\n---\nb: 2\n", "bad: a: b\n...\nb: 2\n"] {
            #expect(throws: YAMLError.self) { try YAMLParser().parseEntries(text) }
            do { _ = try YAMLParser().parseEntries(text) } catch { #expect(error.code == .multipleDocuments) }
        }
    }

    @Test("limits count for the whole document, broken entries included, and are never recovered from")
    func limits() {
        let broken = String(repeating: "bad: [a, b: c: d\n", count: 4)
        for text in ["bad: a: b\na: 1\nb: 2\nc: 3\nd: 4\n", broken, String(repeating: "@\n", count: 8)] {
            do {
                _ = try YAMLParser(limits: YAMLLimits(maxNodes: 6)).parseEntries(text)
                Issue.record("expected an error for \(text)")
            } catch {
                #expect(error.code == .nodeLimitExceeded)
            }
        }
    }

    #if !os(WASI)  // needs a second thread
    @Test("a parse cancelled at any moment fails with cancelled")
    func cancellation() async throws {
        // The sizes make the cancellation also reach the checks inside Swift-JSON.
        for size in [1, 40, 400, 4_000] {
            let text = (0..<size).map { "k\($0): \($0)\n" }.joined()
            let task = Task { () -> YAMLError.Code in
                while true {
                    do throws(YAMLError) { _ = try YAMLParser().parse(text) } catch { return error.code }
                }
            }
            try await Task.sleep(for: .milliseconds(5))
            task.cancel()
            #expect(await task.value == .cancelled)
        }
    }
    #endif

    @Test("empty documents have no entries")
    func empty() throws {
        for text in ["", "# note\n", "---\n", "~"] {
            #expect(try YAMLParser().parseEntries(text).entries.isEmpty)
        }
    }
}
