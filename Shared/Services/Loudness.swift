//
//  Loudness.swift
//  Ownwave
//

import Combine
import Foundation

/// "Normalize volume": the level each song plays at so that songs sound
/// equally loud. The levels are the ReplayGain gains the server read from
/// the files' tags, the song's own and its album's. They are kept per song
/// id from the song library sync, so a queue entry, a download and a cached
/// song all find theirs, offline as well.
final class Loudness: @unchecked Sendable {
  static let shared = Loudness()

  /// "Normalize by": which of its gains a song plays at.
  enum Mode: String, CaseIterable {
    /// The album's while an album plays in its order, else the song's.
    case automatic
    case song
    /// The album's, so an album keeps its own loud and quiet songs.
    case album

    var label: String {
      switch self {
      case .automatic: "Automatic"
      case .song: "Song"
      case .album: "Album"
      }
    }
  }

  /// The gain a song plays at in dB, and where it came from.
  struct Gain: Equatable {
    enum Source: String {
      case album, song
      /// The library's median, for a song without a gain.
      case typical
    }

    let dB: Double
    let source: Source
  }

  /// A library's gains in dB, by playback id.
  struct Table: Equatable, Codable {
    let track: [String: Double]
    /// Every song of an album carries the album's gain.
    let album: [String: Double]
    /// The median track gain. A song without a tag plays at it, so it is not
    /// far louder than the songs that have one; nil for a library without
    /// tags.
    let typical: Double?

    init(track: [String: Double] = [:], album: [String: Double] = [:]) {
      self.track = track
      self.album = album
      typical = track.isEmpty ? nil : track.values.sorted()[track.count / 2]
    }

    init(_ songs: [Song]) {
      func gains(_ gain: KeyPath<Song, Double?>) -> [String: Double] {
        Dictionary(
          songs.compactMap { song in song[keyPath: gain].map { (song.playbackID, $0) } },
          uniquingKeysWith: { first, _ in first })
      }
      self.init(track: gains(\.trackGain), album: gains(\.albumGain))
    }

    /// The album's gain when asked for and known, else the song's, else the
    /// library's median.
    func gain(for id: String, album useAlbum: Bool) -> Gain? {
      if useAlbum, let gain = album[id] { return Gain(dB: gain, source: .album) }
      if let gain = track[id] { return Gain(dB: gain, source: .song) }
      return typical.map { Gain(dB: $0, source: .typical) }
    }

    private enum Keys: String, CodingKey { case track, album }

    init(from decoder: any Decoder) throws {
      // Build 61 saved the track gains alone, as the whole file; a library
      // saved so plays at its songs' gains until the next sync.
      if let track = try? decoder.singleValueContainer().decode([String: Double].self) {
        self.init(track: track)
        return
      }
      let container = try decoder.container(keyedBy: Keys.self)
      self.init(
        track: try container.decodeIfPresent([String: Double].self, forKey: .track) ?? [:],
        album: try container.decodeIfPresent([String: Double].self, forKey: .album) ?? [:])
    }

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: Keys.self)
      try container.encode(track, forKey: .track)
      try container.encode(album, forKey: .album)
    }
  }

  /// Whether a song plays at its album's gain. Automatic takes it while the
  /// song plays with its album, in the album's order: not shuffled, in the
  /// player or by the Shuffle that started the queue.
  static func usesAlbumGain(_ mode: Mode, playsWithItsAlbum: Bool, isShuffled: Bool) -> Bool {
    switch mode {
    case .automatic: playsWithItsAlbum && !isShuffled
    case .song: false
    case .album: true
    }
  }

  /// No song is this far above the reference level; a tag that says more is
  /// broken and would all but mute its song.
  static let lowestGain = -24.0

  /// "Volume boost": how many dB above the reference level songs play.
  static let boosts = [0, 3, 6]

  static func label(boost: Int) -> String {
    boost == 0 ? "Off" : "+\(boost) dB"
  }

  /// The player volume for a gain. A song louder than the reference level,
  /// raised by the boost, is turned down to it; the player cannot amplify, so
  /// a quieter one plays as it is.
  static func volume(gain: Double, boost: Double = 0) -> Float {
    Float(min(1, pow(10, (max(gain, lowestGain) + boost) / 20)))
  }

  /// Sent when the gains changed.
  let changes = PassthroughSubject<Void, Never>()

  // The sync adopts from its own task; the player asks on the main thread.
  private let lock = NSLock()
  private var table = Table()

  private init() {}

  func gain(for id: String, album: Bool) -> Gain? {
    lock.withLock { table.gain(for: id, album: album) }
  }

  /// Reads the gains the last sync saved, at launch, ahead of other
  /// launch work: a song that starts before them plays at full volume
  /// until they are here. A file that cannot be read leaves them alone.
  func load() {
    let generation = LibraryCacheManager.shared.generation
    Task(priority: .userInitiated) {
      let saved = await LibraryCacheManager.read {
        $0.load(Table.self, forKey: .songGains)
      }
      guard let saved else { return }
      // Neither over a sync's newer gains nor after a logout.
      let loaded = lock.withLock {
        guard table == Table(), generation == LibraryCacheManager.shared.generation else {
          return false
        }
        table = saved
        return true
      }
      if loaded { changes.send() }
    }
  }

  /// Takes the gains of the synced library and saves them for the next
  /// launch. A sync that outlived a logout is not saved, and so not taken.
  func adopt(_ songs: [Song], generation: Int) {
    let synced = Table(songs)
    // The save stays under the lock, so a logout's `clear()` comes after it.
    let changed = lock.withLock {
      guard synced != table,
        LibraryCacheManager.shared.save(synced, forKey: .songGains, generation: generation)
      else { return false }
      table = synced
      return true
    }
    if changed { changes.send() }
  }

  /// On logout, after the library cache was cleared.
  func clear() {
    lock.withLock { table = Table() }
    changes.send()
  }
}
