//
//  LibraryCacheManager.swift
//  Ownwave
//

import Foundation

class LibraryCacheManager {
  static let shared = LibraryCacheManager()

  /// One JSON file per key, named after it.
  struct Key: Equatable {
    let name: String

    static let albums = Key(name: "albums")
    static let artists = Key(name: "artists")
    static let playlists = Key(name: "playlists")
    static let musicLibraries = Key(name: "musicLibraries")
    static let starredSongs = Key(name: "starredSongs")
    static let starredCollections = Key(name: "starredCollections")
    static let songs = Key(name: "songs")
    static let ratedSongs = Key(name: "ratedSongs")
    static let ratedAlbums = Key(name: "ratedAlbums")
    static let ratedArtists = Key(name: "ratedArtists")
    static let songsStamp = Key(name: "songs.stamp")
    /// The songs' track and album gains by id (Loudness.Table).
    static let songGains = Key(name: "songs.gains")

    /// The list as one music library holds it, kept beside the list of all
    /// of them, which is the key itself.
    func of(library: Int?) -> Key {
      library.map { Key(name: "\(name).library\($0)") } ?? self
    }
  }

  private let fileManager = FileManager.default
  private let cacheDirectory = URL.cacheDirectory(named: "LibraryCache")
  // Fetches save from any task, and reads run on a GCD queue.
  private let lock = NSLock()
  private var currentGeneration = 0

  private init() {}

  /// Bumped by `clearCache()`. Capture it before a library request and pass it
  /// to `save`, so a fetch that outlived a logout cannot refill the cache with
  /// the previous account's library.
  var generation: Int {
    lock.withLock { currentGeneration }
  }

  /// False when nothing was written.
  @discardableResult
  func save<T: Encodable>(_ items: T, forKey key: Key, generation: Int) -> Bool {
    guard let data = try? JSONEncoder().encode(items) else { return false }
    return lock.withLock {
      guard generation == currentGeneration else { return false }
      return (try? data.write(to: fileURL(key), options: .atomic)) != nil
    }
  }

  func load<T: Decodable>(_ type: T.Type, forKey key: Key) -> T? {
    guard let data = try? Data(contentsOf: fileURL(key)) else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
  }

  /// Every artist the cache knows, for what looks at the whole song library
  /// (the mixes' artist identities, Taste): the list of all the libraries
  /// as it was last asked for, under the list of the music library chosen,
  /// which is the one kept up to date while it is.
  func knownArtists() -> [Artist] {
    let all = load([Artist].self, forKey: .artists) ?? []
    guard let library = UserDefaultsManager.musicLibrary else { return all }
    let chosen = load([Artist].self, forKey: .artists.of(library: library)) ?? []
    let listed = Set(chosen.map(\.id))
    return chosen + all.filter { !listed.contains($0.id) }
  }

  /// When `knownArtists()` last changed, or nil without either list.
  var knownArtistsDate: Date? {
    [Key.artists, .artists.of(library: UserDefaultsManager.musicLibrary)]
      .compactMap(modificationDate).max()
  }

  /// Runs `body`, which loads from the cache, on a GCD queue, so the
  /// cooperative thread pool never blocks on disk.
  static func read<T>(
    qos: DispatchQoS.QoSClass = .userInitiated, _ body: @escaping (LibraryCacheManager) -> T
  ) async -> T {
    await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: qos).async { continuation.resume(returning: body(shared)) }
    }
  }

  /// When the entry for `key` was last written, or nil if there is none.
  func modificationDate(forKey key: Key) -> Date? {
    (try? fileManager.attributesOfItem(atPath: fileURL(key).path))?[.modificationDate] as? Date
  }

  func clearCache() {
    lock.withLock {
      currentGeneration += 1
      try? fileManager.removeItem(at: cacheDirectory)
      try? fileManager.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
    }
  }

  private func fileURL(_ key: Key) -> URL {
    cacheDirectory.appendingPathComponent("\(key.name).json")
  }
}
