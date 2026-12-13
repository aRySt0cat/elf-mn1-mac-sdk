# Integrating the display

This SDK is an independent implementation. The device settings, USB layout and optical parameters were inferred from observations of one ELF-MN1. Other hardware or firmware revisions may differ.

## Build and connect

Use macOS 13 or later and a Swift 5.9+ toolchain. Run `make sdk` for the C ABI, `swift test` for Swift, or `make && open build/ELF-MN1.app` for the Saturn demo. The demo needs Metal. Use a powered, portrait display with a USB-C video and data connection and an extended 3840 × 2160 output. Set up an extended display in macOS first. The SDK never changes the system display configuration.

1. On the main thread, call `mn1_prepare_display` and find the matching NSScreen by its NSScreenNumber. Check the dimensions in pixels. Never use the primary display as an implicit fallback.
2. Create one `MN1Stream` with `mn1_stream_start` or one Swift `EyeStream`. It opens the USB port in the background, filters both eyes and retries when disconnected, busy or stalled. A successful start means the worker started. Inspect the snapshot's error and rate to assess the device.
3. Keep a zeroed `MN1ViewState` and `mn1_view_defaults()` options (Swift `AdaptiveStereo`). Set depth to the centre of your scene's Z interval and half-depth to half its length in mm. Include the range of any animation. Strength ranges from 0 to 1. With tracking disabled, the default fixed distance is 400 mm, adjustable from 250 to 800 mm. The demo starts at 380 mm.
4. Once per render frame, get a snapshot and call `mn1_update_view` with its pose and `mn1_now()`, including during loss. Swift uses `try stereo.frame(stream.snapshot())`. Use the same frame and animation time for both views. See [C](../examples/pose.c) and [Swift](../examples/HeadPose/main.swift).
5. Stop taking snapshots before calling `mn1_stream_stop` or `stream.close()`. Stopping joins the reader. Serialize both operations on the same owning thread.

## Render and composite

Positions are in millimetres from the panel centre, +X right, +Y up, +Z toward the viewer. World Z = 0 is the physical screen. Cameras look down −Z and stay parallel. Each camera needs a view translation by its negative position and a column-major off-axis matrix from `mn1_eye_projection`. Choose 1 for Metal depth or 0 for −1 to 1 clip depth.

* Use **cameras** for rendering. Their separation depends on the measured eye span, the model depth interval, viewing distance, tracking confidence and strength. `factor` is the ratio of virtual to physical separation.
* For moving geometry, optionally apply `mn1_limited_vertex(world, eye, head)` after skinning and the model transform, before projection. Pass the current virtual camera as eye and the frame centre as head. This reduces large disparities smoothly, especially around the edges. The C reference `mn1_limit_disparity` returns both positions projected onto the screen in mm. In SceneKit, install `mn1_scenekit_modifier()` (Swift `AdaptiveStereo.sceneKitModifier`) at the geometry entry point and bind `mn1HeadLimit` as a float4 with the frame centre in xyz and 1 to enable or 0 to bypass. Keep the same physical units throughout.
* Use **eyes** for `mn1_adaptive_mask` even when reducing stereo strength. Swift's frame already carries this mask. Phase is in lens cycles. Add 0.5 to swap eyes. Optional top, middle and bottom offsets adjust the measured RGB correction. Restrict each offset to ±1 cycle. The mask evaluates each eye's angle at each panel pixel. It cannot correct an existing stereo image's baked-in disparity.
* The CPU path `mn1_weave_adaptive_rgba` combines top-down 1080 × 2160 RGBA8 images. Strides are in bytes. For Metal include [MN1Optics.h](../Sources/MN1/include/MN1Optics.h) in the shader or prepend it when compiling source at runtime as in the Makefile. Bind the 56-byte `MN1AdaptiveMask`. In [Scene.metal](../app/Scene.metal) the three booleans returned by `mn1_right_channels(mask, uint2(x,y))` select right-eye R, G and B independently. CPU bits 0, 1 and 2 have the same meaning. Floating-point rounding can change a choice at an exact transition.
* Use local pixel indices from the aperture's top left. The viewport in the 3840 × 2160 signal is x = 1380, y = 0, width = 1080, height = 2160. Keep the rest black. Upscale each eye before interleaving if needed. Avoid post-scaling, mirroring, filtering or rotation.

## Tracking behaviour and compatibility

Motion prediction is capped at 10 mm and tapers as samples age. A pose expires 85 ms after the last valid sample. Continued rendering ramps stereo down over about 150 ms, then gradually recentres the view. Reacquisition ramps up over about 190 ms. For pre-rendered SBS material select one view on loss. To use a fixed stereo view set `follows` to false.

For a custom USB loop, own one `MN1Tracker` on a worker. Each positive `mn1_tracker_read` returns a frame count and the newest sample, zero means timeout and a negative result is a negated errno. Use `mn1_sample_eyes` and pass valid pairs to `mn1_filter_eyes` with a monotonic timestamp. Reset the filter on reconnect. The 0.3 centre-only APIs including `HeadTracker`, `mn1_view_optics`, `mn1_pack_optics` and `mn1_weave_rgba` remain available.

## Boundaries

The tracker uses the standard macOS serial driver. It queries the display on IF1 and reads IF3 exclusively. It does not need a webcam or a kernel extension. A nonzero USB receive rate alone does not mean a face is visible. The optional diagnostic tools print positions or raw bytes locally. Avoid publishing these logs.

The app is ad-hoc signed for local use and is not notarized. A demo-only fallback for an independent output uses a private macOS function. The public library and Swift Package do not use this fallback. No Sony runtime, Unity plugin, setup tool or firmware is included. No endorsement by Sony is implied.
