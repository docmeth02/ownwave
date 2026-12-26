//
//  LyricsStore.swift
//  Ownwave
//

import Combine
import Foundation

/// Songs' lyrics, asked from the server once and kept on the device, so a
/// song shows them again at once and without the server. Each answer is one
/// small file, "no lyrics" included. Downloaded songs get theirs in the
/// background, one at a time: the server's lyrics plugin goes out to its
/// sources at the first request for a song.
@MainActor
final class LyricsStore {
  static let shared = LyricsStore(.live)

  enum Answer: Equatable {
    case found(Lyrics)
    /// The server has none for the song.
    case none
    /// Nothing is kept and the server could not be asked.
    case unavailable
  }

  /// What the server last said about a song.
  struct Kept: Codable, Equatable {
    /// Nil when it had no lyrics.
    var lyrics: Lyrics?
    var askedAt: Date

    var answer: Answer { lyrics.map(Answer.found) ?? .none }
  }

  struct Environment {
    var folder: URL
    /// Throws a `SubsonicError` when the server answered with a failure.
    var fetch: (_ songId: String) async throws -> Lyrics?
    var isSignedIn: () -> Bool
    var canReachServer: () -> Bool
    var isInFront: () -> Bool
    var sessionEpoch: () -> Int
    /// Media ids of the downloaded songs whose files are here.
    var downloaded: () -> Set<String>
    var now: () -> Date
  }

  /// Kept lyrics are asked for again after a day, so a better form the
  /// server has since found (line times for a plain text) replaces them.
  static let lyricsAge: TimeInterval = 86_400
  /// A miss costs the server a round of its sources, so it stands longer.
  static let missAge: TimeInterval = 7 * 86_400

  private let environment: Environment
  private var asking: [String: Task<Answer?, Never>] = [:]
  private var fill: Task<Void, Never>?
  /// A reason to look at the downloads came up; one during a run starts
  /// another after it.
  private var isFillWanted = false
  private var isFolderFlagged = false
  private var observers: Set<AnyCancellable> = []

  init(_ environment: Environment) {
    self.environment = environment
  }

  /// Follows what brings lyrics for downloaded songs within reach: a
  /// finished download, the app coming to the front, the server answering
  /// again, a sign-in. A logout removes every kept answer.
  func start() {
    let wake: @MainActor () -> Void = { [weak self] in self?.fillDownloads() }
    // An album's songs finish one after another.
    DownloadSession.shared.downloadFinished
      .debounce(for: .seconds(5), scheduler: DispatchQueue.main)
      .sink { _ in wake() }.store(in: &observers)
    NotificationCenter.default.publisher(for: AppPlatform.didBecomeActive)
      .receive(on: DispatchQueue.main)
      .sink { _ in wake() }.store(in: &observers)
    ConnectivityMonitor.shared.canReachServerChanges.filter { $0 }
      .receive(on: DispatchQueue.main)
      .sink { _ in wake() }.store(in: &observers)
    SessionEvents.onLogin(wake)
    SessionEvents.onLogout { [weak self] in self?.clear() }
    wake()
  }

  /// The kept answer, whatever its age; nil when the song was never asked.
  func kept(for songId: String) -> Answer? {
    file(songId).load()?.answer
  }

  /// The song's lyrics: the kept answer while it is fresh or the server
  /// cannot be asked, else the server's, which is kept.
  func lyrics(for songId: String) async -> Answer {
    let kept = file(songId).load()
    let canAsk = environment.canReachServer()
    if let kept, !canAsk || Self.isFresh(kept, now: environment.now()) { return kept.answer }
    guard canAsk else { return .unavailable }
    return await ask(songId) ?? kept?.answer ?? .unavailable
  }

  static func isFresh(_ kept: Kept, now: Date) -> Bool {
    now.timeIntervalSince(kept.askedAt) < (kept.lyrics == nil ? missAge : lyricsAge)
  }

