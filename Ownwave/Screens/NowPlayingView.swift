//
//  NowPlayingView.swift
//  Ownwave
//

import SwiftUI

/// The player and Up Next, arranged by the size the cover is given. In a
/// narrow window Up Next is one page down: the player follows a vertical drag
/// through a rubber band, so the queue opens, and a pull down closes the
/// player, only past a point; short of it the player springs back. The queue
/// scrolls on its own, and pulling down at its top returns to the player
/// through the system's own bounce. A wide window shows Up Next in a panel
/// beside the player, a tall regular one in a panel under it that opens over
/// the player's lower part. The lyrics take the cover's place in a narrow
/// window and lie over the Up Next panel in a wide one.
struct NowPlayingView: View {
  @EnvironmentObject private var scene: SceneModel
  @EnvironmentObject private var player: PlayerViewModel
  @Environment(\.palette) private var palette
  @Environment(\.dismiss) private var dismiss

  /// A drag commits once its damped distance passes this, about 165 pt of
  /// finger travel; the pull at Up Next's top uses it too.
  static let threshold: CGFloat = 70
  /// How Up Next and the lyrics open and close.
  static let turn = Animation.smooth(duration: 0.5)

  @State private var shades: CoverShades?
  /// The damped drag on the player; positive toward the queue. A gesture
  /// state, so an interrupted pull (the device locked mid-drag) springs back.
  @GestureState(resetTransaction: Transaction(animation: .spring(duration: 0.4)))
  private var drag: CGFloat = 0
  /// The closed panel's height under the player, which the player keeps
  /// clear of.
  @State private var panelHeight: CGFloat = 0

  private var albumId: String { player.nowPlayingAlbumId }

  /// A station has no lyrics.
  private var showsLyrics: Bool { scene.showsLyrics && !player.isLiveRadio }

  /// Where Up Next goes, from the window's size alone.
  private enum Arrangement {
    /// One page down, as on a phone.
    case pager
    /// In a panel beside the player.
    case beside
    /// In a panel under the player, in a window taller than wide; a
    /// station, which has no queue, shows the player alone this way in any
    /// wide window.
    case under

    /// The narrowest landscape window with room for the panel beside the
    /// player.
    private static let besideWidth: CGFloat = 900

    init(_ size: CGSize, hasQueue: Bool) {
      let isTall = size.height >= size.width
      if hasQueue, !isTall, size.width >= Self.besideWidth {
        self = .beside
      } else if PageLayout.isWide(size.width), isTall || !hasQueue {
        self = .under
      } else {
        self = .pager
      }
    }
  }

  var body: some View {
    GeometryReader { proxy in
      if let song = player.nowPlaying {
        Group {
          switch Arrangement(proxy.size, hasQueue: !player.isLiveRadio) {
          case .pager: pager(song, proxy)
          case .beside: beside(song)
          case .under: under(song, height: proxy.size.height)
          }
        }
        .onChange(of: player.isLiveRadio) { if $1 { scene.showsQueue = false } }
        #if DEBUG
          .task { await runDebugUpNext { show(queue: true) } }
          .task { await runDebugLyrics(in: scene) }
        #endif
      }
    }
    // Keeps the queue's rows from running under the status bar.
    .overlay(alignment: .top) {
      GeometryReader { proxy in
        LinearGradient(
          colors: [backdropTop, backdropTop.opacity(0)], startPoint: .top, endPoint: .bottom
        )
        .frame(height: proxy.safeAreaInsets.top + 8)
        .ignoresSafeArea()
      }
      .allowsHitTesting(false)
    }
    .background {
      LinearGradient(
        stops: [
          .init(color: backdropTop, location: 0), .init(color: palette.background, location: 0.78),
        ],
        startPoint: .top, endPoint: .bottom
      )
      .ignoresSafeArea()
    }
    // The tabs' toast and tour sit under this cover. A step of the tabs shows
    // here too while something else opened the cover, not while it closes.
    .toastOverlay(scene.toast, bottom: 24)
    // The tabs' Add to Playlist cannot present over this cover.
    .playlistPicker(isOnTop: scene.isNowPlayingPresented)
    .tourOverlay(scene.tour.flatMap { $0.isOnNowPlaying || scene.isNowPlayingPresented ? $0 : nil })
    .coverShades($shades, albumId: albumId, url: player.coverArt)
    .onChange(of: player.nowPlaying != nil, initial: true) { _, playing in
      if !playing { dismiss() }
    }
    #if DEBUG
      .debugPlayerSize()
    #endif
  }

