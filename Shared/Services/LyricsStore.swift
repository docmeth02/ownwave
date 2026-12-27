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
    case noLyrics
    /// Nothing is kept and the server could not be asked.
    case unavailable
  }

  /// What the server last said about a song.
  struct Kept: Codable, Equatable {
    /// Nil when it had no lyrics.
    var lyrics: Lyrics?
    var askedAt: Date

    var answer: Answer { lyrics.map(Answer.found) ?? .noLyrics }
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
  /// Songs the server failed on since the launch or the last sign-in. The
  /// downloads' runs leave them out, so one that keeps failing is not asked
  /// at every wake; showing a song's lyrics always asks.
  private var failed: Set<String> = []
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
  /// finished download, the app coming to the front (as it does at launch),
  /// the server answering again, a sign-in. A logout removes every kept
  /// answer.
  func start() {
    let wake: @MainActor () -> Void = { [weak self] in self?.fillDownloads() }
    // An album's songs finish one after another.
    DownloadSession.shared.downloadFinished
      .debounce(for: .seconds(5), scheduler: DispatchQueue.main)
      .sink { _ in wake() }.store(in: &observers)
    for name: Notification.Name in [AppPlatform.didBecomeActive, .networkBecameOnline] {
      NotificationCenter.default.publisher(for: name).receive(on: DispatchQueue.main)
        .sink { _ in wake() }.store(in: &observers)
    }
    SessionEvents.onLogin(wake)
    SessionEvents.onLogout { [weak self] in self?.clear() }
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
    // Read again: a logout during the request removed what was kept.
    return await ask(songId) ?? file(songId).load()?.answer ?? .unavailable
  }

  static func isFresh(_ kept: Kept, now: Date) -> Bool {
    now.timeIntervalSince(kept.askedAt) < (kept.lyrics == nil ? missAge : lyricsAge)
  }

  /// What a new answer leaves of the kept lyrics: they are not traded for a
  /// lesser form or for none, which a source that is down for a day answers.
  static func refreshed(_ old: Lyrics?, by new: Lyrics?) -> Lyrics? {
    guard let old, (new?.rank ?? -1) < old.rank else { return new }
    return old
  }

  var isFilling: Bool { fill != nil }

  /// Asks for the lyrics of downloaded songs that were never asked about;
  /// a kept answer is refreshed only when the song's lyrics are shown.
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
    var canAsk: Bool {
      environment.isSignedIn() && environment.canReachServer() && environment.isInFront()
        && environment.sessionEpoch() == epoch
    }
    guard canAsk else { return }
    let missing = environment.downloaded().subtracting(keptIds()).subtracting(failed).sorted()
    for songId in missing {
      guard canAsk else { return }
      // Shown, and so asked about, since the run began.
      if file(songId).load() == nil { _ = await ask(songId) }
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
        // The request log has the transport alone, which a failure the
        // answer reports passes.
        let reason = (error as? SubsonicError).map { "code \($0.code)" }
        RequestLog.shared.note("lyrics of \(songId): \(reason ?? error.localizedDescription)")
        // Not for an account that has signed out since.
        if environment.sessionEpoch() == epoch { self.failed.insert(songId) }
        return nil
      }
      // Asked by an account that has signed out since.
      guard environment.sessionEpoch() == epoch else { return nil }
      self.failed.remove(songId)
      let kept = Kept(
        lyrics: Self.refreshed(self.file(songId).load()?.lyrics, by: lyrics),
        askedAt: environment.now())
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
    failed = []
    do {
      try FileManager.default.removeItem(at: environment.folder)
    } catch CocoaError.fileNoSuchFile {
      // Nothing was kept.
    } catch {
      RequestLog.shared.note("lyrics not removed: \(error.localizedDescription)")
    }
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

  /// An id is the server's and may hold anything; a file name may not, and
  /// a Mac's volume takes "A" and "a" for one name.
  static func fileName(_ songId: String) -> String {
    (songId.addingPercentEncoding(withAllowedCharacters: plainCharacters) ?? songId) + ".json"
  }

  private static let plainCharacters = CharacterSet(
    charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")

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
