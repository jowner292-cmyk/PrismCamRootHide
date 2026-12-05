# Dopamine rootless port — local worktree

This branch adapts the RootHide-targeted source layout to standard Theos rootless packaging.

Changed:
- Theos package scheme and deployment target: rootless, iOS 16.0 minimum.
- Removed RootHide-only library linkage and roothide.h path resolution.
- Kept shared data under /var/mobile/Library/PrismCam.
- Updated launch daemon executable, postinst and prerm to Dopamine /var/jb paths.
- Changed Debian architecture to iphoneos-arm64, matching the handset's dpkg architecture.
- Replaced the RootHide-only validator with Dopamine/rootless path validation.
- Switched GitHub Actions to standard Theos installation and rootless packaging.

Not complete:
- No .deb has been built: the connected Windows host lacks Theos, Xcode's iOS SDK, make, and Apple's linker.
- The GitHub connector still has read-only permission, so this branch has not been pushed and Actions have not run.
- The private camera-pipeline hook still needs compilation and iOS 16.0 runtime verification.
- Do not install this package until it has been built and the exact hook has been validated.

The source remains separate from com.vcam and com.551uk.virtualcam.
