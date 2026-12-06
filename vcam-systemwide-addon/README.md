# VCam System-Wide Extension

Additive Dopamine-rootless add-on for VCam 1.1.0. It does not replace VCam,
change its OBS TCP receiver or settings, or touch 551UK.

VCam 1.1.0 already hooks BWFigVideoCaptureStream for video and still callbacks.
This extension additionally hooks iOS 16 BWNodeOutput -emitSampleBuffer: in
mediaserverd, then invokes VCam's existing shared frame renderer on each video
pixel buffer before forwarding it downstream. This is intended to cover camera
outputs that bypass VCam's existing stream callback path.

The code checks the exact arm64e Mach-O UUID before using either private offset.
A different binary, a non-arm64e slice, a missing class, or unexpected selector
signature leaves the extension inactive.

Validated arm64e UUID:
16f1eda8-37a7-3609-88b0-3e4927d39bf9

Build using the Build VCam System-Wide Add-on GitHub Actions workflow on the
vcam-systemwide-addon branch.

Test Apple Camera front/rear, Instagram Stories, Telegram photo/video, and
Tagged. Remove com.gtgt.vcam.systemwide in Sileo/Zebra to roll back. Original
VCam and 551UK packages remain installed.
