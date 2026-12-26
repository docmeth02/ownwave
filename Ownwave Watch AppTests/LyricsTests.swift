import XCTest

#if canImport(Ownwave_Watch_App)
  @testable import Ownwave_Watch_App
#endif

final class LyricsTests: XCTestCase {
  private func entries(_ lyricsList: String) throws -> [LyricsList.Entry] {
    let json = #"{"subsonic-response":{"status":"ok","lyricsList":\#(lyricsList)}}"#
    let envelope = try JSONDecoder().decode(
      SubsonicEnvelope<LyricsList>.self, from: Data(json.utf8))
    return try envelope.payload { $0?.structuredLyrics ?? [] }
  }

  private func lyrics(_ lyricsList: String) throws -> Lyrics? {
    Lyrics.pick(from: try entries(lyricsList))
  }

  // Navidrome 0.64.2's answers, shortened.
  private static let plain =
    #"{"structuredLyrics":[{"displayArtist":"BABYMETAL","displayTitle":"KARATE","lang":"xxx","#
    + #""synced":false,"line":[{"value":"[Intro]"},{"value":"セイヤ セセセ セイヤ"},{"value":""}]}]}"#
  private static let synced =
    #"{"structuredLyrics":[{"displayArtist":"BABYMETAL","displayTitle":"METALI!!","lang":"xxx","#
    + #""synced":true,"line":[{"start":4910,"value":"よ！"},{"start":6980,"value":""},"#
    + #"{"start":9000,"value":"Next"}]}]}"#
  private static let worded =
    #"{"structuredLyrics":[{"kind":"main","lang":"xxx","synced":true,"#
    + #""line":[{"start":181110,"end":182810,"value":"No reason why"},"#
    + #"{"start":183660,"value":"I can't"}],"#
    + #""cueLine":[{"index":0,"start":181110,"end":182810,"value":"No reason why","cue":["#
    + #"{"start":181110,"end":181520,"byteStart":0,"byteEnd":2,"value":"No "},"#
    + #"{"start":181520,"end":182210,"byteStart":3,"byteEnd":9,"value":"reason "},"#
    + #"{"start":182210,"end":182810,"byteStart":10,"byteEnd":12,"value":"why"}]},"#
    + #"{"index":1,"value":"I can't","cue":["#
    + #"{"start":183660,"byteStart":0,"byteEnd":1,"value":"I "},"#
    + #"{"start":184000,"byteStart":2,"byteEnd":6,"value":"can't"}]}]}]}"#