  private var backdropTop: Color { shades?.background ?? palette.surface }

  private var tint: Color { shades?.tint ?? palette.accent }

  @ViewBuilder private func pager(_ song: QueueEntity, _ proxy: GeometryProxy) -> some View {
    let insets = proxy.safeAreaInsets
    let page = proxy.size.height + insets.top + insets.bottom
    VStack(spacing: 0) {
      PlayerPage(
        song: song, tint: tint,
        style: .page(
          // Behind the queue's page they would go on asking and redrawing.
          isPastPeek: drag > Self.threshold, showsLyrics: showsLyrics && !scene.showsQueue,
          showQueue: { show(queue: true) }),
        close: { dismiss() }
      )
      .padding(.top, insets.top)
      .padding(.bottom, max(insets.bottom, 20))
      .frame(height: page)
      .contentShape(Rectangle())
      .gesture(playerDrag)
      // A station has no queue to show.
      if !player.isLiveRadio {
        UpNextList(
          tint: tint, mode: .page(isShown: scene.showsQueue),
          insets: EdgeInsets(
            top: insets.top, leading: 16, bottom: insets.bottom + 24, trailing: 16),
          close: { show(queue: false) }
        )
        .ignoresSafeArea()
        .frame(height: page)
      }
    }
    .offset(y: (scene.showsQueue ? -page : 0) - drag)
    .frame(height: page, alignment: .top)
    .ignoresSafeArea()
  }

  /// The design's 440 pt player column beside the Up Next panel, which holds
  /// the lyrics button, AirPlay and the song's menu.
  private func beside(_ song: QueueEntity) -> some View {
    HStack(spacing: 44) {
      PlayerPage(song: song, tint: tint, style: .column, close: { dismiss() })
        .frame(width: 440)
        .contentShape(Rectangle())
        .gesture(closeDrag)
      VStack(spacing: 0) {
        HStack(spacing: 8) {
          PanelTitle(title: "Up Next", detail: player.upNextSource)
          panelActions(song)
        }
        .padding(.horizontal, UpNextPanel.margin)
        .padding(.top, 16)
        .tourAnchor(.peek)
        UpNextList(
          tint: tint, mode: .panel(backdrop: backdropTop), insets: UpNextPanel.listInsets(top: 12),
          close: nil)
      }
      .upNextPanel()
      .opacity(showsLyrics ? 0 : 1)
      .accessibilityHidden(showsLyrics)
      .overlay {
        if showsLyrics {
          LyricsPanel(song: song, close: hideLyrics) { panelActions(song) }
        }
      }
    }
    .padding(.leading, 56)
    .padding(.trailing, 24)
    .padding(.top, 10)
    .padding(.bottom, 24)
    .ignoresSafeArea(.container, edges: .bottom)
  }

  @ViewBuilder private func panelActions(_ song: QueueEntity) -> some View {
    LyricsButton(tint: tint)
    RoutePicker()
    SongMenu(song: song)
  }

  /// The player over the Up Next panel, which shows the next songs and opens
  /// into the queue over the player's lower part. A station shows the player
  /// alone.
  private func under(_ song: QueueEntity, height: CGFloat) -> some View {
    let hasQueue = !player.isLiveRadio
    let isOpen = scene.showsQueue || showsLyrics
    // Open, a panel leaves the header and the cover's upper part in view.
    let openHeight = height * 0.62
    return PlayerPage(song: song, tint: tint, style: .wide, close: { dismiss() })
      .padding(.horizontal, 40)
      .padding(.top, 10)
      // Clear of the closed panel, which the cover shrinks for.
      .padding(.bottom, hasQueue ? panelHeight + 40 : 24)
      // Dimmed under the open panel, its controls take no touch.
      .accessibilityHidden(isOpen)
      .contentShape(Rectangle())
      .gesture(playerDrag)
      .overlay {
        if isOpen {
          Color.black.opacity(0.3)
            .ignoresSafeArea()
            .onTapGesture { showsLyrics ? hideLyrics() : show(queue: false) }
            .transition(.opacity)
        }
      }
      .overlay(alignment: .bottom) {
        if hasQueue {
          ZStack(alignment: .bottom) {
            UnderPanel(
              tint: tint, backdrop: backdropTop, isOpen: scene.showsQueue,
              openHeight: openHeight, closedHeight: $panelHeight, show: show(queue:)
            )
            // Hidden, not gone: the player keeps clear of its height.
            .opacity(showsLyrics ? 0 : 1)
            .accessibilityHidden(showsLyrics)
            if showsLyrics {
              LyricsPanel(song: song, close: hideLyrics) {}
                .frame(height: openHeight)
            }
          }
          .padding(.horizontal, 24)
          .padding(.bottom, 24)
          .ignoresSafeArea(.container, edges: .bottom)
        }
      }
  }

