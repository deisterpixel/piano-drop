# TestFlight and App Store

1. In App Store Connect: accept the agreements, create the app and a **non-consumable** purchase with the
   product ID `io.github.deisterpixel.pianodrop.unlimited`. The price shown in the app comes from there.
2. In the developer portal: register the bundle ID, create a *Mac App Store Connect* provisioning profile
   (needed for TestFlight) and a *Mac Installer Distribution* certificate.
3. Build and package. Raise `CFBundleVersion` in `app/Info.plist` for every upload.

```bash
# The certificates are named by their fingerprint, because codesign trips over an umlaut in the name.
sha() { security find-identity -v | awk -v n="$1" '$0 ~ n {print $2; exit}'; }
IDENTITY=$(sha "Apple Distribution") PROFILE=path/to/profile.provisionprofile app/build.sh
productbuild --component "build/Piano Drop.app" /Applications --sign "$(sha "Mac Developer Installer")" --timestamp build/PianoDrop.pkg
```

4. Upload `build/PianoDrop.pkg` with Transporter.

To test next to an installed copy: `BUNDLE_ID=local.pianodrop.sandboxtest app/build.sh`.
An app signed for the App Store only starts after it was installed through TestFlight or the App Store.
A sandboxed app with the released bundle ID uses its own library and does not see pieces of version 1.3.
