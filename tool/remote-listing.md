# SongVoter Remote

Chrome Web Store listing draft · Entertainment · English

## Summary

Control a selected YouTube or YouTube Music tab from your SongVoter party and show guests which request is playing.

## Description

Host a SongVoter party from your computer. Guests scan the QR code, request
songs and vote from their phones. Keep the requests and playback controls
together while YouTube plays in its own tab.

1. Open https://songvoter.party/app and create a party.
2. Select YouTube player. Start a track on YouTube or YouTube Music in a second tab.
3. Click SongVoter Remote in that tab and choose Connect player in SongVoter.

Play or pause, go back or forward where the player supports it, or open a
voted request. Open queue sends a snapshot of the party queue to YouTube.
Reopen the queue to include new votes. A multi-track snapshot opens as
an unlisted queue in regular YouTube, visible to anyone with its link. YouTube handles ads, account requirements and availability.

When you connect, Remote shares the selected tab’s current video ID and
playback state with your SongVoter tab. Only a matching party request is sent
to SongVoter to show guests what is playing. Disconnect from the host view
at any time. The player can continue to play independently.

Requires the free SongVoter web app. Guests need only a browser.
SongVoter Remote is an independent extension from Coflnet GmbH.

## Dashboard details for the publisher

* Support and homepage https://songvoter.party/remote/
* Privacy https://songvoter.party/remote/privacy/
* Single purpose — control the selected native YouTube player and reflect its
  current request on the paired SongVoter host screen.
* activeTab — grants access to the player chosen with the toolbar button.
* scripting — reads the current watch ID and media state in that tab and
  activates a native control or opens a request when the host asks.
* storage — session-only tab IDs, host document ID and selected player origin.
* Site access — the content script bridges the top-level SongVoter app at
  https://songvoter.party/app* to the extension. It requires the exact /app path.
* Remote code — none. All injected code is packaged in the ZIP.
* Disclose browsing activity, website content and user activity conservatively.
  A selected watch ID and player state pass to the local host tab. A matching
  party song identifier goes to SongVoter over HTTPS for the party display.
  Song requests go to YouTube when opened. No recording, sale, advertising,
  third-party analytics, background playback automation or credential access.
  The website’s optional Google playlist connection works separately.
* Verify privacy certifications, publisher contact, distribution and YouTube
  terms before sending for review. No store approval is implied.

## Reviewer test instructions

1. Install the uploaded ZIP. Use a fresh desktop profile, then follow the three
   steps above. Select a publicly playable video. No SongVoter credentials are
   needed. Decline optional cookies or complete any YouTube prompts in YouTube.
2. Paste the same watch link into SongVoter search and request it. Confirm
   that the host displays the matching request. Click Play or pause twice.
   On a YouTube playlist, try Next or Previous.
3. Add a second request and click its play button. Check that the selected
   player opens the request. YouTube may require a click in the player.
4. Click Disconnect player. Confirm the controls disappear and playback
   continues in its own tab. End the test party.
