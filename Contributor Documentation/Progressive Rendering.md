# Progressive rendering

Pass the complete available document to `StructuredText`. Advance
`.textual.revealCharacters(_:)` in Swift characters of the **parsed content**.
Keep the markup key stable during those steps, including when supplying a
pre-parsed value through `MarkupParser`. Change the key when the parsed value
changes. Pass `nil` to finish.

With the same content, style and width, hidden glyphs still take up space.
Appending Markdown can change the parse, line breaks and height, especially in
an open paragraph or table. The caller controls pacing, scrolling and how much
height to expose. Reserve stable block identities when updating a reply.

SwiftUI may restart glyph indices after a hard paragraph break. A caret
overlay can use the line boundaries in layout order, including when searching
backwards. The single-boundary helper remains available for single paragraphs.

```swift
let ends = layout.textualRevealEnds(count)
for (line, end) in zip(layout, ends).reversed() {
  for run in line.reversed() {
    for slice in run.reversed() {
      if let end, !slice.characterIndices.contains(where: { $0 < end }) { continue }
      // This slice is visible.
    }
  }
}
```

## Measuring changes

On a Mac, run the benchmark alone in a Release build. Run each version three
times on the same machine and compare medians. To reproduce the baseline, copy
only `Tests/TextualTests/RevealBenchmark.swift` into a checkout of `fcd6a08`.

```sh
TEXTUAL_BENCHMARK=1 swift test -c release --filter RevealBenchmark
```

The microbenchmarks use a 5,440-character mixed paragraph and a separate
plain-text sample. The frame measurement updates an eight-paragraph Markdown
view 40 times and draws into a reused bitmap. RSS is the peak of the entire
test process. Neither the timing nor RSS measures the Coda app or device GPU.
Avoid absolute timing assertions in CI. Run `RevealLayoutTests` for host
geometry and pixel checks and `TextRevealTests` for character mapping.

### Sample comparison

On arm64 macOS 27.2.1 with Swift 6.4.2, the same Release benchmark gave the
following three-run medians. The mixed paragraph occupied 107 lines. Timings
are totals for the indicated operations.

| Operation | fcd6a08 | With progressive rendering changes |
| --- | ---: | ---: |
| Build 100 plain character maps | 1.69 ms | 1.70 ms |
| Build 100 mixed character maps | 1.49 ms | 8.35 ms |
| 2,000 character / UTF-16 round trips | 706.20 ms | 0.073 ms |
| 2,000 completed-fragment checks | 25.28 ms | 0.003 ms |
| 500 layout boundary queries | 123.05 ms | 1.16 ms |
| 40 frames including bitmap drawing | 65.80 ms | 30.53 ms |
| Peak process RSS | 76.78 MiB | 77.06 MiB |

The mixed map costs about 69 µs more to build once. Storage grows with
multi-unit graphemes, multi-character attachments and hard breaks. Repeated
queries reuse that map. The small RSS difference is within process variation.

Both versions kept the first paragraph's line rectangles stable across four
batches (six reveal states per batch). The baseline exposed later lines early
after hard breaks and reused table cell offsets. The updated renderer kept
completed lines visible, matched the ordinary final bitmap's dark pixels and
gave all four cells distinct offsets.
