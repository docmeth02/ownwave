//
//  WatchSearchView.swift
//  Ownwave Watch App
//

import SwiftUI

/// Searches the artists, albums, playlists and songs already on the watch,
/// so it works offline and asks the server nothing. The search field brings
/// dictation and scribble.
struct WatchSearchView: View {
  @EnvironmentObject var albumViewModel: AlbumViewModel
  @EnvironmentObject var playerViewModel: PlayerViewModel
  @EnvironmentObject private var pinStore: PinStore

  @Environment(\.showPlayer) private var showPlayer
  // Not private, with `found`, `recents` and `open`: the debug launch hook
  // taps a recent query and opens the top result.
  @AppStorage(LibrarySearch.recentsKey) var storedRecents = ""
  @State var query = ""
  @State private var library: Library?
  /// Nil while there is nothing to search.
  @State var found: LibrarySearch.Found?
  @State private var opened = ItemMenu.Opened()
  @State private var openedPlaylist: Playlist?
  @State private var menu: MenuTarget?
  @StateObject private var radio = ArtistRadio()

  private struct Library {
    let artists: [Artist]
    let albums: [Album]
    let playlists: [Playlist]
    let songs: [Song]
  }

  #if DEBUG
    /// Opens with `query` filled in, for the screen hooks.
    init(query: String = "") {
      _query = State(initialValue: query)
    }
  #endif

  var body: some View {
    List {
      if let found {
        if found.results.isEmpty {
          placeholder(
            tint: Dusk.secondary, title: "No results",
            message: "Nothing in your library matches \u{201C}\(found.query)\u{201D}.")
        }
        sections(found)
      } else if query.isEmpty, !recents.isEmpty {
        recentRows
      } else {
        placeholder(
          tint: Dusk.fill, title: "Search your library",
          message: "Artists, albums, playlists and songs on your server.")
      }
    }
    // Plain and as low as the rows, as in `LibraryList`.
    .listStyle(.plain)
    .environment(\.defaultMinListRowHeight, 1)
    .brandNavigationTitle("Search")
    .searchable(text: $query)
    // Dictation or scribble done, as the phone's keyboard submit.
    .onSubmit(of: .search) { remember(query) }
    .navigationDestination(item: $openedPlaylist) { WatchPlaylistDetailView(playlist: $0) }
    .itemMenu($menu, opening: $opened)
    .artistRadio(radio)
    .task {
      // Once: the view reappears after every pushed album or artist.
      guard library == nil else { return }
      async let artists = albumViewModel.loadedOrCached(albumViewModel.artists, .artists)
      async let albums = albumViewModel.loadedOrCached(albumViewModel.albums, .albums)
      async let playlists = albumViewModel.loadedOrCached(albumViewModel.playlists, .playlists)
      async let songs = SmartPlaybackService.shared.loadCachedLibrary().songs
      library = await Library(
        artists: artists, albums: albums, playlists: playlists, songs: songs)
    }
    // Nil until the library is loaded, then the query: searches once it is
    // there and again on every edit.
    .task(id: library == nil ? nil : query) {
      guard let library else { return }
      do {
        found = try await LibrarySearch.found(
          query, artists: library.artists, albums: library.albums,
          playlists: library.playlists, songs: library.songs, limits: .watch,
          isPinned: pinStore.isPinned)
      } catch {
        // Restarted: the newer query is searched instead.
        return
      }
      if let found {
        let results = found.results
        debugLog(
          "search \"\(found.query)\": \(results.artists.count) artists, "
            + "\(results.albums.count) albums, \(results.songs.count) songs")
      }
    }
    #if DEBUG
      .task { await runDebugTaps() }
      .modifier(DebugScroll(variable: "FLO_DEBUG_SEARCH_SCROLL"))
    #endif
  }

  var recents: [String] {
    LibrarySearch.recents(storedRecents)
  }

  /// How many queries the watch remembers: a screen of them.
  private static let maxRecents = 6

