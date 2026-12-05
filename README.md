# PrismCam for Dopamine Rootless

Clean-room virtual-camera MVP for an iPhone 11 Pro Max (A13/arm64e) running standard Dopamine rootless on iOS 16.0. This is independent of the closed-source VCam tweak.

## Features
- Still-image and looping-video sources selected in the app.
- OBS Virtual Camera input over trusted Wi-Fi through tools/obs_relay.py.
- Automatic color synchronization and manual RGB gain controls.
- No account server, telemetry, CoreTelephony access, or downloaded executable code.
- Four-hour activation lease.
- Always-on magenta frame marker and SpringBoard banner while virtual-camera mode is armed.

## Safety boundary
This build is intended for local testing, content production, and accessibility workflows. It has no hidden mode: the output marker and SpringBoard indicator cannot be disabled from configuration. Do not use it to misrepresent a live camera feed, defeat identity checks, or access another person's device.

## Architecture
- app: UIKit controller app; stores local settings and selected media.
- daemon: unprivileged mobile daemon; loops local video or accepts paired MJPEG frames from the OBS relay.
- camera: MobileSubstrate hook for camera-pipeline sample buffers.
- overlay: persistent SpringBoard safety banner.
- shared: mobile-user configuration and file paths.
- layout: rootless launch daemon and package lifecycle scripts.

The project uses standard Theos rootless packaging. Files staged under Library and usr are installed under /var/jb on Dopamine; user data remains under /var/mobile/Library/PrismCam.

## Build
Build on macOS with Xcode command-line tools, an iOS SDK, standard Theos, and ldid.

    git clone --recursive https://github.com/theos/theos.git "$HOME/theos"
    export THEOS="$HOME/theos"
    make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless ARCHS="arm64 arm64e" TARGET=iphone:clang:latest:16.0

The package is written to packages/. Install through Sileo/Zebra. Package scripts reload only PrismCam's own launch daemon and do not stop other camera/streaming packages. It declares iphoneos-arm64, matching this phone's dpkg architecture, and builds arm64/arm64e slices.

## Build without a Mac
The repository includes .github/workflows/main.yml. Open Actions, run Build PrismCam Dopamine Rootless DEB, and download the PrismCam-Dopamine-Rootless-DEB artifact.

## OBS on Windows
1. Install FFmpeg and ensure ffmpeg.exe is in PATH.
2. Open OBS and start Virtual Camera.
3. In PrismCam, select OBS, copy the pairing token, and enable the camera for four hours.
4. Find the iPhone's LAN IP and run:

    python tools/obs_relay.py --phone 192.168.1.50 --token TOKEN_FROM_APP

The relay captures OBS Virtual Camera, encodes 1280-wide MJPEG at 15 fps, and sends it to TCP port 5600. The phone listens only while OBS mode is armed. MJPEG is not encrypted; use a trusted LAN or isolated hotspot.

## Validation
Run python3 scripts/validate_project.py to check property lists, Debian metadata, rootless paths, Objective-C/Logos delimiters, and Python syntax.

## Known limitation: iOS 16.0 camera hook
BWNodeOutput and the fallback camera-pipeline classes/selectors are private implementation details. The existing hook checks method signatures before installing, but the source was originally written against a later iOS 16 build. Class/selector availability and camera injection still require an iOS 16.0 runtime test. A successful package build alone does not prove camera frames are intercepted; verify hook status and output with a local camera test.