  /// Up toward the queue, down to close; the scrubber's own drag wins on it.
  private var playerDrag: some Gesture {
    DragGesture(minimumDistance: 10)
      .updating($drag) { value, drag, _ in drag = damped(value) }
      .onEnded { value in
        let pulled = damped(value)
        if pulled > Self.threshold, !player.isLiveRadio {
          show(queue: true)
        } else if pulled < -Self.threshold {
          dismiss()
        }
      }
  }

  /// A pull down closes, beside a queue that needs no pull up.
  private var closeDrag: some Gesture {
    DragGesture(minimumDistance: 10)
      .onEnded { if damped($0) < -Self.threshold { dismiss() } }
  }

  private func damped(_ value: DragGesture.Value) -> CGFloat {
    let travel = -value.translation.height
    // A station has no queue: the pull up only gives.
    return Self.rubberBand(player.isLiveRadio ? min(travel, 0) : travel)
  }

  private func show(queue: Bool) {
    withAnimation(Self.turn) { scene.showsQueue = queue }
  }

  private func hideLyrics() {
    scene.show(lyrics: false)
  }

  /// The design's resistance: the farther the finger, the less the player
  /// follows, up to 320 pt. 0.55 is the system's own overscroll factor.
  private static func rubberBand(_ travel: CGFloat) -> CGFloat {
    let limit: CGFloat = 320
    let damped = (1 - 1 / (abs(travel) * 0.55 / limit + 1)) * limit
    return travel < 0 ? -damped : damped
  }
}

/// The player: cover, song, scrubber, transport, the row of shuffle, rating
/// and repeat, and why the mix picked the song, under a header with the
/// queue's source. Every arrangement shows these same parts; the wide ones
/// add the volume slider where there is room.
private struct PlayerPage: View {
  enum Style {
    /// The pager's first page, which ends in a peek at Up Next and shows the
    /// lyrics in the cover's place.
    case page(isPastPeek: Bool, showsLyrics: Bool, showQueue: () -> Void)
    /// A column beside the Up Next panel, which holds the header's actions.
    case column
    /// The width of a regular window, over the Up Next panel.
    case wide
  }

  let song: QueueEntity
  let tint: Color
  let style: Style
  let close: () -> Void

  @EnvironmentObject private var app: AppModel
  @EnvironmentObject private var scene: SceneModel
  @EnvironmentObject private var player: PlayerViewModel
  @ObservedObject private var ratings = RatingStore.shared
  @ObservedObject private var mixes = RecommendationLog.shared
  @Environment(\.palette) private var palette
  @Environment(\.openRoute) private var openRoute

  /// Whether the volume slider is under the controls; see `fitVolume`.
  @State private var showsVolume = false

  /// Between the cover and each control of a column.
  private static let columnSpacing: CGFloat = 18
  /// The least cover beside the volume slider: three quarters of the
  /// design's beside the queue, about what an 11-inch iPad's landscape
  /// window leaves it.
  private static let leastCoverWithVolume: CGFloat = 300

  var body: some View {
    switch style {
    case .page(let isPastPeek, _, let showQueue):
      VStack(spacing: 16) {
        header
        parts
        Spacer(minLength: 0)
        if !player.isLiveRadio { peek(isPastPeek: isPastPeek, showQueue: showQueue) }
      }
      .padding(.horizontal, 24)
    case .column, .wide:
      VStack(spacing: 0) {
        header
        CoverColumn(spacing: Self.columnSpacing) { parts }
          .padding(.top, Self.columnSpacing)
          .frame(maxHeight: .infinity)
      }
    }
  }

  /// The volume slider joins the controls of a column beside or over the
  /// queue while the cover keeps `leastCoverWithVolume` with it; a shorter
  /// window leaves the room to the cover, since the column fits its
  /// controls by shrinking the cover. Judged on the cover as laid out, with
  /// the slider or without it, so a choice once made holds.
  private func fitVolume(coverSide side: CGFloat) {
    guard !isPage, VolumeSlider.isAvailable else { return }
    let room = VolumeSlider.height + Self.columnSpacing
    showsVolume = side - (showsVolume ? 0 : room) >= Self.leastCoverWithVolume
  }