  /// The downloaded songs never asked about, in a fixed order.
  static func missing(downloaded: Set<String>, kept: Set<String>) -> [String] {
    downloaded.subtracting(kept).sorted()
  }

  /// Asks for the lyrics of downloaded songs that have no kept answer.
  func fillDownloads() {
    isFillWanted = true
    guard fill == nil else { return }
    fill = Task { [weak self] in
      while let self, self.isFillWanted {
        self.isFillWanted = false
        await self.fillMissing()
      }
      self?.fill = nil
    }
  }

  private func fillMissing() async {
    let epoch = environment.sessionEpoch()
    for songId in Self.missing(downloaded: environment.downloaded(), kept: keptIds()) {
      // A song the server fails on is left for the next run; the rest goes
      // on while the server answers at all.
      guard environment.isSignedIn(), environment.canReachServer(), environment.isInFront(),
        environment.sessionEpoch() == epoch
      else { return }
      _ = await ask(songId)
    }
  }

  /// The server's answer, kept; nil when it could not say. A second caller
  /// for the same song waits for the first one's request.
  private func ask(_ songId: String) async -> Answer? {
    if let task = asking[songId] { return await task.value }
    let epoch = environment.sessionEpoch()
    let task = Task { [environment] () -> Answer? in
      let lyrics: Lyrics?
      do {
        lyrics = try await environment.fetch(songId)
      } catch let error as SubsonicError where error.code == Self.notFound {
        // The song is not on this server: a download of another account's.
        lyrics = nil
      } catch {
        return nil
      }
      // Asked by an account that has signed out since.
      guard environment.sessionEpoch() == epoch else { return nil }
      let kept = Kept(lyrics: lyrics, askedAt: environment.now())
      self.keep(kept, for: songId)
      return kept.answer
    }
    asking[songId] = task
    let answer = await task.value
    // A logout meanwhile dropped it, and the next account may have asked.
    if asking[songId] == task { asking[songId] = nil }
    return answer
  }

  /// Subsonic's "the requested data was not found".
  private static let notFound = 70

  private func keep(_ kept: Kept, for songId: String) {
    guard file(songId).save(kept), !isFolderFlagged else { return }
    // Like the downloads, which a restore leaves out as well.
    LocalFileManager.shared.excludeFromBackup(environment.folder)
    isFolderFlagged = true
  }

  /// The logout: every kept answer goes. A run under way ends by itself,
  /// since the session it asks for is over.
  func clear() {
    isFillWanted = false
    // Their answers are not kept, and the next account asks for itself.
    asking = [:]
    try? FileManager.default.removeItem(at: environment.folder)
    isFolderFlagged = false
  }

  private func file(_ songId: String) -> JSONFile<Kept?> {
    JSONFile(
      fileURL: environment.folder.appendingPathComponent(Self.fileName(songId)),
      label: "lyrics of \(songId)", empty: nil)
  }

  private func keptIds() -> Set<String> {
    let names =
      (try? FileManager.default.contentsOfDirectory(atPath: environment.folder.path)) ?? []
    return Set(names.compactMap(Self.songId(fileName:)))
  }

  /// An id is the server's and may hold anything; a file name may not.
  static func fileName(_ songId: String) -> String {
    (songId.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? songId) + ".json"
  }

  static func songId(fileName: String) -> String? {
    guard fileName.hasSuffix(".json") else { return nil }
    return String(fileName.dropLast(5)).removingPercentEncoding
  }
}

extension LyricsStore.Environment {
  @MainActor static let live = Self(
    folder: URL.applicationSupportDirectory.appendingPathComponent("Lyrics", isDirectory: true),
    fetch: { try await LibraryAPI.getLyrics(songId: $0) },
    isSignedIn: { AuthService.shared.accountKey != nil },
    canReachServer: { ConnectivityMonitor.shared.canReachServer },
    isInFront: { !AppPlatform.isInBackground },
    sessionEpoch: { AuthService.shared.sessionEpoch },
    downloaded: { DownloadStore.downloadedMediaFileIds() },
    now: { Date() }
  )
}
