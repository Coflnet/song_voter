# SongVoter

Scan the host's QR, add a song, and heart your favourites. A guest profile is
created automatically and saved on the device. No email, password, or account
screen is required. The server stores favourites for this device profile.

Host on Android or open [the web app](https://songvoter.party/app) for local
files and YouTube. Keep the player and QR screen open on the speaker device.
Guests can request songs with a YouTube or YouTube Music link. Only private
playlists require a connected Google account. Guests can join, search and
vote without signing in.

## Host controls

* Choose **Add local files** on the web or **Local library** on Android and
  select MP3, WAV or FLAC files. Tap **Start the
  music** or **Next song**. The host keeps the files and filenames on this
  device. Reopening the app or ending the party clears the selection.
* Open **Local library** again to add, reorder or remove queued tracks. Local
  playback preserves votes. On the web, the local queue stops after the last
  file. Switch to **YouTube player** to open requests. On Android,
  **Play party queue** takes the next voted request right away.
* Use the settings beside **Auto DJ** for a 1–16 second fade. Very short
  tracks get shorter fades. Drag the slider during a mix or tap **Finish mix**.
  Turn Auto DJ off for end-to-end playback without crossfading.
* **Align local beats** estimates tempo and beat positions at each end of a
  file. With a clear pulse, nearby tempos match within an 8% speed adjustment
  before returning to normal. Pitch follows speed. Uncertain beats fall back
  to a regular crossfade.
* Only local files overlap. On Android, keep the YouTube player visible.
  SongVoter skips unavailable uploads for the current host session and tries
  the next queued file or voted song. Votes stay intact. If nothing else can
  play, retry, add another version or open YouTube Music. The official link
  leaves SongVoter and playback depends on YouTube. Return to the party screen
  to continue the queue. Temporary player interruptions still offer Retry.

## Desktop browser

**Open queue** sends a snapshot of up to 30 ranked videos to YouTube.
The native player chooses when to advance. Reopen the queue to include
changes. A YouTube Music tab handles single requests or a saved playlist.
Temporary multi-track queues open in regular YouTube.

[SongVoter Remote](https://songvoter.party/remote/) links a selected player
tab to a single host document. Click the extension on the playing tab, then
**Connect player** in the host view. Only the matching SongVoter request is
reported to the party. Use **Disconnect player** before leaving the host
screen. Close or pause the separate YouTube tab to stop audio.

The optional **Sync private playlist** control requires a Google web OAuth
client on the API with the YouTube Data API enabled. Register
`https://songvoter.party/api/import/youtube/callback`. The host authorizes
`youtube.force-ssl` separately from read-only imports. The host view updates
the dedicated playlist when its ranked requests change. YouTube can cache an
open playlist. **Stop sync** removes the credentials for this party.

## Develop

Use Flutter **3.47.5** / Dart 3.13 or newer compatible versions:

```
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter run --dart-define=API_BASE_URL=http://127.0.0.1:4200
flutter build web --release && sh tool/fingerprint-web.sh
flutter build apk --debug
```

For an Android emulator use `http://10.0.2.2:4200`. Production defaults to
`https://songvoter.party`; the web app uses its current origin and nginx proxies
the API. Serve the web build through nginx so `/join/<code>` opens the app.

### Remote checks and packaging

Run `NODE_PATH=../SongVoter/tests/browser/node_modules node --test tool/remote-test.cjs`
with the backend browser test dependencies installed and Chromium available.
The test uses isolated player fixtures. The web build needs `zip` and places
the extension at `build/web/downloads/songvoter-remote.zip`.
[Store listing and review instructions](tool/remote-listing.md).

### Private Spotify testing

The public client and API disable Spotify. A previously connected profile can
still use **Your device profile** to disconnect. For private Android tests, set
`spotify__enabled=true` on an isolated API with its own Spotify configuration.
Run the client with `--dart-define=SPOTIFY_TEST=true` and
`--dart-define=API_BASE_URL=<private API origin>`. Select **Test Spotify instead**
to use App Remote with a signed-in Premium account.

Configure the Spotify developer app with package/bundle ID
`com.coflnet.songvoter`, your signing certificate's SHA-1, and redirect URI
`com.coflnet.songvoter://spotify-callback`. The public client ID comes from
`/api/config`; no client secret is included in the app. Register each testing
account with Spotify when the provider app is in development mode. Check
the installed APK with `apksigner verify --print-certs`. The current release
SHA-1 is `4B:41:F7:9B:3D:F9:60:51:B7:73:27:A0:3F:B1:00:6E:46:54:93:C8`.

### Android releases

A release requires `android/key.properties` with `storeFile`, `storePassword`,
`keyAlias`, and `keyPassword`. It never falls back to debug signing. Private keys
and this properties file are excluded from Git and container contexts. The
Android release workflow reads `ANDROID_KEYSTORE_BASE64` and
`ANDROID_KEYSTORE_PASSWORD` from encrypted repository secrets and publishes
`songvoter.apk` plus its SHA-256 checksum. Increment the pubspec version before
running another release. Back up the signing identity securely.

Debug APKs are test artifacts only. CI builds the Android test APK and the
website; the shared Coflnet workflow promotes the website image into `../fleet`.
Apple builds require macOS/Xcode and an Apple signing identity; they cannot be
validated on the Linux development host.

## Languages and playlist imports

The app follows the device/browser language (German and English). Website language
links persist the choice; `/app?lang=de` overrides it for the guest app. Static
`/de/`, `/how-it-works/` and `/de/so-funktionierts/` pages have canonical and hreflang
links and are listed in `/sitemap.xml`. They work without JavaScript.

After scanning a party QR, tap **Use my favourites** or **YouTube**.
The YouTube button opens read-only OAuth when disconnected, then returns to the
same anonymous profile and party with a list picker. Tapping a list imports it.
The YouTube playlist-link fallback also works without connecting an account.
Existing favourites stay saved, duplicates count once, and imports fill at most
30 spaces. Private liked songs are available in the connected list picker.

Configure Google web OAuth credentials on the backend and register
`https://songvoter.party/api/import/youtube/callback` with Google. Enable the
YouTube Data API and `youtube.readonly` consent. Testing apps need eligible
test accounts.
The Android/iOS return scheme is `com.coflnet.songvoter://import-callback`.
Provider tokens stay encrypted on the server; an OAuth return requires both the
original profile session, a device-held proof, and a one-time receipt from the
provider return before connecting the account.

## Extend

* `api.dart`: secure device identity, background proof of work, token renewal.
* `party_state.dart`: favourites, invite joins, queue updates, and request errors.
* `playback/playback.dart`: provider-independent playback coordinator. Provider
  end events carry a source ID; the API also checks the playback version so a
  duplicate or delayed callback cannot skip a song.
* `playback/native_adapters.dart`: YouTube and Spotify adapters. Add another
  adapter plus its backend `IMusicCatalog` implementation for a new provider.
* `app.dart` / `host_stage.dart`: guest interface and persistent host QR/player.
* `import_sheet.dart`: account connection, list selection and import feedback.
* `strings.dart`: German translations for shared UI and server messages.

Favourites belong to the profile that created them. Clearing app/browser storage
loses the anonymous profile; it is intentionally not recoverable by guessing a
public profile ID. Proof of work and rate limits raise the cost of anonymous
spam, while normalizing each profile's contribution keeps long lists from
multiplying its influence. They do not establish a unique real-world person.

Everything is free. Paid priority is disabled. Any future boost must be awarded
by a verified backend payment event, with provider policy review first; a client
must never be able to set its own priority.

## Verification

`flutter test` covers proof compatibility, mobile onboarding, join links,
provider switching, duplicate callbacks, pauses, and retrying failed playback.
`../SongVoter/tests/browser` covers a real Chromium guest against the live local
API/database. CI also runs `integration_test/host_test.dart` on an Android emulator, checking
host creation, persistent QR visibility in both orientations, and ending a party.
Use the backend's test runner with `ANDROID_DEVICE=emulator-5554` to reproduce
both browser and native tests. Add `LIVE_PLAYBACK=true` on a provider-accessible
emulator to test actual YouTube start/pause/resume and automatic advance on end.
Spotify authorization and audible playback still need a Premium test account
and the registered app signing fingerprint; they are not simulated as success.

Production and browser-test builds run `sh tool/fingerprint-web.sh` after
`flutter build web`. The entrypoint, bootstrap, site script and stylesheet use
content hashes so cached assets cannot mix versions after OAuth redirects.
