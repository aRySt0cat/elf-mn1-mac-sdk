#ifndef MN1_H
#define MN1_H

#include <stdint.h>
#include "MN1Optics.h"

#ifdef __cplusplus
extern "C" {
#endif

/* A single connected ELF-MN1. Errors are negative errno values. */
typedef struct MN1Port MN1Port;

/* Live USB GET_DESCRIPTOR(Device) on 054c:1023. Returns 18 bytes or an error. */
int mn1_device_descriptor(uint8_t *buffer, int capacity);

/* Data interface numbers are 1 and 3. USB port names may change on reconnect. */
int mn1_port_path(int interface_number, char *buffer, int capacity);
int mn1_open(int interface_number, MN1Port **port);
/* Read raw device bytes. Zero means timeout, including a nonblocking poll. */
int mn1_read(MN1Port *port, uint8_t *buffer, int capacity, int timeout_ms);
/* Query the model on interface 1. Use mn1_read for the binary reply. */
int mn1_probe(MN1Port *port);
/* One owner per port. Finish reads before closing. Reopen after unplugging. */
void mn1_close(MN1Port *port);

/* ELF-MN1 01.02.00 sensor stream (IF3). Keep a decoder per open port.
   A USB read can split one frame or contain several. A returned frame may
   indicate no face. These counters wrap and are local to the device. */
typedef struct {
    uint32_t sequence, time_ms;
    uint8_t payload[24];
} MN1Sample;
typedef struct {
    uint8_t data[40];
    unsigned used;
} MN1Decoder;
/* Start with a zeroed MN1Decoder. Returns the number of valid sensor frames
   in this chunk, writing the newest to latest. Ignores status records. */
int mn1_decode(MN1Decoder *decoder, const uint8_t *data, int count, MN1Sample *latest);
/* Ask IF1 for sensor output. Invoke off the render thread with IF3 open. */
int mn1_request_sensor(void);

/* Streaming convenience functions. One owner of IF3, with periodic short
   queries to IF1. Open/read can block and belong on a worker thread. */
typedef struct MN1Tracker MN1Tracker;
int mn1_tracker_open(MN1Tracker **out);
int mn1_tracker_read(MN1Tracker *tracker, MN1Sample *latest, int timeout_ms);
void mn1_tracker_close(MN1Tracker *tracker);

/* Returns an active, unmirrored Sony CGDirectDisplayID, or zero.
   mn1_prepare_display checks the USB and extended display connections.
   Call prepare on the main thread of a graphical login session. */
uint32_t mn1_active_display(void);
int mn1_prepare_display(uint32_t *display_id);

typedef struct {
    int32_t x, y, width, height;
} MN1PixelRect;

/* Pixel viewport for content in a landscape signal sent to the panel.
   Use drawable pixels, not AppKit points. On the tested 3840x2160 signal
   the result is {1380, 0, 1080, 2160}. Independent of USB/WindowServer. */
int mn1_panel_viewport(int32_t raster_width, int32_t raster_height, MN1PixelRect *rect);

/* Fixed-view optical stereo on the measured panel. distance_mm is the
   perpendicular viewing distance. phase adjusts the viewing position in
   lens cycles; adding 0.5 exchanges the two eyes. Returns 0 on success. */
int mn1_optics(float distance_mm, float phase, MN1Optics *result);

/* Cyclopean eye relative to the centre of the display, in mm. Axes are
   right, up and out from the panel toward the viewer, not desk coordinates. */
int mn1_view_optics(MN1Position head, float phase, MN1Optics *result);

/* Column-major asymmetric projection for one eye, camera looking along -Z
   with a translation of -eye in the view matrix. Units are mm. Set
   zero_to_one to 1 for Metal clip depth, 0 for OpenGL-style clip depth. */
typedef struct { float m[16]; } MN1Projection;
int mn1_eye_projection(MN1Position eye, float near_mm, float far_mm,
                       int zero_to_one, MN1Projection *projection);

/* Measured eye centres in display coordinates (mm). Each function returns
   1 for a usable pose, 0 when absent, negative for an invalid sample. */
int mn1_sample_eyes(const MN1Sample *sample, MN1Eyes *eyes);
int mn1_sample_position(const MN1Sample *sample, MN1Position *position);

typedef struct {
    MN1Position smoothed, previous;
    double seconds;
    unsigned consecutive;
} MN1Filter;
/* Zero the filter on connection. Call only with live poses, using a monotonic
   local clock in seconds. Reacquires after gaps; returns 1 if out was updated. */
int mn1_filter_position(MN1Filter *filter, MN1Position input, double seconds, MN1Position *out);

/* Pack once per calibration change for exact CPU/GPU eye selection. */
int mn1_pack_optics(const MN1Optics *optics, MN1Mask *mask);

/* Interleave two full-size 1080x2160 views into a 1080x2160 RGBA8 image.
   Buffers are top down, in RGBA channel order with four bytes per pixel.
   Row strides are in bytes. Place the result in the 4K portrait viewport
   at exactly 1:1 pixel scale. The output alpha is opaque. */
int mn1_weave_rgba(const MN1Optics *optics, const uint8_t *left, const uint8_t *right,
                   int source_stride, uint8_t *output, int output_stride);

/* Adaptive stereo. All timestamps use the same monotonic clock, in seconds.
   span is a full right-minus-left vector, velocity is in mm/s. */
typedef struct {
    MN1Position head, span, velocity;
    double updated;
} MN1Pose;
typedef struct { MN1Filter mid; MN1Pose pose; } MN1EyeFilter;
typedef struct {
    MN1Position head, span;
    float visibility;
    double last;
} MN1ViewState;

typedef struct {
    float fixed_distance_mm, strength, depth_mm, half_depth_mm;
    int follows;
} MN1ViewOptions;
typedef struct {
    MN1Position head;
    MN1Eyes eyes;       /* predicted physical eyes, for optical steering */
    MN1Eyes cameras;    /* virtual eyes, for projection and scene rendering */
    float factor;       /* virtual baseline / real baseline */
    int tracking;
} MN1StereoFrame;

double mn1_now(void);
/* Zero the filter on connection. Returns 1 on acquisition, 0 while settling,
   or a negative errno for a malformed pair or timestamp. */
int mn1_filter_eyes(MN1EyeFilter *filter, MN1Eyes eyes, double seconds, MN1Pose *out);
int mn1_pose_is_current(const MN1Pose *pose, double seconds);

/* Optional background reader. Opening, retries and filtering run off the UI
   thread. Snapshot returns a copy, with raw data only when latest is non-NULL.
   Do not call stop concurrently with snapshot. Stop joins the reader. */
typedef struct MN1Stream MN1Stream;
typedef struct {
    MN1Pose pose;
    double received;
    float rate;
    int error, unrecognized;
} MN1StreamState;
int mn1_stream_start(MN1Stream **out);
MN1StreamState mn1_stream_snapshot(MN1Stream *stream, MN1Sample *latest);
void mn1_stream_stop(MN1Stream *stream);

/* Start with a zeroed view state and call for every presented frame, even
   with no face (NULL pose). Options default to tracking at strength 1. */
MN1ViewOptions mn1_view_defaults(void);
int mn1_update_view(MN1ViewState *state, const MN1Pose *pose, double seconds,
                    MN1ViewOptions options, MN1StereoFrame *frame);
float mn1_depth_factor(MN1Position span, float distance_mm, float depth_mm,
                       float half_depth_mm, float strength);

/* Optical mask uses physical eyes, independent of the virtual baseline.
   Phase is in cycles. The returned top/middle/bottom offsets can be tuned. */
int mn1_adaptive_mask(MN1Eyes eyes, float phase, MN1AdaptiveMask *mask);
/* Panel-local (x,y). Bits 0,1,2 indicate right-eye R,G,B, or negative errno. */
int mn1_adaptive_channels(const MN1AdaptiveMask *mask, int x, int y);
int mn1_weave_adaptive_rgba(const MN1AdaptiveMask *mask, const uint8_t *left,
                            const uint8_t *right, int source_stride,
                            uint8_t *output, int output_stride);
/* Nine-row monocular alignment chart. Returns phase offsets in cycles. */
float mn1_phase_for_row(int row);
float mn1_paired_phase(int left_row, int right_row);

/* Soft per-vertex disparity limit. Supply virtual cameras and the world-space
   point. The resulting pair is projected onto the panel plane (Z=0, mm). */
int mn1_limit_disparity(MN1Eyes cameras, MN1Position point, MN1Eyes *projected);
/* UTF-8 SceneKit geometry shader modifier. Set mn1HeadLimit to the centre
   (xyz in mm) with w=1 to enable, w=0 to bypass. No SceneKit dependency. */
const char *mn1_scenekit_modifier(void);

#ifdef __cplusplus
}
#endif
#endif
