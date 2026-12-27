# Ownwave

![Ownwave on iPad, iPhone and Apple Watch](docs/images/hero.png)

Ownwave plays the music from your own [Navidrome](https://www.navidrome.org) server on Apple Watch, iPhone, iPad, Mac and in the car with CarPlay.

It started on the wrist: the watch app signs in to your server by itself, streams over Wi-Fi or cellular and plays what you downloaded when there is no connection at all, so the phone can stay at home. Play Something builds a mix from your listening history, and Keep Playing carries on when a queue runs out.

![Home, an album, Taste and Up Next on the iPhone](docs/images/iphone.png)

The app for iPhone, iPad and Mac plays the same library and adds downloads, playlists and smart playlists, a Taste tab that shows what the mixes have learned about you, widgets, Siri and AirPlay. With both apps installed, the iPhone can send albums to the watch and hand over whatever is playing.

Now Playing shows the lyrics too, and they follow the song, word by word where your server has the timing. Navidrome itself serves the lyrics inside your files or lying beside them; for every other song there is the [lyrics plugin](https://github.com/J0R6IT0/navidrome-lyrics-plugin), which looks them up on the web the moment a song is asked for.

![Now Playing with a song's lyrics on the iPad and the iPhone](docs/images/lyrics.png)

![Home, an album, Up Next and the library on the watch](docs/images/watch.png)

**Try it.** There is a [public TestFlight](https://testflight.apple.com/join/RUZva8eK). The Mac build is in it today; the build for iPhone, iPad and Apple Watch is still with Apple for review and shows up there as soon as it is through. The Mac app is also on the [releases page](https://github.com/docmeth02/ownwave/releases), signed and notarized. You need Navidrome 0.64 or newer and iOS, iPadOS or macOS 26, or watchOS 10. Something broken? Open an issue and attach the log from Settings > Diagnostics.

**Build it.** Open `Ownwave.xcodeproj` in Xcode 27 and run the "Ownwave" scheme, which brings the watch app and the widgets along. CarPlay and the widgets' App Group need their entitlements on your own developer team.

**Read more.** [What Ownwave does](docs/features.md) in detail, [how the smart mixes pick their songs](docs/smart-mixes.md), and [what is new](CHANGELOG.md) in each build.

Ownwave started as a fork of [flo](https://github.com/kepelet/flo) by Kelompok Penerbang Walet and keeps its MIT license. Thanks for the head start!
