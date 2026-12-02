#!/usr/bin/env python3
"""Serve a folder of audio files for the garmin-podcasts "Local MP3 server".

The Connect IQ app cannot read files copied to the watch over USB, so audio has
to be downloaded over the network (see the "Audio Content Provider" FAQ in the
Connect IQ SDK). This script publishes a directory as a single podcast:

    <base-url>/index.json
    <base-url>/<file>.mp3

Connect IQ refuses connections that are not secured with a certificate the watch
trusts: plain http and self-signed TLS both come back as -1001
(SECURE_CONNECTION_REQUIRED). Serve the files behind a trusted https endpoint
(a tunnel such as `cloudflared tunnel --url http://localhost:8080`, or your own
domain with a real certificate) and pass --certfile/--keyfile if you terminate
TLS here.

Usage:
    python serve.py --dir "C:\\Users\\me\\Music\\podcasts"
    python serve.py --dir ./mp3 --port 8080 --title "My MP3s" --artwork cover.jpg
    python serve.py --dir ./mp3 --certfile cert.pem --keyfile key.pem

Then on the watch: Settings -> Subscription service -> Local MP3 server, and set
"Local MP3 server URL" to the https base URL in Garmin Connect Mobile.
"""

import argparse
import datetime
import json
import os
import posixpath
import re
import socket
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import quote, unquote, urlparse

MEDIA_EXTENSIONS = (".mp3", ".m4a", ".wav")


# --------------------------------------------------------------------------- #
# Index building
# --------------------------------------------------------------------------- #
def guess_duration(path):
    """Return the duration in seconds.

    Uses mutagen when it is installed, otherwise falls back to a small MP3
    header parser so the watch can draw the progress bar without any
    third-party dependency.
    """
    try:
        from mutagen import File as MutagenFile  # type: ignore

        audio = MutagenFile(path)
        if audio is not None and getattr(audio, "info", None) is not None:
            length = getattr(audio.info, "length", None)
            if length:
                return int(round(length))
    except Exception:
        pass

    if path.lower().endswith(".mp3"):
        return guess_mp3_duration(path)

    return None


# MPEG audio bitrate tables (kbps), indexed by bitrate index
_MP3_BITRATES_V1_L3 = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0]
_MP3_BITRATES_V2_L3 = [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0]
_MP3_SAMPLE_RATES = {
    3: [44100, 48000, 32000],  # MPEG 1
    2: [22050, 24000, 16000],  # MPEG 2
    0: [11025, 12000, 8000],   # MPEG 2.5
}


def _read_id3_size(handle):
    """Return the size of a leading ID3v2 tag, or 0."""
    header = handle.read(10)
    if len(header) < 10 or header[:3] != b"ID3":
        return 0
    size = (
        (header[6] & 0x7F) << 21
        | (header[7] & 0x7F) << 14
        | (header[8] & 0x7F) << 7
        | (header[9] & 0x7F)
    )
    return size + 10


def guess_mp3_duration(path):
    try:
        file_size = os.path.getsize(path)
        with open(path, "rb") as handle:
            id3_size = _read_id3_size(handle)
            handle.seek(id3_size)

            # Locate the first frame sync
            buffer = handle.read(64 * 1024)
            offset = 0
            while offset + 4 <= len(buffer):
                if buffer[offset] == 0xFF and (buffer[offset + 1] & 0xE0) == 0xE0:
                    break
                offset += 1
            if offset + 4 > len(buffer):
                return None

            header = buffer[offset:offset + 4]
            version = (header[1] >> 3) & 0x03
            layer = (header[1] >> 1) & 0x03
            bitrate_index = (header[2] >> 4) & 0x0F
            rate_index = (header[2] >> 2) & 0x03

            if layer != 1 or rate_index == 3:  # Only layer III is handled
                return None

            sample_rate = _MP3_SAMPLE_RATES[version][rate_index]
            bitrates = _MP3_BITRATES_V1_L3 if version == 3 else _MP3_BITRATES_V2_L3
            bitrate = bitrates[bitrate_index] * 1000
            if not bitrate or not sample_rate:
                return None

            # VBR files carry the frame count in a Xing/Info header
            frame = buffer[offset:offset + 4 + 32 + 128]
            for marker in (b"Xing", b"Info"):
                position = frame.find(marker)
                if position >= 0 and len(frame) >= position + 12:
                    flags = int.from_bytes(frame[position + 4:position + 8], "big")
                    if flags & 0x01:
                        frames = int.from_bytes(frame[position + 8:position + 12], "big")
                        if frames:
                            samples_per_frame = 1152 if version == 3 else 576
                            return int(round(frames * samples_per_frame / sample_rate))

            audio_bytes = file_size - id3_size
            return int(round(audio_bytes * 8 / bitrate))
    except Exception:
        return None


def build_index(root, title, artwork):
    tracks = []

    for name in sorted(os.listdir(root), key=lambda n: n.lower()):
        if not name.lower().endswith(MEDIA_EXTENSIONS):
            continue

        full_path = os.path.join(root, name)
        if not os.path.isfile(full_path):
            continue

        entry = {
            "file": quote(name),
            "title": os.path.splitext(name)[0],
        }

        duration = guess_duration(full_path)
        if duration:
            entry["duration"] = duration

        tracks.append(entry)

    index = {"name": title, "tracks": tracks}
    if artwork:
        index["artwork"] = artwork

    return index


