# Plumb Camera

A camera with a live composition coach, film looks and an editor. Runs entirely in the browser; photos never leave the device.

Open the site in Safari on your phone, then Share → Add to Home Screen.

## Files

- `index.html` – the whole app
- `model/` – weights for the two on-device models (subject finder, face detector)
- `sw.js`, `manifest.webmanifest`, `icons/` – offline use and the home-screen icon

When you change any file, also change the `CACHE` name at the top of `sw.js` so phones fetch the new version.

## Credits

U2-Net (u2netp) by Qin et al., Apache 2.0. BlazeFace from Google's MediaPipe, Apache 2.0. TensorFlow.js, Apache 2.0.
