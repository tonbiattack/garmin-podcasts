# Garmin Podcasts

<img src="docs/img/icon.png" align="left" width="200" hspace="10" vspace="10">

*Garmin Podcasts* is a Garmin Connect IQ podcast app powered by [Podcast Index](https://podcastindex.org). No external service or subscription required: all you need is you watch!

Download your favorite episodes or keep your up-to-date with the most recent ones, organize your queue and resume listening from where you left.

## Features

- Free and Open Source
- No external service or subscription required, just your watch!
- [gpodder.net](https://gpodder.net/) support
- Subscription management
- Configurable playback queue
- Episode progress tracking, resume from where you left
- [Local MP3 server](docs/local-mp3.md): play your own files, with per-file resume
- Forerunner 165 Music (`fr165m`) support

## How to build

1. Install the latest [Garmin Connect IQ SDK](https://developer.garmin.com/connect-iq/sdk/) and a JDK;
2. Fetch the UI helpers: `git submodule update --init --recursive`;
3. Create a developer key (`monkeyc` refuses to build without one). Any RSA private key in PKCS#8 form works, for example:

   ```bash
   openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -out app/bin/developer_key.der
   ```

4. Optional, only for Podcast Index search: get a [Podcast Index API token](https://api.podcastindex.org/) and set it in `app/source/Secrets.mc` (copy `app/source/Secrets.mc.example`);
5. Build and run:

   ```bash
   monkeyc -f app/monkey.jungle -d fr165m -o app/bin/fr165m.prg -y app/bin/developer_key.der -l 0 -w
   monkeydo app/bin/fr165m.prg fr165m
   ```

   Replace `fr165m` with any product listed in `app/manifest.xml`.

Notes:

- `app/monkey.jungle` compiles the UI helpers directly from `libs/garmin-compact-lib/source`. The upstream barrel artifact is not used: it was built for an older SDK, does not list `fr165m`, and its prebuilt sources do not type-check with SDK 9.3.
- `-l 0` turns the type checker off. The original code (and the vendored library) calls instance methods statically, which the SDK 9.3 checker rejects; fixing that is out of scope for this app.

## Local MP3 files

Anything the watch can download it can also play offline. To listen to your own
MP3/M4A/WAV files, run [`server/local-mp3/serve.py`](server/local-mp3/serve.py) on
your PC, point the **Local MP3 server URL** setting at it, and download the
tracks like podcast episodes. Playback positions are kept per file and survive
app and watch restarts.

Connect IQ rejects plain HTTP and self-signed HTTPS (`-1001`), so the endpoint has
to be HTTPS with a certificate the watch trusts — see
[docs/local-mp3.md](docs/local-mp3.md) for the details and the CA-signed
workarounds (tunnel or DNS-01 certificate).

## Screenshots

<p align="center">
  <img src="docs/img/screenshots/screenshot0.png" width="200" />
  <img src="docs/img/screenshots/screenshot1.png" width="200" />
  <img src="docs/img/screenshots/screenshot2.png" width="200" />
</p>


## Links
- [How to use](https://lucasasselli.github.io/garmin-podcasts/how-to-use.html)
- [Local MP3 files](docs/local-mp3.md)
