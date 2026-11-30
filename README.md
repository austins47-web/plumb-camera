# Plumb Camera

A camera with a live composition coach, film looks and an editor. Runs entirely in the browser; photos never leave the device.

Open the site in Safari on your phone, then Share → Add to Home Screen.

## Files

- `index.html` – the whole app
- `model/` – weights for the two on-device models (subject finder, face detector)
- `sw.js`, `manifest.webmanifest`, `icons/` – offline use and the home-screen icon

When you change any file, also change the `CACHE` name at the top of `sw.js` so phones fetch the new version.

## iPhone app

`ios/` is a native app with the same coach working on the phone's real camera: full-resolution photos, the actual lenses for zoom, and the editor above built in.

- `ios/Sources/` – the app (Swift). `Coach.swift` is the coach's reasoning and has its own tests in `ios/Tests/`.
- `ios/Sources/Ideal.swift` – the ideal shot: finds the well-made photos most like the live view and aims for their framing.
- `ios/Library/similar.plrf` – measurements of those photos (a fingerprint each, the subject's size and place). Built by `.github/workflows/reference.yml` from the Unsplash Lite dataset with the app's own detectors; no photo is stored.
- `ios/project.yml` – the Xcode project is generated from this on the build machine.
- `.github/workflows/ios.yml` – every change builds an unsigned `Plumb.ipa` on a GitHub Mac and publishes it under Releases.

To install without a paid developer account, sideload the IPA with AltStore using a free Apple ID. It needs refreshing every 7 days.

## Credits

The reference library is measured from the [Unsplash Lite dataset](https://github.com/unsplash/datasets). U2-Net (u2netp) by Qin et al., Apache 2.0. BlazeFace from Google's MediaPipe, Apache 2.0. TensorFlow.js, Apache 2.0.
