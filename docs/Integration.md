# Integrating the display

This SDK is an independent implementation. The device settings, USB layout and optical parameters were inferred from observations of one ELF-MN1. Other hardware or firmware revisions may differ.

## Build and connect

Use macOS 13 or later and a Swift 5.9+ toolchain. Run `make sdk` for the C ABI, `swift test` for Swift, or `make && open build/ELF-MN1.app` for the Saturn demo. The demo needs Metal. Use a powered, portrait display with a USB-C video and data connection and an extended 3840 × 2160 output. Set up an extended display in macOS first. The SDK never changes the system display configuration.

1. On the main thread, call `mn1_prepare_display` and find the matching NSScreen by its NSScreenNumber. Check the dimensions in pixels. Never use the primary display as an implicit fallback.
2. On a worker, own a single `MN1Tracker`. Open it once, read with a finite timeout, then close it on that same worker. A positive return from `mn1_tracker_read` gives the count of frames and the most recent sample. Zero means timeout. A negative return is a negated errno. Only decode a new sample when the count is positive.
3. `mn1_sample_eyes` or `mn1_sample_position` returns 1 for a usable pair or centre, 0 for no face and a negative error for invalid data. Pass valid centres through `mn1_filter_position` with a monotonic clock. Reset the filter on reconnect. Publish a snapshot for the render thread. See [Tracking.m](../app/Tracking.m) for cancellation and reacquisition.
4. Coordinates are millimetres from the panel centre, +X right, +Y up, +Z toward the viewer. A good initial centre is (0, 0, 380). The demo separates the cameras by 63 mm. For each eye, use `mn1_eye_projection` and a view translation of minus the eye position. The matrices are column-major, the camera looks down -Z and the screen is at world Z = 0. Pass 1 for Metal clip depth or 0 for a −1 to 1 depth range. Both cameras stay parallel. Render the two views at the same animation time.
5. Compute `mn1_view_optics` and `mn1_pack_optics` using the same **centre**. The phase is in lens cycles. Add 0.5 to swap the eyes. For a CPU path, `mn1_weave_rgba` writes 1080 × 2160 RGBA8 pixels using the supplied row strides. For Metal, see [Scene.metal](../app/Scene.metal). Start local pixel coordinates at the top left of the aperture. Use wrapping 32-bit math for each RGB component.
6. The portrait aperture is at x = 1380, y = 0, width = 1080, height = 2160 within the 4K signal. Keep the rest black. Avoid post-scaling, mirroring, filtering or rotating the interleaved image. If rendering at reduced resolution, upscale each eye **before** interleaving.

## Boundaries

The tracker uses the standard macOS serial driver. It queries the display on IF1 and reads IF3 exclusively. It does not need a webcam or a kernel extension. A nonzero USB receive rate alone does not mean a face is visible. The sample renderer holds the last good position for up to 180 ms, then uses a fixed viewpoint. The optional diagnostic tools print positions or raw bytes locally. Avoid publishing these logs.

The app is ad-hoc signed for local use and is not notarized. A demo-only fallback for an independent output uses a private macOS function. The public library and Swift Package do not use this fallback. No Sony runtime, Unity plugin, setup tool or firmware is included. No endorsement by Sony is implied.
