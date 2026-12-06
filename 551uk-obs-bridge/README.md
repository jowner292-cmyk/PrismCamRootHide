# 551UK OBS Bridge

A separate Dopamine-rootless add-on for 551UK Virtual Cam. It is not a replacement or repack of com.551uk.virtualcam.

## What it does

- Captures the Windows OBS Virtual Camera using FFmpeg DirectShow.
- Relays JPEG frames to the iPhone using a token-paired TCP connection (MJPEG).
- On the iPhone, a small daemon stores the newest complete JPEG in this add-on's private directory.
- A narrow mediaserverd adapter watches 551UK's own AVAssetReaderTrackOutput decoder return. It substitutes pixels only when the actual callsite belongs to VCamCore.dylib and 551UK's masterEnabled, enabled, and mediaType=video settings are all active.
- The source selector is added directly to 551UK's existing floating overlay, beside Choose Media and Toggle Virtual Camera.
- Selecting OBS or 551UK Media is exclusive: the adapter only substitutes frames when the phone overlay is set to OBS.
- If OBS disconnects, the latest frame becomes stale and the adapter leaves 551UK's original decoded frame untouched.
- For 551UK's own Core Image render call, the add-on requests the decoded image's source colour space; this requires an on-device A/B check against the stock renderer.

The add-on applies a libSandy profile granting mediaserverd read/write access only to /var/mobile/Media/DCIM/551UK-OBS-Bridge. It does not change 551UK's own sandbox profile. The add-on does not replace or patch 551UK's camera-pipeline hook. It does not edit 551UK's preference file, media files, launch daemons, microphone path, or app whitelist. This first adapter is video-only: the existing 551UK virtual microphone/audio source remains as configured in 551UK.

## Build

Build from this folder using Theos with the rootless package scheme:

    make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless ARCHS="arm64 arm64e" TARGET=iphone:clang:latest:16.0

The package identifier is com.gtgt.551ukobsbridge (v0.1.3); the output is a separate 551UK-OBS-Bridge DEB. It depends on 551UK Virtual Cam 2.5.37 or newer.

## Install and pair

1. Install the add-on DEB in Sileo. It adds only its own tweak, listener daemon, and launch daemon.
2. In the existing 551UK settings, enable Master Enable, tap Apply as required by 551UK, and enable Toggle Virtual Camera with video selected. The add-on does not change these controls for you.
3. Open the 551UK floating overlay. A third action, **Use OBS Video / Use 551UK Media**, appears alongside Choose Media and Toggle Virtual Camera. This switch controls which source the bridge supplies; it does not change 551UK's own enable toggle.
4. The token is stored at /var/mobile/Media/DCIM/551UK-OBS-Bridge/token.txt. Copy it to the PC with Filza or AFC. For example, with pymobiledevice3:

       py -3.12 -m pymobiledevice3 afc pull --udid 00008030-000C25460AFA802E /DCIM/551UK-OBS-Bridge/token.txt .\551uk_token.txt

5. Start OBS and click Start Virtual Camera. Ensure FFmpeg is installed and ffmpeg.exe is on PATH.
6. From this folder, start the relay over USB:

       py -3.12 tools\obs_relay.py --usb --udid 00008030-000C25460AFA802E --token-file .\551uk_token.txt

   Or over Wi-Fi, with both devices on the same trusted LAN:

       py -3.12 tools\obs_relay.py --phone IPHONE_LAN_IP --token-file .\551uk_token.txt

Press Ctrl+C to stop the relay. The phone listener remains available for the next connection.

## Runtime status

The daemon writes daemon-status.plist; the camera adapter writes camera-status.plist under /var/mobile/Media/DCIM/551UK-OBS-Bridge/. framesReceived in the daemon status confirms transport; active=true in camera status confirms the 551UK decoder adapter actually replaced a frame.

## Compatibility notes

Target: iPhone 11 Pro Max, iOS 16.0, Dopamine rootless, 551UK Virtual Cam 2.5.37.

The adapter first applies its own libSandy directory permission, then does not install its AVFoundation hook at all unless 551UK Master Enable is already on when mediaserverd starts. After changing that master setting, use 551UK's normal Apply/Respring action. Once loaded, the camera integration is intentionally fail-open and strictly scoped to calls originating in VCamCore.dylib. The original camera sample is returned unchanged whenever the 551UK configuration is off, the caller is another component, no current OBS frame exists, or frame conversion fails.

This source must be built and runtime-tested with 551UK enabled on the target phone before being treated as a verified release. A successful compile confirms packaging, not camera compatibility. The package is separate; never install it alongside another experimental broad camera hook.