  func testReadsTheServersAnswers() throws {
    let plain = try XCTUnwrap(lyrics(Self.plain))
    XCTAssertFalse(plain.isSynced)
    XCTAssertEqual(plain.lines.map(\.text), ["[Intro]", "セイヤ セセセ セイヤ", ""])
    XCTAssertNil(plain.lines[1].start)
    XCTAssertNil(plain.lineIndex(at: 10))

    let synced = try XCTUnwrap(lyrics(Self.synced))
    XCTAssertTrue(synced.isSynced)
    XCTAssertFalse(synced.hasWords)
    XCTAssertEqual(synced.lines.map(\.start), [4.91, 6.98, 9])

    let worded = try XCTUnwrap(lyrics(Self.worded))
    XCTAssertTrue(worded.hasWords)
    XCTAssertEqual(worded.lines[0].words.map(\.text), ["No ", "reason ", "why"])
    XCTAssertEqual(worded.lines[0].words.map(\.start), [181.11, 181.52, 182.21])
    XCTAssertEqual(worded.lines[0].words.map(\.end), [181.52, 182.21, 182.81])

    // A song without lyrics, and one whose only form is empty lines.
    XCTAssertNil(try lyrics("{}"))
    XCTAssertNil(try lyrics(#"{"structuredLyrics":[{"synced":false,"line":[{"value":" "}]}]}"#))
  }

  /// A word without an end lasts to the next word, the last one to the
  /// next line, and the last of the song half a second.
  func testWordsWithoutAnEndLastToWhatFollows() throws {
    let words = try XCTUnwrap(lyrics(Self.worded)).lines[1].words
    XCTAssertEqual(words.map(\.text), ["I ", "can't"])
    XCTAssertEqual(words.map(\.end), [184, 184.5])

    let two =
      #"{"structuredLyrics":[{"synced":true,"line":[{"start":1000,"value":"a b"},"#
      + #"{"start":5000,"value":"c"}],"cueLine":[{"index":0,"value":"a b","cue":["#
      + #"{"start":1000,"byteStart":0,"byteEnd":0,"value":"a"},"#
      + #"{"start":2000,"byteStart":2,"byteEnd":2,"value":"b"}]}]}]}"#
    XCTAssertEqual(try XCTUnwrap(lyrics(two)).lines[0].words.map(\.end), [2, 5])

    let word = Lyrics.Word(text: "a", start: 2, end: 4)
    XCTAssertEqual(word.progress(at: 1), 0)
    XCTAssertEqual(word.progress(at: 3), 0.5)
    XCTAssertEqual(word.progress(at: 9), 1)
    XCTAssertEqual(Lyrics.Word(text: "a", start: 2, end: 2).progress(at: 2), 1)
    // A word held to the next one is lit soon after its start all the same.
    XCTAssertEqual(word.progress(at: 2.5, within: 1), 0.5)
    XCTAssertEqual(word.progress(at: 3, within: 1), 1)
    XCTAssertEqual(word.progress(at: 3, within: 10), 0.5)
  }

  /// Cues count bytes, both ends included; a word takes the space after it.
  func testWordsAreCutByBytes() throws {
    func words(_ value: String, cueValue: String? = nil, _ cues: [(Int, Int)]) throws -> [String] {
      let cue = cues.enumerated().map {
        #"{"start":\#($0.offset * 1000),"byteStart":\#($0.element.0),"byteEnd":\#($0.element.1),"value":""}"#
      }.joined(separator: ",")
      let json =
        #"{"structuredLyrics":[{"synced":true,"line":[{"start":0,"value":"\#(value)"}],"#
        + #""cueLine":[{"index":0,"value":"\#(cueValue ?? value)","cue":[\#(cue)]}]}]}"#
      return try XCTUnwrap(lyrics(json)).lines[0].words.map(\.text)
    }
    // "セ" and "イ" are three bytes each.
    XCTAssertEqual(try words("セイ ヤ", [(0, 2), (3, 5), (7, 9)]), ["セ", "イ ", "ヤ"])
    // Text before the first cue goes with the first word.
    XCTAssertEqual(try words("(oh) yes", [(5, 7)]), ["(oh) yes"])
    // Inside a character, past the end, out of order: the line has no words.
    XCTAssertEqual(try words("セイ", [(0, 0), (1, 5)]), [])
    XCTAssertEqual(try words("ab", [(0, 0), (1, 2)]), [])
    XCTAssertEqual(try words("ab cd", [(3, 4), (0, 1)]), [])
    // One voice's part of a line sung by two.
    XCTAssertEqual(try words("ab cd", cueValue: "ab", [(0, 1)]), [])
  }

  func testALineWithTwoVoicesHasNoWords() throws {
    let cue = #"{"index":0,"value":"a","cue":[{"start":0,"byteStart":0,"byteEnd":0,"value":"a"}]}"#
    let json =
      #"{"structuredLyrics":[{"synced":true,"line":[{"start":0,"value":"a"}],"#
      + #""cueLine":[\#(cue),\#(cue)]}]}"#
    XCTAssertEqual(try XCTUnwrap(lyrics(json)).lines[0].words, [])
  }

  func testPicksTheMainTextInItsBestForm() throws {
    func entry(_ kind: String?, synced: Bool, text: String) -> String {
      let kind = kind.map { #""kind":"\#($0)","# } ?? ""
      let start = synced ? #""start":1000,"# : ""
      return #"{\#(kind)"synced":\#(synced),"line":[{\#(start)"value":"\#(text)"}]}"#
    }
    func picked(_ entries: String...) throws -> String? {
      try lyrics(#"{"structuredLyrics":[\#(entries.joined(separator: ","))]}"#)?.lines[0].text
    }
    XCTAssertEqual(
      try picked(
        entry(nil, synced: false, text: "plain"), entry("main", synced: true, text: "synced")),
      "synced")
    XCTAssertEqual(
      try picked(
        entry("translation", synced: true, text: "translated"),
        entry(nil, synced: false, text: "plain")),
      "plain")
    XCTAssertEqual(
      try picked(
        entry(nil, synced: true, text: "first"), entry(nil, synced: true, text: "second")),
      "first")
    XCTAssertNil(try picked(entry("pronunciation", synced: true, text: "romaji")))
  }

  func testTheLineSungIsTheLastThatStarted() throws {
    let lyrics = try XCTUnwrap(lyrics(Self.synced))
    XCTAssertNil(lyrics.lineIndex(at: 0))
    XCTAssertNil(lyrics.lineIndex(at: 4.9))
    XCTAssertEqual(lyrics.lineIndex(at: 4.91), 0)
    XCTAssertEqual(lyrics.lineIndex(at: 6.97), 0)
    XCTAssertEqual(lyrics.lineIndex(at: 7), 1)
    XCTAssertEqual(lyrics.lineIndex(at: 600), 2)
  }

  /// A positive offset shows the lyrics sooner; no time goes below zero. A
  /// file out of order is sorted.
  func testOffsetAndOrder() throws {
    func starts(offset: Int) throws -> [Double?] {
      let json =
        #"{"structuredLyrics":[{"synced":true,"offset":\#(offset),"line":["#
        + #"{"start":3000,"value":"b"},{"start":500,"value":"a"}]}]}"#
      return try XCTUnwrap(lyrics(json)).lines.map(\.start)
    }
    XCTAssertEqual(try starts(offset: 0), [0.5, 3])
    XCTAssertEqual(try starts(offset: 1000), [0, 2])
    XCTAssertEqual(try starts(offset: -1000), [1.5, 4])
  }

  func testSectionsAndPauses() {
    func line(_ text: String) -> Lyrics.Line { Lyrics.Line(text: text, start: nil, words: []) }
    XCTAssertEqual(line("[Chorus]").section, "Chorus")
    XCTAssertNil(line("[]").section)
    XCTAssertNil(line("[Oh] yes").section)
    XCTAssertTrue(line("").isBlank)
    XCTAssertTrue(line("  ").isBlank)
    XCTAssertFalse(line("♪").isBlank)
  }

  /// The kept answers of the first build with lyrics still read.
  func testKeptAnswersRead() throws {
    let found =
      #"{"askedAt":788918400,"lyrics":{"isSynced":true,"lines":[{"text":"a b","start":1.5,"#
      + #""words":[{"text":"a ","start":1.5,"end":2},{"text":"b","start":2,"end":3}]},"#
      + #"{"text":"","start":4,"words":[]}]}}"#
    let kept = try JSONDecoder().decode(LyricsStore.Kept.self, from: Data(found.utf8))
    XCTAssertEqual(kept.askedAt, Date(timeIntervalSinceReferenceDate: 788_918_400))
    XCTAssertEqual(kept.lyrics?.lines.first?.words.map(\.text), ["a ", "b"])
    XCTAssertEqual(kept.lyrics?.lineIndex(at: 5), 1)

    let none = try JSONDecoder().decode(
      LyricsStore.Kept.self, from: Data(#"{"askedAt":788918400}"#.utf8))
    XCTAssertEqual(none.answer, .noLyrics)
    let plain = try JSONDecoder().decode(
      LyricsStore.Kept.self,
      from: Data(
        #"{"askedAt":1,"lyrics":{"isSynced":false,"lines":[{"text":"a","words":[]}]}}"#.utf8))
    XCTAssertNil(plain.lyrics?.lines[0].start)
  }
}

/// The store against a made-up server.
@MainActor
final class LyricsStoreTests: XCTestCase {
  private final class Server {
    var answers: [String: Result<Lyrics?, Error>] = [:]
    var asked: [String] = []
    var isSignedIn = true
    var isReachable = true
    var isInFront = true
    var epoch = 0
    var downloaded: Set<String> = []
    var now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    /// Runs while a request is out.
    var meanwhile: () -> Void = {}
  }

  private struct Away: Error {}

  private static func text(_ line: String) -> Lyrics {
    Lyrics(lines: [Lyrics.Line(text: line, start: nil, words: [])], isSynced: false)
  }

  private func makeStore(_ server: Server) throws -> LyricsStore {
    LyricsStore(
      .init(
        folder: try makeTemporaryFolder().appendingPathComponent("Lyrics"),
        fetch: { id in
          server.asked.append(id)
          await Task.yield()
          server.meanwhile()
          return try (server.answers[id] ?? .failure(Away())).get()
        },
        isSignedIn: { server.isSignedIn },
        canReachServer: { server.isReachable },
        isInFront: { server.isInFront },
        sessionEpoch: { server.epoch },
        downloaded: { server.downloaded },
        now: { server.now }))
  }

  func testAnAnswerIsKeptAndShownWithoutTheServer() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("la"))
    XCTAssertNil(store.kept(for: "s"))

    let first = await store.lyrics(for: "s")
    XCTAssertEqual(first, .found(Self.text("la")))
    XCTAssertEqual(store.kept(for: "s"), first)

    // Fresh: not asked again. Old and offline: the kept one.
    let again = await store.lyrics(for: "s")
    server.now += LyricsStore.lyricsAge + 1
    server.isReachable = false
    let offline = await store.lyrics(for: "s")
    XCTAssertEqual([again, offline], [first, first])
    XCTAssertEqual(server.asked, ["s"])
  }

  func testAnOldAnswerIsAskedForAgain() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("plain"))
    _ = await store.lyrics(for: "s")

    server.now += LyricsStore.lyricsAge + 1
    server.answers["s"] = .success(Self.text("better"))
    let better = await store.lyrics(for: "s")
    XCTAssertEqual(better, .found(Self.text("better")))

    // The server fails: the kept answer stays and shows.
    server.now += LyricsStore.lyricsAge + 1
    server.answers["s"] = .failure(Away())
    let kept = await store.lyrics(for: "s")
    XCTAssertEqual(kept, better)
    XCTAssertEqual(server.asked.count, 3)
  }

  func testAMissStandsForAWeek() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(nil)
    let miss = await store.lyrics(for: "s")
    XCTAssertEqual(miss, .noLyrics)

    server.now += LyricsStore.lyricsAge + 1
    _ = await store.lyrics(for: "s")
    XCTAssertEqual(server.asked.count, 1)
    server.now += LyricsStore.missAge
    server.answers["s"] = .success(Self.text("found"))
    let found = await store.lyrics(for: "s")
    XCTAssertEqual(found, .found(Self.text("found")))
  }

  func testNothingKeptAndNoServer() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.isReachable = false
    let offline = await store.lyrics(for: "s")
    server.isReachable = true
    let failed = await store.lyrics(for: "s")
    XCTAssertEqual([offline, failed], [.unavailable, .unavailable])
    XCTAssertEqual(server.asked, ["s"])
    XCTAssertNil(store.kept(for: "s"))
  }

  /// A song the server does not know has no lyrics; any other failure the
  /// server reports is not an answer.
  func testAFailureTheServerReports() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["gone"] = .failure(SubsonicError(code: 70, message: nil))
    server.answers["denied"] = .failure(SubsonicError(code: 40, message: nil))
    let gone = await store.lyrics(for: "gone")
    let denied = await store.lyrics(for: "denied")
    XCTAssertEqual([gone, denied], [.noLyrics, .unavailable])
    XCTAssertEqual(store.kept(for: "gone"), .noLyrics)
    XCTAssertNil(store.kept(for: "denied"))
  }

  func testAnAnswerAfterALogoutIsNotKept() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("la"))
    server.meanwhile = { server.epoch += 1 }
    let answer = await store.lyrics(for: "s")
    XCTAssertEqual(answer, .unavailable)
    XCTAssertNil(store.kept(for: "s"))
  }

  /// Nor does the caller get what was kept for the account before.
  func testALogoutDuringARefreshShowsNothingKept() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("la"))
    _ = await store.lyrics(for: "s")

    server.now += LyricsStore.lyricsAge + 1
    server.meanwhile = {
      server.epoch += 1
      store.clear()
    }
    let answer = await store.lyrics(for: "s")
    XCTAssertEqual(answer, .unavailable)
  }

  /// A source that is down answers no lyrics or a lesser form: what is kept
  /// stays, and only a form as good replaces it.
  func testARefreshKeepsTheBetterLyrics() async throws {
    let synced = Lyrics(lines: [Lyrics.Line(text: "la", start: 1, words: [])], isSynced: true)
    let other = Lyrics(lines: [Lyrics.Line(text: "lo", start: 2, words: [])], isSynced: true)
    let plain = Self.text("la")
    XCTAssertEqual(LyricsStore.refreshed(synced, by: nil), synced)
    XCTAssertEqual(LyricsStore.refreshed(synced, by: plain), synced)
    XCTAssertEqual(LyricsStore.refreshed(synced, by: other), other)
    XCTAssertEqual(LyricsStore.refreshed(plain, by: synced), synced)
    XCTAssertEqual(LyricsStore.refreshed(nil, by: plain), plain)
    XCTAssertNil(LyricsStore.refreshed(nil, by: nil))

    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(synced)
    _ = await store.lyrics(for: "s")
    server.now += LyricsStore.lyricsAge + 1
    server.answers["s"] = .success(nil)
    let refreshed = await store.lyrics(for: "s")
    XCTAssertEqual(refreshed, .found(synced))
    // The miss still counts as asked: not again within the day.
    _ = await store.lyrics(for: "s")
    XCTAssertEqual(server.asked.count, 2)
  }

  /// The next account's request is its own, not the one still out for the
  /// account before.
  func testALogoutDropsTheRequestsUnderWay() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("la"))
    var next: LyricsStore.Answer?
    server.meanwhile = {
      server.meanwhile = {}
      server.epoch += 1
      store.clear()
      Task { next = await store.lyrics(for: "s") }
    }
    let first = await store.lyrics(for: "s")
    await settle { next != nil }
    XCTAssertEqual(first, .unavailable)
    XCTAssertEqual(next, .found(Self.text("la")))
    XCTAssertEqual(server.asked, ["s", "s"])
  }

  func testTwoCallersShareOneRequest() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.answers["s"] = .success(Self.text("la"))
    async let first = store.lyrics(for: "s")
    async let second = store.lyrics(for: "s")
    let answers = await [first, second]
    XCTAssertEqual(answers, [.found(Self.text("la")), .found(Self.text("la"))])
    XCTAssertEqual(server.asked, ["s"])
  }

  func testDownloadsAreAskedOnceEach() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.downloaded = ["a", "b", "c"]
    server.answers = ["a": .success(Self.text("a")), "c": .success(nil)]
    _ = await store.lyrics(for: "a")

    // "b" fails and is left; the run goes on to "c".
    store.fillDownloads()
    await settle { server.asked.count == 3 }
    XCTAssertEqual(server.asked, ["a", "b", "c"])
    await settle { store.kept(for: "c") != nil }
    XCTAssertEqual(store.kept(for: "c"), .noLyrics)

    // The one that failed is not asked at every wake; showing it asks, and
    // a later run has nothing left.
    server.answers["b"] = .success(Self.text("b"))
    store.fillDownloads()
    await settle { !store.isFilling }
    XCTAssertEqual(server.asked, ["a", "b", "c"])
    let shown = await store.lyrics(for: "b")
    XCTAssertEqual(shown, .found(Self.text("b")))
    store.fillDownloads()
    await settle { !store.isFilling }
    XCTAssertEqual(server.asked, ["a", "b", "c", "b"])
  }

  func testDownloadsWaitForTheServerTheFrontAndTheLogin() async throws {
    let server = Server()
    let store = try makeStore(server)
    server.downloaded = ["a"]
    server.answers["a"] = .success(Self.text("a"))

    for hold: ReferenceWritableKeyPath<Server, Bool> in [\.isInFront, \.isReachable, \.isSignedIn] {
      server[keyPath: hold] = false
      store.fillDownloads()
      XCTAssertTrue(store.isFilling)
      await settle { !store.isFilling }
      server[keyPath: hold] = true
    }
    XCTAssertEqual(server.asked, [])

    store.fillDownloads()
    await settle { store.kept(for: "a") != nil }
    XCTAssertEqual(server.asked, ["a"])
  }

  func testFileNamesHoldAnyId() {
    for id in ["53iPLdwifIBIDQflPCrcB4", "a/b", "..", "ä b.json"] {
      let name = LyricsStore.fileName(id)
      XCTAssertFalse(name.contains("/"))
      XCTAssertEqual(LyricsStore.songId(fileName: name), id)
    }
    XCTAssertNil(LyricsStore.songId(fileName: ".DS_Store"))
    // A Mac's volume does not tell names apart by their case.
    XCTAssertNotEqual(
      LyricsStore.fileName("Ab").lowercased(), LyricsStore.fileName("aB").lowercased())
  }
}