  /// The cover's largest side: a narrow column's, the design's beside the
  /// queue, and its portrait one.
  private var coverSide: CGFloat {
    switch style {
    case .page: CoverColumn.narrowWidth
    case .column: 400
    case .wide: 580
    }
  }

  @ViewBuilder private var parts: some View {
    CoverArt(albumId: player.nowPlayingAlbumId, url: player.coverArt, radius: 20)
      .aspectRatio(1, contentMode: .fit)
      .frame(maxWidth: coverSide)
      .shadow(color: .black.opacity(0.35), radius: 25, y: 24)
      .onGeometryChange(for: CGFloat.self) {
        $0.size.width
      } action: {
        fitVolume(coverSide: $0)
      }
      .opacity(showsLyrics ? 0 : 1)
      .accessibilityHidden(showsLyrics)
      .overlay {
        if showsLyrics {
          LyricsView(songId: song.id ?? "", font: .lyrics).id(song.objectID)
        }
      }
    titleRow
    if player.isLiveRadio {
      Text("Live")
        .font(.meta.weight(.semibold))
        .foregroundStyle(Color.liked)
        .frame(height: 43)
    } else {
      Scrubber(
        clock: player.clock, duration: song.duration, status: status, seek: player.seek(to:)
      )
      // A drag held past the song's end dies with its song.
      .id(song.objectID)
    }
    transport
    if !player.isLiveRadio {
      utilityRow
      reason
    }
    if showsVolume { VolumeSlider() }
  }

  /// A station is neither queued nor liked like a song, so it has no lyrics
  /// and no •••, and AirPlay takes its place. On the page the lyrics button
  /// sits on the left, which keeps the pill centred; elsewhere the pill
  /// follows the chevron.
  private var header: some View {
    HStack(spacing: 8) {
      GlassCircle(systemImage: "chevron.down", action: close)
      if isPage {
        if !player.isLiveRadio { LyricsButton(tint: tint) }
        Spacer(minLength: 0)
        source
      } else {
        source.padding(.leading, 4)
      }
      Spacer(minLength: 0)
      if hasActions {
        if !isPage, !player.isLiveRadio { LyricsButton(tint: tint) }
        RoutePicker()
        if !player.isLiveRadio { SongMenu(song: song) }
      }
    }
  }

  private var isPage: Bool {
    if case .page = style { true } else { false }
  }

  private var showsLyrics: Bool {
    if case .page(_, let showsLyrics, _) = style { showsLyrics } else { false }
  }

  /// Beside the queue, its panel has the lyrics button, AirPlay and the menu.
  private var hasActions: Bool {
    if case .column = style { false } else { true }
  }

