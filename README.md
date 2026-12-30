<p align="center">
  <img src="docs/assets/github/banner.webp" alt="LisekMovie for iPhone" width="100%" />
</p>

<h1 align="center">LisekMovie for iPhone</h1>

<p align="center">
  <strong>Your films and series, on your iPhone.</strong><br />
  Native client for a self-hosted LisekMovie server: Swift · SwiftUI · AVPlayer · iPhone and iPad
</p>

<p align="center">
  <a href="https://github.com/LisekMovieApp/LisekMovie-iOS/releases"><img alt="Latest release" src="https://img.shields.io/github/v/release/LisekMovieApp/LisekMovie-iOS?sort=semver&label=release&color=bda24d" /></a>
  <a href="https://github.com/LisekMovieApp/LisekMovie-iOS/actions"><img alt="CI" src="https://img.shields.io/github/actions/workflow/status/LisekMovieApp/LisekMovie-iOS/ci.yml?branch=main&label=CI" /></a>
  <img alt="Swift" src="https://img.shields.io/badge/Swift-5-f05138?logo=swift&logoColor=white" />
  <img alt="SwiftUI" src="https://img.shields.io/badge/UI-SwiftUI-0d96f6?logo=swift&logoColor=white" />
  <img alt="AVPlayer" src="https://img.shields.io/badge/video-AVPlayer-555" />
  <img alt="iOS" src="https://img.shields.io/badge/iOS-16%2B-000000?logo=apple&logoColor=white" />
  <img alt="Platforms" src="https://img.shields.io/badge/platform-iPhone%20·%20iPad-555" />
  <a href="LICENSE"><img alt="License" src="https://img.shields.io/badge/license-MIT-555" /></a>
</p>

<p align="center">
  <a href="#what-v01-does">What works</a> ·
  <a href="#build">Build</a> ·
  <a href="#install-on-an-iphone-no-app-store">Install</a> ·
  <a href="#releases">Releases</a>
</p>

---

> [!NOTE]
> **Still in active development.** LisekMovie for iPhone is a work in progress: things change between versions and bugs can happen.
> If something does not work, use **Settings → Report a problem** in the app (on servers that accept reports) or [open an issue](https://github.com/LisekMovieApp/LisekMovie-iOS/issues).
>
> **Least supported client for now.** The iPhone app gets mostly visual updates for the time being.
> New features land first on [Desktop](https://github.com/LisekMovieApp/LisekMovie-Desktop) and [Android](https://github.com/LisekMovieApp/LisekMovie-Android):
> testing on iOS needs a real iPhone and a paid Apple Developer account, so changes here come slower.

Thin client for a self-hosted [LisekMovie](https://github.com/LisekMovieApp/LisekMovie-app)
server. The server is the only source of data; the app stores only the saved servers and
the session tokens of each server (in the Keychain).

**Status:** **0.3.0**: built by CI, not yet tested on a real iPhone.

## What it does

- Add servers by address (LAN/VPN over http, anything public over https) or pick one found on
  the home network; sign in with a password, or with a code or QR code approved on another
  device; keep several servers. The session renews itself.
- Home: hero, Continue watching, Top 10, Recently added, Recommended, Popular.
- Film and series libraries: poster grid with paging, sort and a title filter.
- Details: play / resume / start over, favourite and watched, seasons and episodes.
- Search for films, series and episodes.
- Playback: resumes where you stopped, previews on the seek bar, sound tracks and subtitles
  (also from separate files), Picture in Picture, AirPlay, progress reports to the server, the
  next episode at the end. The system's own player screen is a setting.
- Watching together: open a room for a film, send its code or link, or join somebody's room.
- Marks for titles whose file is missing or was replaced on the server.
- Downloads: films and episodes for watching offline (MP4, M4V and MOV files).
- Music: albums, artists, playlists, favourites, queue, lyrics; plays in the background with
  lock screen controls. Audiobooks: chapters, speed, bookmarks, sleep timer.
- Books: EPUB, PDF, comics, HTML and text, with bookmarks and the place kept on the server.
- Live TV: the server's channels and IPTV with the guide.
- The administrator's remote control, while the app is on the screen.
- The administrator's panel for administrators, in Settings: the server's own panel opened
  inside the app, already signed in (needs the server's `panel_ticket` feature; an older
  server asks for the password). Closing it ends its session.
- Polish and English interface (account language first, then the phone's, Polish by default).

Not yet: downloads of MKV files (the phone cannot open them), self-signed HTTPS certificates.
Subtitles from separate files are drawn by the app, so they are not seen in Picture in Picture,
on AirPlay or in the system's player.

None of it has been tried on a real iPhone: see [docs/TEST_IPHONE.pl.md](docs/TEST_IPHONE.pl.md) (in Polish).

## Build

No Mac is needed to get a build: GitHub Actions builds on macOS for every push to `main`
(workflow **CI**) and uploads an unsigned `.ipa` as the run's artifact.

On a Mac with Xcode 16:

```sh
brew install xcodegen
xcodegen generate          # writes LisekMovie.xcodeproj from project.yml
open LisekMovie.xcodeproj  # or: scripts/build-unsigned-ipa.sh
```

The Xcode project is generated and not committed: change `project.yml`, not the project.

## Install on an iPhone (no App Store)

Apple only runs apps signed for the device. Until the project has an Apple Developer account,
install the unsigned `.ipa` with [Sideloadly](https://sideloadly.io) (Windows or macOS):

1. Download `LisekMovie-…-unsigned.ipa` from the latest CI run (Artifacts) or from Releases.
2. Install iTunes and iCloud from apple.com (not the Microsoft Store versions) on Windows.
3. Connect the iPhone by USB, open Sideloadly, drop the `.ipa` in, enter an Apple ID, Start.
4. On the iPhone: Settings → General → VPN & Device Management → trust your Apple ID.
5. iOS 16+: Settings → Privacy & Security → Developer Mode → on (the phone restarts).

With a free Apple ID the app stops opening after 7 days: install it again (Sideloadly can
refresh it). A paid Apple Developer account ($99/year) gives one-year builds and TestFlight;
signing in CI will then use repository secrets (certificate and profile), never files in the repo.

## Releases

Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`, add
`docs/releases/vX.Y.Z.md` (ending with the "still in active development" note, as in the earlier files), push, then push tag `vX.Y.Z`. The **Release** workflow attaches the
unsigned `.ipa` and `SHA256SUMS` to a GitHub release. When the run waits
in vain for an ARM Mac, start **Release** by hand (Actions → Release → Run workflow) with the tag: it
uses an Intel one.

## Layout

- `LisekMovie/App`: app entry, state, language.
- `LisekMovie/Data`: API client and models (LisekMovie-Desktop `docs/SERVER_API.md`), servers, Keychain.
- `LisekMovie/Player`: video: from the server, downloaded, live; the player's controls.
- `LisekMovie/Audio`: music and audiobook players.
- `LisekMovie/Remote`: the administrator's remote control.
- `LisekMovie/Downloads`: files kept on the phone.
- `LisekMovie/UI`: screens and components; colours from LisekMovie-Desktop `docs/DESIGN_TOKENS.md`.
- `LisekMovie/Resources`: strings (`pl.lproj`, `en.lproj`), icon and logo.
- `docs/`: decisions (ADR) and release notes.
