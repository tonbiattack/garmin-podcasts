---
layout: page
title: "Local MP3 files"
---

- [What it does](#what-it-does)
- [How it works](#how-it-works)
- [Setup](#setup)
- [Network requirements](#network-requirements)
- [Troubleshooting](#troubleshooting)
- [Verification status](#verification-status)

## What it does

The **Local MP3 server** provider turns a folder on your PC into a podcast that
the watch can download. It is meant for files that are not published as a feed:
DRM-free MP3/M4A/WAV recordings, audiobooks you own, or your own music.

Once an episode is downloaded it behaves like any other podcast episode:

- it is stored in the watch media cache and plays without the PC or the phone;
- the playback position is remembered per file, so selecting the same file again
  resumes where you stopped — also after the watch or the app restarts;
- it can be added to the playback queue and deleted from the watch.

## How it works

Connect IQ apps **cannot read files copied to the watch over USB**. The Audio
Content Provider API only gives an app access to media it downloaded itself
through `Communications.makeWebRequest()` into the encrypted media cache (see
the "Audio Content Provider" FAQ in the Connect IQ SDK).

So the desktop side publishes the folder as a tiny JSON index:

```
<base-url>/index.json
<base-url>/<file>.mp3
```

and the watch downloads the files it needs, exactly like podcast episodes.

`index.json` is generated on every request by
[`server/local-mp3/serve.py`](https://github.com/tonbiattack/garmin-podcasts/blob/main/server/local-mp3/serve.py):

```json
{
  "name": "My MP3s",
  "tracks": [
    { "file": "01%20Track.mp3", "title": "01 Track", "duration": 1234 }
  ]
}
```

`file` may be a relative path or an absolute `http(s)://` URL, `title` and
`duration` (seconds) are optional. File names are URL-encoded; absolute URLs are
used unchanged, which also lets you mix in episodes hosted elsewhere.

Each track gets a stable id derived from its file name
(`<podcast id>_<sha1(file name)>`), so reordering the folder or adding files does
not reset playback positions.

## Setup

1. Start the server on the PC that has the files:

   ```bash
   python server/local-mp3/serve.py --dir "C:\Users\me\Music\my-mp3s"
   ```

   Use `--title`, `--artwork cover.jpg`, `--port` to customise the listing.
2. Make it reachable over HTTPS (see [Network requirements](#network-requirements)).
3. In Garmin Connect Mobile, open the app settings and set
   **Local MP3 server URL** to the base URL, e.g. `https://my-mp3s.example.com`.
4. On the watch open the music player → **Manage** → **Music Providers** →
   **Podcasts** → **Settings** → **Subscription service** → **Local MP3 server**.
5. Open **Manage Episodes** → **Download**, pick the tracks and confirm the sync.
6. Play them from the music player like any downloaded episode.

## Network requirements

Connect IQ only accepts connections that use HTTPS **with a certificate the
watch trusts**. This was measured in the simulator (Forerunner 165 Music 5.2.0,
SDK 9.3.0):

| Endpoint | Result |
| --- | --- |
| `http://<lan-ip>:8080/index.json` | `-1001` (SECURE_CONNECTION_REQUIRED) |
| `https://<lan-ip>` with a self-signed certificate | `-1001` |
| `https://self-signed.badssl.com/` | `-1001` |
| `https://example.com/` | `200` |

Both plain HTTP and self-signed certificates are rejected before any data is
transferred (the PC server never sees the request in those cases). Only
CA-signed certificates work.

Practical options:

- **Tunnel with a trusted certificate** — e.g.
  `cloudflared tunnel --url http://localhost:8080` or `ngrok http 8080`. This
  gives you an `https://…` URL with a valid certificate. The PC and the phone
  need internet for the tunnel while you download; playback itself stays
  offline.
- **Your own domain** — point a DNS record at the LAN address and issue a
  certificate with a DNS-01 challenge (Let's Encrypt). The watch resolves the
  name through the phone, so no local DNS setup is needed. Keep in mind that
  some networks block public names that resolve to private addresses.
- `serve.py --certfile cert.pem --keyfile key.pem` terminates TLS itself, but
  the certificate still has to be trusted by the watch: a self-signed one is not.

{% include note.html content="The watch cannot install custom root certificates, so a certificate that only your PC trusts is not enough." %}

## Troubleshooting

| Symptom | Likely cause |
| --- | --- |
| Alert `Unable to load index.json from the local MP3 server (-1001)` | The URL is `http://` or the certificate is not trusted. Use an `https://` endpoint with a CA-signed certificate. |
| Alert `Local MP3 server URL not set!` | Set **Local MP3 server URL** in the app settings. |
| Alert with the same message and a `404` | The URL does not point at a directory served by `serve.py`, or `/index.json` is missing. |
| No tracks in **Manage Episodes** → **Download** | The index returned no `tracks` entries, or the files have an unsupported extension (only `.mp3`, `.m4a`, `.wav`). |
| Download fails | The `file` entries in `index.json` must be reachable from the watch: relative names are resolved against the base URL. |
| Position not resumed | Positions are stored when playback pauses, stops, is skipped or the app is closed; a file that was never started has nothing to resume. |

## Verification status

Verified with SDK 9.3.0 (`monkeyc -d fr165m`), compiled cleanly; the simulator
run reaches the configured server URL and reports `-1001` for HTTP and
self-signed HTTPS, as described above.

Not verified without hardware: downloading a track over a trusted HTTPS
endpoint, playback through the watch's media player, and resume-after-reboot.
Those steps need a real Forerunner 165 Music and are listed in the issue as
device checks.