# --------------------------------------------------------------------------- #
# HTTP handler
# --------------------------------------------------------------------------- #
class Handler(BaseHTTPRequestHandler):
    server_version = "garmin-podcasts-local-mp3/1.0"

    # Set from main()
    root = "."
    title = "Local MP3s"
    artwork = None

    RANGE_RE = re.compile(r"^bytes=(\d*)-(\d*)$")

    def log_message(self, fmt, *args):
        sys.stdout.write(
            "%s - %s\n" % (self.address_string(), fmt % args)
        )
        sys.stdout.flush()

    def do_HEAD(self):
        self.handle_request(send_body=False)

    def do_GET(self):
        self.handle_request(send_body=True)

    # -- helpers ----------------------------------------------------------- #
    def handle_request(self, send_body):
        path = unquote(urlparse(self.path).path)
        path = posixpath.normpath(path)

        if path in ("/", ""):
            if send_body:
                self.send_index_page()
            return

        if path == "/index.json":
            index = build_index(self.root, self.title, self.artwork)
            payload = json.dumps(index, ensure_ascii=False, indent=2).encode("utf-8")
            self.send_bytes(200, "application/json; charset=utf-8", payload, send_body)
            return

        file_path = os.path.join(self.root, path.lstrip("/"))
        file_path = os.path.realpath(file_path)
        root_real = os.path.realpath(self.root)

        if not file_path.startswith(root_real + os.sep) or not os.path.isfile(file_path):
            self.send_bytes(404, "text/plain; charset=utf-8", b"Not found\n", send_body)
            return

        self.send_file(file_path, send_body)

    def send_index_page(self):
        index = build_index(self.root, self.title, self.artwork)
        rows = "\n".join(
            '<li><a href="/{0}">{1}</a></li>'.format(t["file"], t["title"])
            for t in index["tracks"]
        )
        html = (
            "<!doctype html><html><head><meta charset='utf-8'>"
            "<title>{0}</title></head><body><h1>{0}</h1>"
            "<p><a href='/index.json'>index.json</a></p><ul>{1}</ul>"
            "</body></html>"
        ).format(index["name"], rows)
        self.send_bytes(200, "text/html; charset=utf-8", html.encode("utf-8"), True)

    def send_bytes(self, status, content_type, payload, send_body):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        if send_body:
            self.wfile.write(payload)

    def send_file(self, file_path, send_body):
        size = os.path.getsize(file_path)
        content_type = "audio/mpeg"
        lower = file_path.lower()
        if lower.endswith(".m4a"):
            content_type = "audio/mp4"
        elif lower.endswith(".wav"):
            content_type = "audio/wav"

        start = 0
        end = size - 1
        status = 200

        range_header = self.headers.get("Range")
        if range_header:
            match = self.RANGE_RE.match(range_header.strip())
            if match:
                first, last = match.groups()
                if first:
                    start = int(first)
                if last:
                    end = min(int(last), size - 1)
                if start > end or start >= size:
                    self.send_response(416)
                    self.send_header("Content-Range", "bytes */%d" % size)
                    self.end_headers()
                    return
                status = 206

        length = end - start + 1

        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(length))
        self.send_header("Accept-Ranges", "bytes")
        if status == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (start, end, size))
        self.end_headers()

        if not send_body:
            return

        with open(file_path, "rb") as handle:
            handle.seek(start)
            remaining = length
            while remaining > 0:
                chunk = handle.read(min(64 * 1024, remaining))
                if not chunk:
                    break
                self.wfile.write(chunk)
                remaining -= len(chunk)


# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #
def lan_addresses():
    addresses = []
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            address = info[4][0]
            if address not in addresses:
                addresses.append(address)
    except Exception:
        pass
    return addresses


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--dir", default=os.getcwd(), help="folder with the audio files (default: current folder)")
    parser.add_argument("--port", type=int, default=8080, help="TCP port (default: 8080)")
    parser.add_argument("--host", default="0.0.0.0", help="bind address (default: 0.0.0.0; use 127.0.0.1 for the simulator only)")
    parser.add_argument("--title", default="Local MP3s", help="podcast title shown on the watch")
    parser.add_argument("--artwork", default=None, help="optional artwork file name inside --dir")
    parser.add_argument("--certfile", default=None, help="PEM certificate; enables HTTPS (required by Connect IQ, see README)")
    parser.add_argument("--keyfile", default=None, help="PEM private key used with --certfile")
    args = parser.parse_args()

    root = os.path.abspath(args.dir)
    if not os.path.isdir(root):
        sys.exit("Not a directory: %s" % root)

    if args.certfile and not args.keyfile:
        sys.exit("--certfile also requires --keyfile")
    if args.keyfile and not args.certfile:
        sys.exit("--keyfile also requires --certfile")

    Handler.root = root
    Handler.title = args.title
    Handler.artwork = args.artwork

    index = build_index(root, args.title, args.artwork)

    server = ThreadingHTTPServer((args.host, args.port), Handler)

    scheme = "https" if args.certfile else "http"
    if args.certfile:
        import ssl

        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(args.certfile, args.keyfile)
        server.socket = context.wrap_socket(server.socket, server_side=True)

    print("Serving %d track(s) from %s" % (len(index["tracks"]), root))
    print("  Local:    %s://127.0.0.1:%d/" % (scheme, args.port))
    for address in lan_addresses():
        print("  Network:  %s://%s:%d/" % (scheme, address, args.port))
    print()
    print("Set this as the 'Local MP3 server URL' in the Garmin Connect Mobile app settings,")
    print("for example: %s://%s:%d" % (scheme, lan_addresses()[0] if lan_addresses() else "192.168.1.10", args.port))
    print("Press Ctrl+C to stop.")

    try:
        server.serve_forever()
    except KeyboardInterrupt:
        print("\nStopped.")


if __name__ == "__main__":
    main()
