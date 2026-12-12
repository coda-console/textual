# Progressive rendering

Pass the complete available document to `StructuredText`. Advance
`.textual.revealCharacters(_:)` in Swift characters of the **parsed content**.
Keep the markup key stable during those steps, including when supplying a
pre-parsed value through `MarkupParser`. Change the key when the parsed value
changes. Pass `nil` to show all received text.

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

## Appending to a reply

Keep the same mounted view for a reply and pass the latest available input.
The stream lifetime and the reveal count are independent.

```swift
StructuredText(markdown: receivedMarkdown)
  .textual.streamingMarkdown(turnIsOpen || stillRevealing, isMeasuring: measuring)
  .textual.revealCharacters(visibleCharacters)
```

- Keep the stream active across pauses. A count of `nil` can simply mean that
  the reader has caught up. End the stream when input and reveal have both
  stopped, including when keeping a cancelled or interrupted reply.
- While active, the newest line appears immediately in the base style. The
  tokenizer reads complete lines in context. Already painted bytes keep their
  color, even when Prism reclassifies a multiline token. A first or single
  line may stay plain until the next line, a following block or the final pass.
  A following block confirms the previous block's last line, including in lists.
- While a block is growing, snapshots require about one eighth of the
  previous byte count in additional complete lines. This bounds the total
  input to Prism as a block grows. The view keeps a painted prefix and at most
  one compatible pending request. New text remains visible while it finishes.
- Live highlights change color only. The final pass applies the entire theme
  to the complete block, including font changes and corrections for unresolved
  syntax. A custom font that changes glyph widths can change final wrapping.
  Static callers get the full theme by default.
- Use `isMeasuring: true` on hidden copies. They share live code metrics and
  skip tokenization. Supply the same attachment sizes or placeholders to the
  visible view and its copies when available. Loading an image of previously
  unknown size can change its paragraph's height.

A changed Markdown source still goes through the supplied parser. Delimiters,
reference definitions, a new widest table cell or an extra digit in a list can
legitimately change layout. The renderer keeps current parser semantics and
uses the final width, style and content for each reveal step. Append-only
highlight reuse requires the same language, theme, environment, presentation
intent and byte prefix. Use a new view identity for a different reply.

### Coda integration

In the Mac and iOS clients, apply the modifier to the `StructuredText` inside
`ReplyRevealText`, including the copies identified by its `measuring` argument.
Keep the visible child mounted under the same parent across the caught-up
and revealing states. Switching between two SwiftUI branches recreates its
local highlight state. Pass the actual turn lifetime down to this view.
A caret can disappear inside code and tables while the turn remains open.

When using `ParsedConversationText`, keep the existing markup revision policy.
A revision identifies the supplied attributed content, including highlights
and restored attachments. Advancing the reveal count alone reuses that
revision. Give each truncated measurement copy its own revision. The Mac
package and the iOS project both resolved Textual at `fcd6a08` in Coda
`dd0c57993`. Update both pins to a revision containing this API before using
the modifier.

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

### Streaming code comparison

Run the opt-in Mac host benchmark alone in Release. For the baseline, copy
`Tests/TextualTests/StreamBenchmark.swift` to a checkout of `9abb395` and remove
its `.textual.streamingMarkdown(streaming)` line.

```sh
TEXTUAL_BENCHMARK=1 swift test -c release --filter StreamBenchmark
TEXTUAL_BENCHMARK=1 swift test -c release --filter StreamingHighlightTests
```

The host starts with 32 Swift lines containing Chinese text and emoji. It
appends 420 characters of escaped strings and multiline comments, one at a
time. It checks the first 92 × 16 points against the highlighted reference
immediately after each update and again after a 10 ms pacing interval. Each
run verifies that the initial highlighting actually changed those pixels.

Three-run medians on arm64 macOS 27.2.1 with Swift 6.4.2 were as follows.

| Measure | 9abb395 | Stream active |
| --- | ---: | ---: |
| First-line samples differing from reference, out of 840 | 420 | 0 |
| Process CPU time including drawing, tokenization and finish | 8,043 ms | 4,371 ms |
| Synchronous view update and first layout per append | 4.52 ms | 7.33 ms |
| Peak test process RSS | 90.83 MiB | 90.06 MiB |

Retaining styled text costs more in the first layout. The baseline first
lays out plain text and subsequently repaints the block. CPU time includes
both passes and the sampling work. The RSS difference is small enough to
treat as process variation. These are host measurements, with no device
frame-rate or app memory guarantee.

For a control, 13 paired runs of `RevealBenchmark` on the same versions
produced the same checksum and 107 lines for the mixed paragraph. The
separate 40-frame text-only drawing test took 37.43 ms and 36.00 ms
respectively at the median. Peak RSS was 77.00 and 77.23 MiB. Run-to-run
variation was larger than either difference.

The separate deterministic Prism test completes each request before taking
the next step. Its 992-byte Swift input includes unterminated strings,
escapes, comments, CJK and emoji. The full-input column sums every available
prefix before cancellation. The live columns count actual submitted work.

| Batches | Full input, bytes | Live calls | Live bytes |
| --- | ---: | ---: | ---: |
| 912 single characters | 453,680 | 19 | 6,144 |
| 98 seeded batches of 1–17 characters | 48,916 | 19 | 6,153 |

Both streams then make one final 992-byte pass. Tests compare every painted
prefix across appends and check the final attributed result against a
one-shot highlight. `RevealLayoutTests` checks absolute line rectangles,
height, table and list offsets and live measurement copies.
