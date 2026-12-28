# Frontmatter

Split and parse YAML frontmatter at the start of a Markdown file.

## Overview

A file has frontmatter only when its first line is `---`. An optional UTF-8 byte order
mark before it is allowed. The frontmatter ends at the next line that is `---`. Fence
lines may have trailing spaces or tabs, and line endings may be LF or CRLF.

```markdown
---
title: Hello
tags: [a, b]
---
# Heading
```

``YAMLParser/parseFrontmatter(_:)`` splits and parses in one step:

```swift
let file = Array(markdown.utf8)
if let front = try YAMLParser().parseFrontmatter(file) {
    front.data           // {"title": "Hello", "tags": ["a", "b"]}
    front.body           // the bytes of "# Heading\n"
    front.bodyStartLine  // 5
} else {
    // No frontmatter; the whole file is body.
}
```

- A file without an opening fence returns `nil`.
- An empty frontmatter block parses to `.null`.
- An opening fence with no closing fence is
  ``YAMLError/Code-swift.enum/unterminatedFrontmatter``. The parser never guesses where
  the body starts.
- Error positions from ``YAMLParser/parseFrontmatter(_:)`` refer to lines of the whole
  file.

To only split the file, without parsing the YAML, use ``YAMLFrontmatter/split(_:)``.

## Keep valid entries when one is broken

People write frontmatter by hand, and one typing error should not hide the title.
``YAMLParser/parseEntries(_:)-([UInt8])`` reads the top-level entries one by one when the
document as a whole is invalid:

```swift
let read = try YAMLParser().parseEntries("title: Guide\nversion: 1.10\ntags: [a, b\n")
read["title"]?.value     // .string("Guide")
read["version"]?.value   // .number(1.1)
read["version"]?.text    // "1.10", as written
read.errors              // one syntax error at line 3
```

- For a valid document, ``YAMLEntries/value`` equals the result of
  ``YAMLParser/parse(_:)-([UInt8])`` and ``YAMLEntries/errors`` is empty.
- Recovery never guesses a value. A broken entry is missing from ``YAMLEntries/entries``
  and reported in ``YAMLEntries/errors``.
- For a repeated key the first entry is kept.
- In recovery, an entry whose alias refers to an anchor in another entry is reported too.
- A second document, an exceeded limit and cancellation still throw.

Lines count from the start of the input. Add ``YAMLFrontmatter/yamlStartLine`` minus one, or
use ``YAMLError/shifted(byLines:)``, to get lines of the whole file.
