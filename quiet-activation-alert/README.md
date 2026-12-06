# Quiet Activation Alert

A small Dopamine-rootless tweak for iOS 16.x.

## What it suppresses

Only SpringBoard's SBActivationFailedAlertItem, the repeated system dialog titled “iPhone is not Activated” with the “Ignore” and “Try Again” buttons.

It waits for SpringBoard's alert controller to load, then filters that one alert at the SBAlertItemsController activation/presentation methods. Other SpringBoard alerts are passed through unchanged.

## What it does not do

- It does not change ActivationState, Activation Lock, baseband state, SIM provisioning or carrier activation.
- It does not disable cellular service, mobile data, calls, SMS, iMessage or FaceTime.
- It does not turn off system alerts generally.
- It does not change or depend on 551UK Virtual Cam or the 551UK OBS Bridge.

This is a UI suppression only. If the carrier activation check is genuinely failing, the carrier/SIM issue may still exist even though its repeated dialog is hidden.

## Install / uninstall

Install com.gtgt.quietactivationalert_1.0.1_iphoneos-arm64.deb in Sileo. A SpringBoard restart/respring is required.

To undo it, remove Quiet Activation Alert in Sileo and respring. No other package or system preference is edited.
