#!/usr/bin/env python3
"""Relay OBS Virtual Camera frames to the 551UK OBS Bridge over USB or Wi-Fi."""
from __future__ import annotations
import argparse, socket, subprocess, sys, threading, time
from pathlib import Path

def forward_stderr(stream) -> None:
    for line in iter(stream.readline, b""):
        sys.stderr.buffer.write(line)
        sys.stderr.buffer.flush()

def make_ffmpeg_command(args: argparse.Namespace) -> list[str]:
    command = [args.ffmpeg, "-hide_banner", "-loglevel", "warning"]
    if args.ffmpeg_input:
        command += ["-f", "dshow", "-i", args.ffmpeg_input]
    else:
        command += ["-f", "dshow", "-i", "video=OBS Virtual Camera"]
    command += [
        "-an", "-vf",
        f"fps={args.fps},scale={args.width}:-2:flags=fast_bilinear",
        "-q:v", str(args.quality), "-f", "image2pipe",
        "-vcodec", "mjpeg", "pipe:1"
    ]
    return command

def connect_with_retry(host: str, port: int, timeout: float = 12.0) -> socket.socket:
    deadline = time.monotonic() + timeout
    last_error: OSError | None = None
    while time.monotonic() < deadline:
        try:
            return socket.create_connection((host, port), timeout=3)
        except OSError as exc:
            last_error = exc
            time.sleep(0.25)
    raise ConnectionError(f"Could not connect to {host}:{port}: {last_error}")

def run(args: argparse.Namespace) -> None:
    token = args.token
    if args.token_file:
        token = Path(args.token_file).read_text(encoding="utf-8").strip()
    if len(token) < 32:
        raise SystemExit("The 551UK OBS Bridge pairing token is missing or invalid.")

    forwarder: subprocess.Popen | None = None
    ffmpeg: subprocess.Popen | None = None
    connection: socket.socket | None = None
    try:
        if args.usb:
            command = [
                sys.executable, "-m", "pymobiledevice3", "usbmux", "forward",
                "--udid", args.udid, str(args.port), str(args.port)
            ]
            print("Starting USB port forward:", " ".join(command))
            forwarder = subprocess.Popen(
                command, stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )
            host = "127.0.0.1"
        else:
            host = args.phone

        connection = connect_with_retry(host, args.port)
        connection.sendall(f"551UKOBS/1 {token}\n".encode("utf-8"))
        print(f"Paired with 551UK OBS Bridge at {host}:{args.port}")

        command = make_ffmpeg_command(args)
        print("FFmpeg:", " ".join(command))
        ffmpeg = subprocess.Popen(
            command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0
        )
        assert ffmpeg.stdout is not None and ffmpeg.stderr is not None
        threading.Thread(target=forward_stderr, args=(ffmpeg.stderr,), daemon=True).start()
        print(f"Sending OBS Virtual Camera at {args.fps} fps, maximum width {args.width}. Press Ctrl+C to stop.")

        while True:
            chunk = ffmpeg.stdout.read1(64 * 1024)
            if not chunk:
                break
            connection.sendall(chunk)

        code = ffmpeg.wait()
        if code != 0:
            raise SystemExit(f"FFmpeg exited with code {code}")
    except KeyboardInterrupt:
        print("\nStopping OBS relay.")
    finally:
        if ffmpeg is not None and ffmpeg.poll() is None:
            ffmpeg.terminate()
            try: ffmpeg.wait(timeout=3)
            except subprocess.TimeoutExpired: ffmpeg.kill()
        if connection is not None:
            try: connection.shutdown(socket.SHUT_RDWR)
            except OSError: pass
            connection.close()
        if forwarder is not None and forwarder.poll() is None:
            forwarder.terminate()
            try: forwarder.wait(timeout=3)
            except subprocess.TimeoutExpired: forwarder.kill()

def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    target = parser.add_mutually_exclusive_group(required=True)
    target.add_argument("--usb", action="store_true", help="Use USBMux forwarding")
    target.add_argument("--phone", help="iPhone LAN IP for Wi-Fi mode")
    parser.add_argument("--udid", help="iPhone UDID (required with --usb)")
    token = parser.add_mutually_exclusive_group(required=True)
    token.add_argument("--token", help="Pairing token")
    token.add_argument("--token-file", help="Path to a text file containing the token")
    parser.add_argument("--port", type=int, default=5600)
    parser.add_argument("--ffmpeg", default="ffmpeg")
    parser.add_argument("--ffmpeg-input", help="DirectShow input name override")
    parser.add_argument("--fps", type=int, default=15)
    parser.add_argument("--width", type=int, default=1280)
    parser.add_argument("--quality", type=int, default=5)
    args = parser.parse_args()
    if args.usb and not args.udid: parser.error("--udid is required with --usb")
    if not 1 <= args.fps <= 30: parser.error("--fps must be between 1 and 30")
    if not 320 <= args.width <= 1920: parser.error("--width must be between 320 and 1920")
    if not 2 <= args.quality <= 15: parser.error("--quality must be between 2 and 15")
    run(args)

if __name__ == "__main__":
    main()