  /// The recent queries on one platter, a tap searches one again, and the
  /// Clear row under them on its own, as Up Next's.
  @ViewBuilder private var recentRows: some View {
    let recents = recents
    Section {
      ForEach(Array(recents.enumerated()), id: \.element) { index, recent in
        Button {
          query = recent
        } label: {
          IconRowLabel(title: recent, systemImage: "clock.arrow.circlepath", tint: Dusk.secondary)
            .frame(maxWidth: .infinity, minHeight: WatchLayout.joinedRowHeight, alignment: .leading)
        }
        .joinedRow(
          RowPosition(index: index, count: recents.count),
          hairlineInset: WatchLayout.joinedRowInsets.leading + IconRowLabel.titleInset)
      }
    } header: {
      SectionHeader("Recent")
    }
    Button(role: .destructive) {
      storedRecents = ""
    } label: {
      IconRowLabel(
        title: "Clear", systemImage: "xmark.circle", tint: .destructive, label: .destructive
      )
      .frame(maxWidth: .infinity, minHeight: WatchLayout.joinedRowHeight, alignment: .leading)
    }
    .joinedRow(.alone)
    .accessibilityLabel("Clear Recent Searches")
    .debugAnchor("clear")
  }

  /// Keeps `query` at the front of the recent ones: the one typed when the
  /// field is submitted, the one whose results show when one of them is
  /// opened or played, as on the phone.
  private func remember(_ query: String) {
    storedRecents = LibrarySearch.remembering(query, in: storedRecents, limit: Self.maxRecents)
  }

  /// The shown results' query, which can lag the typed one.
  private func rememberShown() {
    if let found { remember(found.query) }
  }

  private func placeholder(tint: Color, title: String, message: String) -> some View {
    StateView(
      kind: .empty(systemImage: "magnifyingglass", tint: tint, title: title, message: message)
    )
    .padding(.top, 8)
    .listRowBackground(Color.clear)
  }

  @ViewBuilder
  private func sections(_ found: LibrarySearch.Found) -> some View {
    let results = found.results
    let top = found.top
    if let top {
      Section {
        topCard(top)
          .joinedRow(.alone)
      } header: {
        SectionHeader("Top result")
      }
    }
    rows("Artists", results.artists.map(MenuTarget.artist), without: top)
    rows("Albums", results.albums.map(MenuTarget.album), without: top)
    rows("Playlists", results.playlists.map(MenuTarget.playlist), without: top)

    let songs = results.songs.filter { MenuTarget.searched($0).id != top?.id }
    if !songs.isEmpty {
      Section {
        SongRows(songs: songs, onHold: { menu = .searched($0) }) { open(.searched(songs[$0])) }
      } header: {
        SectionHeader("Songs")
      }
    }
  }

  /// Artists, albums or playlists on one platter, the pinned ones first.
  @ViewBuilder
  private func rows(_ title: String, _ targets: [MenuTarget], without top: MenuTarget?)
    -> some View
  {
    let targets = LibrarySearch.pinnedFirst(
      targets.filter { $0.id != top?.id }, isPinned: pinStore.isPinned)
    if !targets.isEmpty {
      Section {
        JoinedRows(items: targets) { target in
          LibraryRow(target: target, menu: $menu) { open(target) }
        }
      } header: {
        SectionHeader(title)
      }
    }
  }

  /// The best match on its own card: a tap opens it (a song plays), and an
  /// artist's round button beside it, outside the card's tap, starts Artist
  /// Radio.
  private func topCard(_ target: MenuTarget) -> some View {
    HStack(spacing: 4) {
      CoverRow(
        tile: CoverTile(target), title: target.title, subtitle: target.searchSubtitle,
        titleLineLimit: 2, tileSize: WatchLayout.smallThumbnail
      ) {
        if pinStore.isPinned(target) { PinGlyph() }
      }
      .holdable(onTap: { open(target) }, onHold: { menu = target })
      if case .artist(let artist) = target {
        Button {
          rememberShown()
          radio.start(artist, player: playerViewModel, showPlayer: showPlayer)
        } label: {
          Image(systemName: Glyph.radio)
        }
        .buttonStyle(RoundButtonStyle(tint: Dusk.ink, fill: Dusk.fill))
        .disabled(playerViewModel.isGeneratingMix)
        .opacity(playerViewModel.isGeneratingMix ? WatchLayout.pressedOpacity : 1)
        .accessibilityLabel("Artist Radio")
      }
    }
  }

  /// A song plays, an album, artist or playlist opens.
  func open(_ target: MenuTarget) {
    rememberShown()
    switch target {
    case .song(let song, _, _, _): play(song)
    case .album(let album): opened.album = album
    case .artist(let artist): opened.artist = artist
    case .playlist(let playlist): openedPlaylist = playlist
    case .radio: break
    }
  }

  private func play(_ song: Song) {
    if playerViewModel.playItem(item: SongCollection.search(song)) { showPlayer() }
  }
}
