# LisekMovie for iPhone

Native iOS client for a [LisekMovie](https://github.com/LisekMovieApp) media server: SwiftUI interface,
AVPlayer playback, the same look as the web panel and the Android app.

**Status: v0.1.0, first version, not yet tested on a real iPhone.**

## What v0.1 does

- Add servers by address (LAN/VPN over http, anything public over https), sign in, keep several servers.
- Home: hero, Continue watching, Top 10, Recently added, Recommended, Popular.
- Film and series libraries: poster grid with paging, sort and a title filter.
- Details: play / resume / start over, favourite and watched, seasons and episodes.
- Search for films, series and episodes.
- Playback with the system player: resumes where you stopped, reports progress to the server
  (play, pause, seek, heartbeat, stop), plays the next episode at the end.
- Polish and English interface (account language first, then the phone's, Polish by default).

Not yet: music, audiobooks, e-books, live TV, subtitles and audio track choice before play,
Picture in Picture, offline downloads, self-signed HTTPS certificates.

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
`docs/releases/vX.Y.Z.md`, push, then push tag `vX.Y.Z`. The **Release** workflow attaches the
unsigned `.ipa` and `SHA256SUMS` to a GitHub release.

## Layout

- `LisekMovie/App`: app entry, state, language.
- `LisekMovie/Data`: API client and models (LisekMovie-Desktop `docs/SERVER_API.md`), servers, Keychain.
- `LisekMovie/Player`: playback session and the system player screen.
- `LisekMovie/UI`: screens and components; colours from LisekMovie-Desktop `docs/DESIGN_TOKENS.md`.
- `LisekMovie/Resources`: strings (`pl.lproj`, `en.lproj`), icon and logo.
- `docs/`: decisions (ADR) and release notes.
