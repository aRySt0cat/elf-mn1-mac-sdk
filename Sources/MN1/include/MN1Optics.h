#ifndef MN1_OPTICS_H
#define MN1_OPTICS_H

/* Shared by the CPU and Metal. Frequencies are cycles per physical pixel.
   Offsets apply to R,G,B in that order, independent of the texture format.
   Pixel (0,0) is the upper left of the portrait aperture. */
typedef struct {
    float cycles_x;
    float cycles_y;
    float red;
    float green;
    float blue;
} MN1Optics;

/* Unsigned fixed point. One turn is 2^32, so arithmetic wraps per lens.
   At pixel x,y use p=x*step_x+y*step_y. Select the right eye when the
   high bit of p + channel + 0x40000000u is set. */
typedef struct {
    unsigned int step_x, step_y;
    unsigned int red, green, blue;
} MN1Mask;

#endif
