#ifndef REFRAME_CORE_H
#define REFRAME_CORE_H
#include <stdint.h>
typedef struct {
    int32_t x, y, width, height;
} ReframeRect;

// Top-left coordinates. Zero width and height indicate invalid input.
ReframeRect reframe_snap(ReframeRect work, ReframeRect window, uint32_t action);
#endif
