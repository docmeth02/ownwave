//
//  LyricsView.swift
//  Ownwave
//

import SwiftUI

/// The song's lyrics, over the cover's place or in a panel. Synced ones
/// scroll with the song and seek it at a tap. Its owner gives it a new
/// identity per queue entry, so nothing of one song shows over the next.
struct LyricsView: View {
  let songId: String
  let font: Font
  /// What a pull down at the top does; nil where the lyrics stay.
  var close: (() -> Void)?

  @EnvironmentObject private var player: PlayerViewModel
  /// Nil while an answer is on its way.
  @State private var answer: LyricsStore.Answer?
  @State private var canReachServer = ConnectivityMonitor.shared.canReachServer
  /// Counted up to ask again: at Try Again, and when the server comes
  /// within reach or goes out of it.
  @State private var loads = 0

  var body: some View {
    Group {
      switch answer {
      case nil:
        StateView(kind: .loading)
      case .found(let lyrics):
        LyricsText(lyrics: lyrics, font: font, close: close, clock: player.clock)
      case .noLyrics:
        StateView(kind: .empty("No lyrics for this song"), systemImage: Glyph.lyrics)
      case .unavailable where canReachServer:
        StateView(kind: .error("Could not load the lyrics") { loads += 1 })
      case .unavailable:
        StateView(kind: .empty(.notAvailableOffline), systemImage: Glyph.lyrics)
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .onReceive(ConnectivityMonitor.shared.canReachServerChanges) { reachable in
      guard reachable != canReachServer else { return }
      canReachServer = reachable
      loads += 1
    }
    // A kept answer returns at once.
    .task(id: loads) { await load() }
  }

  private func load() async {
    #if DEBUG
      if let sample = Self.debugSample {
        (answer, canReachServer) = (sample.answer, sample.canReachServer)
        return
      }
    #endif
    answer = LyricsStore.shared.kept(for: songId)
    // A song skipped past is not asked about: each first request sends the
    // server out to its sources.
    guard (try? await Task.sleep(for: Self.settle)) != nil else { return }
    let loaded = await LyricsStore.shared.lyrics(for: songId)
    guard !Task.isCancelled else { return }
    answer = loaded
  }

  private static let settle: Duration = .milliseconds(400)
}

/// The lines in a scroll view. Synced ones keep the line being sung about a
/// third from the top, until a scroll by hand holds them for a moment.
private struct LyricsText: View {
  let lyrics: Lyrics
  let font: Font
  let close: (() -> Void)?
  /// Observed, so a seek moves the highlight of a paused song too.
  @ObservedObject var clock: PlayerClock

  @EnvironmentObject private var player: PlayerViewModel
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var isFollowing = true
  @State private var phase = ScrollPhase.idle

  private static let spacing: CGFloat = 14
  /// How far the text fades out at the top and the bottom.
  private static let fade: CGFloat = 28
  /// Where the line being sung is held: a third from the top.
  private static let anchor = UnitPoint(x: 0.5, y: 0.33)
  /// How long a scroll by hand holds the text.
  private static let hold: Duration = .seconds(4)
  /// How far ahead of the song the text runs: a line is read before it is
  /// heard, and the lines are looked at only five times a second.
  private static let lead = 0.3

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        // Lines need no more than five looks a second; the line being sung
        // redraws its words itself.
        TimelineView(
          .animation(minimumInterval: 0.2, paused: !lyrics.isSynced || !player.isPlaying)
        ) { _ in
          let current = lyrics.lineIndex(at: position)
          lines(current)
            .onChange(of: lyrics.isSynced && isFollowing ? current ?? 0 : nil, initial: true) {
              old, line in
              guard let line else { return }
              // The first one is where the text opens.
              withAnimation(reduceMotion || old == line ? nil : .smooth(duration: 0.5)) {
                proxy.scrollTo(line, anchor: Self.anchor)
              }
            }
        }
        .padding(.vertical, Self.fade)
      }
    }
    .scrollIndicators(.hidden)
    .onScrollPhaseChange { old, new, context in
      phase = new
      if new == .interacting { isFollowing = false }
      let geometry = context.geometry
      if old == .interacting,
        geometry.contentOffset.y + geometry.contentInsets.top < -NowPlayingView.threshold
      {
        close?()
      }
    }
    .task(id: phase) {
      guard phase == .idle, !isFollowing, (try? await Task.sleep(for: Self.hold)) != nil
      else { return }
      isFollowing = true
    }
    .mask {
      VStack(spacing: 0) {
        LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
          .frame(height: Self.fade)
        Color.black
        LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
          .frame(height: Self.fade)
      }
    }
  }

  private var position: Double {
    #if DEBUG
      if let sample = LyricsView.debugSample { return sample.position }
    #endif
    return player.position + Self.lead
  }

  private func lines(_ current: Int?) -> some View {
    VStack(alignment: .leading, spacing: Self.spacing) {
      ForEach(Array(lyrics.lines.enumerated()), id: \.offset) { index, line in
        if !line.isBlank {
          row(line, isCurrent: index == current)
        } else if index > 0, !lyrics.lines[index - 1].isBlank {
          // One gap for a pause, however many empty lines it has.
          Color.clear.frame(height: Self.spacing)
        }
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  @ViewBuilder private func row(_ line: Lyrics.Line, isCurrent: Bool) -> some View {
    if let section = line.section {
      Text(section).font(.meta.weight(.semibold)).foregroundStyle(palette.secondary)
    } else if let start = line.start {
      Button {
        seek(to: start)
      } label: {
        Group {
          if isCurrent, !line.words.isEmpty {
            TimelineView(.animation(paused: !player.isPlaying)) { _ in
              SungWords(words: line.words, position: position)
            }
          } else {
            Text(line.text)
              .foregroundStyle(isCurrent ? palette.text : palette.secondary)
              .animation(.smooth(duration: 0.3), value: isCurrent)
          }
        }
        .lyricLine(font)
      }
      .buttonStyle(.plain)
      .accessibilityLabel(line.text)
      .accessibilityAddTraits(isCurrent ? .isSelected : [])
      .accessibilityHint("Plays from here")
    } else {
      Text(line.text).foregroundStyle(palette.text).lyricLine(font)
    }
  }

  /// Lyrics of a longer cut have lines past this song's end.
  private func seek(to start: Double) {
    guard start < player.totalDuration else { return }
    player.seek(to: start / player.totalDuration)
    isFollowing = true
  }
}

/// A line whose words fill in as they are sung: the muted text under the
/// same text in the full color, drawn as far as each word is sung.
private struct SungWords: View {
  let words: [Lyrics.Word]
  let position: Double

  @Environment(\.palette) private var palette

  /// A word is lit within this long of its start.
  private static let sweep = 0.3

  var body: some View {
    let text = words.reduce(Text(verbatim: "")) { line, word in
      let word = Text(verbatim: word.text)
        .customAttribute(Sung(progress: word.progress(at: position, within: Self.sweep)))
      return Text("\(line)\(word)")
    }
    text
      .foregroundStyle(palette.secondary)
      .overlay { text.foregroundStyle(palette.text).textRenderer(SungRenderer()) }
  }

  private struct Sung: TextAttribute {
    let progress: Double
  }

  private struct SungRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
      for run in layout.flatMap({ $0 }) {
        guard let progress = run[Sung.self]?.progress, progress > 0 else { continue }
        guard progress < 1 else {
          context.draw(run)
          continue
        }
        var word = context
        var sung = run.typographicBounds.rect
        sung.size.width *= progress
        word.clip(to: Path(sung))
        word.draw(run)
      }
    }
  }
}

extension View {
  fileprivate func lyricLine(_ font: Font) -> some View {
    self.font(font)
      .multilineTextAlignment(.leading)
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
  }
}

extension Font {
  /// A line of lyrics in the cover's place.
  static let lyrics = brand(22, relativeTo: .title2)
  /// A line of lyrics in a wide window's panel.
  static let panelLyrics = brand(30, relativeTo: .title)
}
