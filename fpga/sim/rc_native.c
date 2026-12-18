// Native build of the raycaster's drawing code, for looking at the picture and
// for the reference frames the simulation compares against.
//   gcc -O1 -fsanitize=undefined,address -o rc_native fpga/sim/rc_native.c
//   rc_native PACK OUT yaw px py ax ay az dist [...next scene]   -> 160x120 index bytes per scene
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#define PUMP() ((void)0)
#include "../sw/rc_core.h"

int main(int argc, char **argv) {
    static uint8_t pack[1 << 20], shaded[8 << 18], line[RC_W];
    FILE *f = fopen(argv[1], "rb");
    size_t n = fread(pack, 1, sizeof pack, f) - 0x100;
    fclose(f);
    uint32_t h[8];
    memcpy(h, pack, 32);
    const uint8_t *body = pack + 0x100;
    for (uint32_t l = 0; l < h[4]; l++)
        for (size_t i = PK_ROOM; i < n; i++)
            shaded[(l << 18) + i] = body[PK_CMAPS + l * 256 + body[i]];
    tex_base = shaded; tex_stride = 1 << 18; tex_levels = h[4]; tex_has128 = h[5];
    if (getenv("RC_FLASH")) { tex_base = body; tex_stride = 0; tex_levels = 1; }
    f = fopen(argv[2], "wb");
    for (int i = 3; i + 6 < argc; i += 7) {
        int32_t v[7];
        for (int k = 0; k < 7; k++) v[k] = atoi(argv[i + k]);
        rc_scene_t s = { v[0], v[1], v[2], v[3], v[4], v[5], v[6] };
        rc_frame(&s);
        for (int y = 0; y < RC_H; y++) { rc_row(line, y); fwrite(line, 1, RC_W, f); }
    }
    fclose(f);
    return 0;
}
