//
//  Lyrics.swift
//  Ownwave
//

import Foundation

/// A song's lyrics as the screens draw them: plain lines, or lines with the
/// second each starts at, some of them with their words' times. Times are
/// seconds into the song, the server's offset already applied.
struct Lyrics: Codable, Equatable {
  /// A word or syllable of a line with the trailing space that follows it,
  /// so a line's words joined are its text.
  struct Word: Codable, Equatable {
    let text: String
    let start: Double
    let end: Double

    /// How much of the word is lit at `position`, 0 to 1: in full at its
    /// end, and `sweep` after its start at the latest. A word's time runs to
    /// the next word's start, which says little about how long it is sung.
    func progress(at position: Double, within sweep: Double = .infinity) -> Double {
      let end = min(end, start + sweep)
      guard end > start else { return position >= start ? 1 : 0 }
      return min(max((position - start) / (end - start), 0), 1)
    }
  }

  struct Line: Codable, Equatable {
    let text: String
    /// Nil in plain lyrics.
    let start: Double?
    /// Empty where the server sent no usable word times for the line.
    let words: [Word]

    /// A heading such as "[Chorus]", which lyric sites put between verses;
    /// nil for a line that is sung.
    var section: String? {
      guard text.count > 2, text.hasPrefix("["), text.hasSuffix("]") else { return nil }
      return String(text.dropFirst().dropLast())
    }

    /// A pause between verses.
    var isBlank: Bool { text.allSatisfy(\.isWhitespace) }
  }

  let lines: [Line]
  let isSynced: Bool

  var hasWords: Bool { lines.contains { !$0.words.isEmpty } }

  /// The line sung at `position`: the last one that has started. Nil before
  /// the first line and in plain lyrics.
  func lineIndex(at position: Double) -> Int? {
    guard isSynced else { return nil }
    var low = 0
    var high = lines.count
    while low < high {
      let middle = (low + high) / 2
      if (lines[middle].start ?? 0) <= position { low = middle + 1 } else { high = middle }
    }
    return low > 0 ? low - 1 : nil
  }
}

extension Lyrics {
  /// The lyrics to show out of the forms the server has: the main text, not
  /// a translation or a pronunciation; with word times before line times
  /// before plain. Nil when no form has a line to show.
  static func pick(from entries: [LyricsList.Entry]) -> Lyrics? {
    entries
      .filter { $0.kind ?? "main" == "main" }
      .map(Lyrics.init)
      .filter { $0.lines.contains { !$0.isBlank } }
      .enumerated()
      // The server's order decides between two of a rank.
      .max { ($0.element.rank, -$0.offset) < ($1.element.rank, -$1.offset) }?
      .element
  }

  /// How much the form shows of when the song is sung.
  var rank: Int { hasWords ? 2 : isSynced ? 1 : 0 }

  init(_ entry: LyricsList.Entry) {
    guard entry.synced else {
      self.init(
        lines: entry.line.map { Line(text: $0.value, start: nil, words: []) }, isSynced: false)
      return
    }
    // A positive offset shows the lyrics sooner.
    let shift = -(entry.offset ?? 0)
    func seconds(_ milliseconds: Double) -> Double { max((milliseconds + shift) / 1000, 0) }

    // A line sung by several voices has a cue line for each, whose words
    // are only that voice's: such a line is highlighted whole.
    let cued = Dictionary(grouping: entry.cueLine ?? [], by: \.index).compactMapValues {
      $0.count == 1 ? $0[0] : nil
    }
    let timed = entry.line.enumerated().map { index, line in
      (index: index, line: line, start: seconds(line.start ?? 0))
    }
    // The server sorts by start; a file that does not is put in order.
    .sorted { ($0.start, $0.index) < ($1.start, $1.index) }

    self.init(
      lines: timed.enumerated().map { place, sung in
        let next = place + 1 < timed.count ? timed[place + 1].start : nil
        let end = sung.line.end.map(seconds) ?? next
        return Line(
          text: sung.line.value, start: sung.start,
          words: cued[sung.index].flatMap {
            Self.words(of: sung.line.value, cues: $0, seconds: seconds, lineEnd: end)
          } ?? [])
      }, isSynced: true)
  }

  /// How long the last word of the last line is sung where the server does
  /// not say: nothing follows it to end it.
  private static let lastWordLength = 0.5

  /// The line cut at its cues: each word runs from its first byte to the
  /// next word's, the first from the line's start and the last to its end.
  /// Nil when the cues are not about this text, out of order, or start
  /// inside a character.
  private static func words(
    of text: String, cues: LyricsList.Entry.CueLine, seconds: (Double) -> Double, lineEnd: Double?
  ) -> [Word]? {
    guard cues.value == text, !cues.cue.isEmpty else { return nil }
    let utf8 = text.utf8
    var cuts: [String.Index] = []
    for cue in cues.cue {
      guard cue.byteStart >= 0, cue.byteStart <= cue.byteEnd, cue.byteEnd < utf8.count,
        let cut = utf8.index(utf8.startIndex, offsetBy: cue.byteStart).samePosition(in: text),
        cuts.last.map({ $0 < cut }) ?? true
      else { return nil }
      cuts.append(cut)
    }
    cuts[0] = text.startIndex
    return cues.cue.enumerated().map { place, cue in
      let isLast = place + 1 == cuts.count
      let start = seconds(cue.start)
      let next = isLast ? lineEnd : seconds(cues.cue[place + 1].start)
      return Word(
        text: String(text[cuts[place]..<(isLast ? text.endIndex : cuts[place + 1])]),
        start: start,
        end: max(cue.end.map(seconds) ?? next ?? start + lastWordLength, start))
    }
  }
}