  private var titleRow: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(song.title).font(isPage ? .playerTitle : .heroTitle)
        byline
          .font(.rowTitle.weight(.regular))
          .foregroundStyle(tint)
      }
      .lineLimit(1)
      .frame(maxWidth: .infinity, alignment: .leading)
      if !player.isLiveRadio { heart }
    }
  }

  /// The artist and, where `shownAlbum` names one, the album. Each opens its
  /// screen as the menu's Go to rows do; a station's artist and an album
  /// without an id lead nowhere. The artist keeps its width, so a long album
  /// gives way first.
  @ViewBuilder private var byline: some View {
    let target = MenuTarget.playing(song)
    HStack(spacing: 0) {
      if player.isLiveRadio {
        Text(song.artist)
      } else {
        link(song.artist) { openRoute.artist(of: target, in: scene) }
          .layoutPriority(1)
      }
      if let album = song.shownAlbum {
        Text(" · ").accessibilityHidden(true)
        if case .song(let playing, _, _, _) = target, target.offersAlbum(except: nil) {
          link(album) { openRoute.album(of: playing, in: app.albums) }
        } else {
          Text(album)
        }
      }
    }
  }

  /// A name in the byline as a button, which a finger finds above and below
  /// its line too.
  private func link(_ name: String, action: @escaping () -> Void) -> some View {
    Button(action: action) { Text(name).reach(.vertical) }
      .buttonStyle(.plain)
  }

  private var heart: some View {
    Button {
      let liked = !player.isStarred
      player.toggleStar()
      scene.show(MenuActions.likedText(liked))
    } label: {
      Image(systemName: player.isStarred ? "heart.fill" : "heart")
        .font(.system(size: 20, weight: .semibold))
        .foregroundStyle(player.isStarred ? Color.liked : palette.text)
        .frame(width: 46, height: 46)
        .glassEffect(.regular.interactive(), in: Circle())
    }
    .buttonStyle(.plain)
  }

  /// Where the queue came from, behind a glyph for its kind.
  private var source: some View {
    HStack(spacing: 6) {
      Image(systemName: sourceSymbol)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(tint)
      Text(player.sourceName).font(.source).lineLimit(1)
    }
    .padding(.horizontal, 12)
    .frame(height: 28)
    .glassEffect(.regular, in: Capsule())
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Playing from \(player.sourceName)")
  }

  /// The queue entry knows only its queue's name and whether a playlist
  /// queued it, so the rest is told by the name.
  private var sourceSymbol: String {
    if player.isLiveRadio { return "dot.radiowaves.left.and.right" }
    switch song.playbackOrigin {
    case .smartShuffle, .keepPlaying: return "sparkles"
    case .starred: return "heart.fill"
    case .cached: return "arrow.down.circle"
    case .playlist: return Glyph.playlist
    case .album:
      guard let name = song.contextName else { return "music.note" }
      if name == song.albumName { return Glyph.album }
      if name == song.artistName { return Glyph.artist }
      if name == SongCollection.Name.search { return "magnifyingglass" }
      if name.hasSuffix(SongCollection.Name.artistRadioSuffix) {
        return "dot.radiowaves.left.and.right"
      }
      return "music.note"
    }
  }

  /// Why the song is not playing, when it waits on more than its data.
  private var status: String? {
    if player.isStreamingBlocked { return .streamingBlocked }
    if player.isWaitingForConnection { return "Offline" }
    return nil
  }

  private var transport: some View {
    HStack(spacing: 40) {
      if !player.isLiveRadio {
        Button(action: player.prevSong) { skipGlyph("backward.fill") }
      }
      PlayPauseButton(tint: tint)
      if !player.isLiveRadio {
        Button {
          player.nextSong(userInitiated: true)
        } label: {
          skipGlyph("forward.fill")
        }
      }
    }
    .buttonStyle(.plain)
  }

  /// Shuffle, the rating and repeat under the transport. The stars sit
  /// centred between two equal gaps; the rating's label is drawn over the
  /// gap after them, so it never moves them.
  private var utilityRow: some View {
    HStack(spacing: 0) {
      Button(action: player.shuffleCurrentQueue) {
        modeGlyph("shuffle", isOn: player.isShuffling)
      }
      starGap
      stars
      starGap.overlay(alignment: .leading) { ratingLabel }
      Button(action: player.cyclePlaybackMode) {
        modeGlyph(
          player.playbackMode == PlaybackMode.repeatOnce ? "repeat.1" : "repeat",
          isOn: player.playbackMode != PlaybackMode.defaultPlayback)
      }
    }
    .buttonStyle(.plain)
  }

  private func modeGlyph(_ name: String, isOn: Bool) -> some View {
    Image(systemName: name)
      .font(.system(size: 20, weight: .semibold))
      .foregroundStyle(isOn ? tint : palette.secondary)
      .frame(width: 44, height: 44)
  }

  private func skipGlyph(_ name: String) -> some View {
    Image(systemName: name)
      .font(.system(size: 30))
      .foregroundStyle(palette.text)
      .frame(width: 56, height: 56)
      .contentShape(Rectangle())
  }

  private var rating: Int {
    #if DEBUG
      if let shown = NowPlayingView.debugShownRating { return shown }
    #endif
    return ratings.rating(for: song.id ?? "")
  }

  private static let ratingLabels = ["", "Avoided", "Rated 2", "Rated 3", "Rated 4", "Boosted"]

  private var ratingColor: Color {
    switch rating {
    case 1: .destructive
    case 5: .warning
    default: palette.secondary
    }
  }

  /// Five stars, centred in the utility row.
  private var stars: some View {
    HStack(spacing: 0) {
      ForEach(1...5, id: \.self) { n in
        Button {
          rate(n)
        } label: {
          Image(systemName: n <= rating ? "star.fill" : "star")
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(
              n > rating ? palette.secondary : rating == 1 ? Color.destructive : .warning
            )
            .frame(width: 28, height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(counted(n, "star"))
      }
    }
    .tourAnchor(.rate)
  }

  /// The room on either side of the stars, as tall as the buttons.
  private var starGap: some View {
    Color.clear.frame(maxWidth: .infinity).frame(height: 44)
  }

  /// The rating's word after the stars, shrinking a little where the gap
  /// is narrower than it.
  private var ratingLabel: some View {
    Text(Self.ratingLabels[rating])
      .font(.meta.weight(.semibold))
      .foregroundStyle(ratingColor)
      .lineLimit(1)
      .minimumScaleFactor(0.75)
      .padding(.leading, 8)
  }

  /// Why the mix picked the song, on a line kept while there is none, so
  /// the page does not move between songs.
  private var reason: some View {
    Text(" ")
      .hidden()
      .frame(maxWidth: .infinity)
      .overlay {
        if let why = mixes.shownReason(for: song) {
          ReasonLabel(reason: why, isShort: false)
            .foregroundStyle(palette.secondary)
            .tourAnchor(.why)
        }
      }
      .font(.meta)
      .padding(.top, -10)
  }

  /// Tapping the current rating again clears it.
  private func rate(_ n: Int) {
    guard let songId = player.nowPlayingId, !songId.isEmpty, !player.isLiveRadio else { return }
    let actions = MenuActions(player: player, pins: .shared, stars: .shared)
    if let text = actions.rate(rating == n ? 0 : n, songId: songId) { scene.show(text) }
  }

  private func peek(isPastPeek: Bool, showQueue: @escaping () -> Void) -> some View {
    Button(action: showQueue) {
      VStack(spacing: 6) {
        Capsule()
          .fill(palette.secondary)
          .frame(width: 36, height: 5)
          .opacity(isPastPeek ? 1 : 0.45)
        HStack(spacing: 6) {
          Text(isPastPeek ? "Release for Up Next" : "Up Next")
            .fontWeight(.bold)
            .foregroundStyle(isPastPeek ? tint : palette.text)
          if !isPastPeek {
            Text(nextUp).foregroundStyle(palette.secondary).lineLimit(1)
          }
        }
        .font(.rowSubtitle)
      }
      .padding(.top, 4)
      .frame(maxWidth: .infinity)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .tourAnchor(.peek)
  }

  private var nextUp: String {
    guard let next = player.upNext.first else { return "End of queue" }
    return "\(next.title) · \(next.artist)"
  }
}

/// The song's •••: Play on Watch while a watch can take it, then the item
/// menu with Add Queue to Playlist.
private struct SongMenu: View {
  let song: QueueEntity

  @ObservedObject private var watch = WatchLink.shared
  @ObservedObject private var handoff = WatchLink.shared.handoff

  var body: some View {
    Menu {
      if watch.canHandOff { playOnWatch }
      ItemMenuItems(target: .playing(song), addsQueue: true)
    } label: {
      GlassCircle.label("ellipsis")
    }
  }

  private var playOnWatch: some View {
    Section {
      Button(
        handoff.phase == .sending ? "Sending to Watch…" : "Play on Watch",
        systemImage: "applewatch"
      ) {
        Task { await watch.playOnWatch() }
      }
      .disabled(handoff.phase == .sending)
    }
  }
}

/// The big play button: a disc in the text color inside a hairline ring,
/// which spins a tinted arc while the song loads or waits.
private struct PlayPauseButton: View {
  let tint: Color

  @EnvironmentObject private var player: PlayerViewModel
  @Environment(\.palette) private var palette

  private var isLoading: Bool { player.isLoading }

  var body: some View {
    Button(action: player.togglePlayback) {
      Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
        .font(.system(size: 32))
        .foregroundStyle(palette.background)
        .frame(width: 76, height: 76)
        .background(palette.text, in: Circle())
        .overlay {
          Circle().inset(by: -3).stroke(palette.hairline, lineWidth: 6)
          if isLoading {
            TimelineView(.animation) { context in
              let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(
                dividingBy: 1)
              Circle()
                .inset(by: -3)
                .trim(from: 0, to: 0.25)
                .stroke(tint, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .rotationEffect(.degrees(turn * 360 - 90))
            }
          }
        }
    }
    .buttonStyle(.plain)
  }
}

extension Font {
  /// The queue's source in the header's pill.
  fileprivate static let source = brand(14, relativeTo: .subheadline)
}
