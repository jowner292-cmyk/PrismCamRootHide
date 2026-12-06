# WITHDRAWN — DO NOT INSTALL

**VCam System-Wide Extension 1.0.0 is withdrawn and unsafe. Do not install or
reinstall it.**

On the target iPhone 11 Pro Max running iOS 16.0 and Dopamine rootless, testing
caused a repeated mediaserverd/SpringBoard respring loop. It also failed to
make camera substitution work consistently across apps.

The likely unsafe design was calling VCam's private shared frame-render routine
from an additional BWNodeOutput callback without validating the renderer's
threading, frame ownership, stream type, or re-entrancy assumptions. Compilation
and package inspection were not sufficient to establish runtime safety.

The GitHub Actions workflow and published build artifact have been disabled
and withdrawn. This source is retained only as a record of the failed attempt.
It must not be packaged or installed again as-is.

Recovery: use Dopamine's built-in Tweak Injection off / safe-mode flow, then
remove package identifier com.gtgt.vcam.systemwide in Sileo or Zebra. Keep the
original com.vcam package and 551UK package untouched.
