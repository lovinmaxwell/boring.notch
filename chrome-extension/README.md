# Boring Notch — YouTube Music browser bridge

A Manifest V3 browser extension that lets Boring Notch show and control whatever is
playing in the **official YouTube Music web player** at `music.youtube.com`.

This is an alternative to the existing "YouTube Music" source, which drives the
third-party [Pear Desktop](https://github.com/pear-devs/pear-desktop) app. Both sources
work; pick one in **Settings → Media → Music Source**.

## How it fits together

```
YouTube Music tab or PWA window
  ├── src/player.js    MAIN world     reads #movie_player + navigator.mediaSession
  ├── src/content.js   isolated       relays page <-> service worker
  └── src/background.js service worker WebSocket client, 20s keepalive
        │
        │  ws://127.0.0.1:26539/?token=…   loopback only, extension Origin + pairing token
        ▼
  Boring Notch  (BrowserBridgeServer -> YouTubeMusicPWAController)
```

A browser extension cannot listen on a socket, so Boring Notch is the server and the
extension is the client. The listener binds `127.0.0.1` only and is started solely while
the "YouTube Music (Browser)" source is selected.

## Install

1. In Boring Notch, open **Settings → Media** and set **Music Source** to
   **YouTube Music (Browser)**. Copy the **pairing token** shown in the Browser Extension
   section.
2. Install the extension, open its options, paste the token and click **Save token**.
3. Open `music.youtube.com` and play something.

The token is generated per install and stored in the macOS Keychain. **Regenerate** in
Boring Notch disconnects the extension until the new token is pasted (see
[Security](#security)).

Until the extension is on the Chrome Web Store, step 2 is: `chrome://extensions` →
**Developer mode** on → **Load unpacked** → choose this `chrome-extension` folder.

Works in any Chromium browser with MV3 support — Chrome, Brave, Edge, Arc, Vivaldi —
including YouTube Music installed as a PWA/app window.

> If a YouTube Music tab was already open when you installed the extension, reload it.
> Content scripts are only injected into pages loaded after the extension.

## Permissions, and why each is needed

| Permission | Why |
|---|---|
| `storage` | the pairing token, an optional port override, and the enable toggle |
| `alarms` | revives the service worker if Chrome shuts it down mid-playback |
| `https://music.youtube.com/*` | the only site the extension reads or controls |

There is no `tabs` permission and no `<all_urls>`. The extension talks to exactly one
host and one loopback port, and sends nothing anywhere else.

## Security

Loopback is reachable by every process on the machine — including any web page the user has
open — so binding to `127.0.0.1` is not by itself an access control. The handshake must pass
two checks:

| Check | Keeps out |
|---|---|
| `Origin` is `chrome-extension://…` or `moz-extension://…` (set by the browser, not forgeable by page script) | websites, `curl`, scripts without an Origin |
| `token` query item equals the per-install pairing token from the Keychain (constant-time compare) | other installed extensions, local processes forging an extension Origin |

Additionally:

- The listener exists only while **YouTube Music (Browser)** is the selected source, and is
  closed when switching away.
- A connection that fails either check gets `403` and never becomes the active client, so it
  cannot disconnect a working extension. Unauthorised connections are capped.
- The extension connects to exactly one port (default 26539 or the override) so the token is
  never sent to other ports.
- Boring Notch never installs the extension; this folder is source only.

## Reading YouTube Music's state

Verified against the live site. The obvious sources are not all trustworthy, so:

| What | Source | Why not the obvious one |
|---|---|---|
| playing / paused | `navigator.mediaSession.playbackState` | `movie_player.getPlayerState()` reports buffering/unstarted during normal playback, and `#play-pause-button`'s `title` goes stale |
| title / artist / album | `navigator.mediaSession.metadata` | the DOM byline is "Artist • 613M views • 3.4M likes" on video entries |
| artwork | `mediaSession.metadata.artwork`, last entry | entries are listed smallest first |
| position | `video.currentTime` | — |
| duration | `movie_player.getDuration()` | `video.duration` is `NaN` for a moment after every track change |
| volume | `movie_player.getVolume()` (0–100) | `video.volume` is 0–1 |
| repeat | `ytmusic-player-bar[repeat-mode]` → `NONE`/`ALL`/`ONE` | — |
| favourite | `ytmusic-like-button-renderer[like-status]` | — |

`player.js` runs in the MAIN world because `#movie_player` is a page global and is not
reachable from an isolated content script. All selectors live in the `SEL` object at the
top of that file, so a YouTube Music redesign is a one-place fix.

## Wire protocol (v1)

Every message carries `v: 1`. JSON text frames.

**Extension → Boring Notch**

```jsonc
{ "v":1, "type":"hello", "client":"chrome-extension",
  "extensionId":"…", "extensionVersion":"1.0.0", "source":"youtube-music" }

{ "v":1, "type":"state", "state": {
    "hasTrack": true, "isPlaying": true,
    "title":"…", "artist":"…", "album":"…", "artworkUrl":"https://…",
    "duration": 210.5, "position": 12.25,
    "volume": 0.75, "isMuted": false,
    "repeatMode": "off" | "one" | "all", "isFavorite": false } }

{ "v":1, "type":"ping" }   // every 20s; also keeps the MV3 worker alive
{ "v":1, "type":"bye" }
```

Every field of `state` except `isPlaying` is optional. A missing field means "unchanged",
not "zero".

**Boring Notch → extension**

```jsonc
{ "v":1, "type":"welcome", "app":"BoringNotch" }
{ "v":1, "type":"pong" }
{ "v":1, "type":"error", "reason":"unauthorized" }
{ "v":1, "type":"command",
  "action":"play"|"pause"|"toggle"|"next"|"previous"|"seek"|"setVolume"
          |"toggleShuffle"|"toggleRepeat"|"setFavorite",
  "value": 42.5 }   // seek: seconds · setVolume: 0–1 · setFavorite: 0 or 1
```

## Troubleshooting

**Status stays "Not connected"** — Boring Notch must be running with **YouTube Music
(Browser)** selected; the listener only exists while that source is active.

**Nothing happens on a tab that was already open** — reload it. Content scripts are only
injected into pages loaded after the extension.

**Nothing updates after Chrome has been idle** — MV3 shuts service workers down after 30s
idle. The 20s keepalive normally prevents this, and an alarm plus the next page event
revives it. Reloading the YouTube Music tab always recovers.

**"unauthorized" / refused** — the pairing token is missing or stale. Copy it again from
Boring Notch → Settings → Media and save it in the extension options.

**Port already in use** — choose another port under **Advanced** in Boring Notch, and enter
the same value under **Advanced** in the extension's options.
