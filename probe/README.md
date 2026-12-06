# PrismCam Source Output Probe

**Diagnostic-only package. It does not replace, alter, retain, or re-emit camera frames.**

Targets standard Dopamine rootless on iOS 16.0 and is injected into `mediaserverd` only.

The hook observes `BWNodeOutput -emitSampleBuffer:`, but records data only when the output object is one of the three output properties owned by a `BWMultiStreamCameraSourceNode` instance:

- `previewOutput`
- `videoCaptureOutput`
- `stillImageOutput`

For the first sample seen on each output object, it logs the role, output name, node port type, media type, pixel-buffer dimensions and pixel format. It calls the original method unchanged for every sample.

It does **not** call the VCam renderer, Core Image, or any frame processing function. It does not write camera buffers or create replacement sample buffers.

## Build

Run from this directory on macOS with Theos installed:

```sh
make clean package FINALPACKAGE=1 THEOS_PACKAGE_SCHEME=rootless ARCHS="arm64 arm64e" TARGET=iphone:clang:latest:16.0
```

## Read logs

After installing, open a camera app and inspect the device unified log for `PrismCamProbe`. Remove this package after collecting the output-role diagnostics. This probe is not a virtual camera.
