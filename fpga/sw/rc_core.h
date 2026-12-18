// SHaRC cube raycaster: the drawing code, shared by the firmware
// (fpga/sw/raycaster.c) and the native preview (fpga/sim/rc_native.c).
//
// One row at a time into a 160-byte line; there is no framebuffer. Integer
// maths only. Textures are read through tex_base, which is the QSPI window on
// the chip. The includer defines PUMP(), called at least every 8 pixels.
//
// Fixed point: Q12 for positions and unit vectors (one map tile = 4096).
// Screen x and y are used doubled and centred, 2x-159 and 2y-119, so that they
// stay odd integers.

#ifndef RC_CORE_H
#define RC_CORE_H

#include <stdint.h>

#define RC_W     160
#define RC_H     120
#define RC_FOCAL 110                  // pixels

// Offsets in the pack body (fpga/sw/make_assets.py)
#define PK_CMAPS   0x0400
#define PK_ROOM    0x1000
#define PK_FLOOR   (PK_ROOM + 2 * 4096)
#define PK_CEIL    (PK_ROOM + 3 * 4096)
#define PK_FACE64  0x5000
#define PK_FACE128 0xB000

#define RC_HOT __attribute__((optimize("O2")))

typedef struct {
    int32_t yaw, px, py;              // camera in the room
    int32_t ax, ay, az;               // cube angles, 4096 = one turn
    int32_t dist;                     // cube distance, Q12 in cube half-sizes
} rc_scene_t;

typedef struct { int16_t xy[4][2]; int32_t a[3], b[3], c[3]; uint32_t tex; uint8_t lg; } rc_face_t;

static const uint8_t *tex_base;       // pack body, shade 0
static uint32_t tex_stride;           // bytes from one shade's copy to the next
static uint8_t  tex_levels;           // shades available
static uint8_t  tex_has128;

static uint16_t  col_step[RC_W];      // texels per pixel, Q10
static uint16_t  col_tex[RC_W];       // shade << 7 | texture << 6 | column
static uint8_t   col_hh[RC_W];        // doubled half-height, saturated
static rc_face_t face[3];
static uint8_t   nfaces;
static int32_t   ray_x0, ray_y0, ray_dx, ray_dy;   // ray at x = 0 and its step, Q16
static int32_t   cam_x, cam_y;

// 16x16 room, bit 15 = x 0. Open in the middle, pillars round it.
static const uint16_t room[16] = {
    0xffff, 0x8001, 0x8001, 0x9249, 0x8001, 0x8001, 0x9009, 0x8001,
    0x8001, 0x9009, 0x8001, 0x8001, 0x9249, 0x8001, 0x8001, 0xffff };

static int room_wall(int x, int y) { return (room[y & 15] >> (15 - (x & 15))) & 1; }

// sin, Q12, 4096 steps per turn; parabola with one refinement (error < 0.1 %)
static int32_t rc_sin(int32_t a) {
    a = ((a + 2048) & 4095) - 2048;
    int32_t m = a < 0 ? -a : a;
    int32_t y = (a * (2048 - m)) >> 8;             // Q12 parabola
    int32_t k = y < 0 ? -y : y;
    return y + ((((y * k) >> 12) - y) * 922 >> 12);
}
static int32_t rc_cos(int32_t a) { return rc_sin(a + 1024); }

static uint8_t shade_clamp(int32_t s) {
    if (s < 0) s = 0;
    return s >= tex_levels ? tex_levels - 1 : s;
}

static void room_setup(const rc_scene_t *s) {
    int32_t dx = rc_cos(s->yaw), dy = rc_sin(s->yaw);   // forward; right = (-dy, dx)
    cam_x = s->px; cam_y = s->py;
    ray_dx = (-dy * 16) / RC_FOCAL;
    ray_dy = (dx * 16) / RC_FOCAL;
    ray_x0 = dx * 16 - ray_dx * 159 / 2;
    ray_y0 = dy * 16 - ray_dy * 159 / 2;

    for (int x = 0; x < RC_W; x++) {
        int32_t rx = (ray_x0 + x * ray_dx) >> 4, ry = (ray_y0 + x * ray_dy) >> 4;
        int32_t mx = cam_x >> 12, my = cam_y >> 12;
        uint32_t ux = rx < 0 ? -rx : rx, uy = ry < 0 ? -ry : ry;
        uint32_t ddx = ux < 64 ? 1u << 18 : (1u << 24) / ux;   // ray length per tile
        uint32_t ddy = uy < 64 ? 1u << 18 : (1u << 24) / uy;
        uint32_t fx = cam_x & 4095, fy = cam_y & 4095;
        uint32_t sx = ((rx < 0 ? fx : 4096 - fx) * ddx) >> 12;
        uint32_t sy = ((ry < 0 ? fy : 4096 - fy) * ddy) >> 12;
        int side;
        uint32_t d;
        do {
            if (sx < sy) { d = sx; sx += ddx; mx += rx < 0 ? -1 : 1; side = 0; }
            else         { d = sy; sy += ddy; my += ry < 0 ? -1 : 1; side = 1; }
        } while (!room_wall(mx, my));
        if (d < 256) d = 256;
        int32_t hit = side ? cam_x + (int32_t)((int64_t)d * rx >> 12) : cam_y + (int32_t)((int64_t)d * ry >> 12);
        uint32_t hh = 2u * RC_FOCAL * 4096 / d;         // walls are two tiles high, eye in the middle
        int pillar = mx > 0 && mx < 15 && my > 0 && my < 15;
        col_hh[x]   = hh > 255 ? 255 : hh;
        col_step[x] = (d * 16) / RC_FOCAL;
        col_tex[x]  = (shade_clamp((int32_t)(d >> 12) - 1 + side) << 7) | (pillar << 6) | ((hit >> 6) & 63);
        PUMP();
    }
}

static void cross(int32_t *o, const int32_t *a, const int32_t *b) {
    for (int i = 0; i < 3; i++) {
        int j = i == 2 ? 0 : i + 1, k = i == 0 ? 2 : i - 1;
        o[i] = (a[j] * b[k] - a[k] * b[j]) >> 12;
    }
}

static void cube_setup(const rc_scene_t *s) {
    int32_t sa = rc_sin(s->ax), ca = rc_cos(s->ax), sb = rc_sin(s->ay), cb = rc_cos(s->ay);
    int32_t sc = rc_sin(s->az), cc = rc_cos(s->az);
    int32_t e[3][3];                                  // cube axes in camera space (x right, y down, z in)
    // Rz(az) * Rx(ax) * Ry(ay)
    int32_t m[3][3] = { { cb, 0, -sb }, { (sa * sb) >> 12, ca, (sa * cb) >> 12 }, { (ca * sb) >> 12, -sa, (ca * cb) >> 12 } };
    for (int i = 0; i < 3; i++) {
        e[i][0] = (cc * m[0][i] - sc * m[1][i]) >> 12;
        e[i][1] = (sc * m[0][i] + cc * m[1][i]) >> 12;
        e[i][2] = m[2][i];
    }

    // Corners: bit k of v set = + along axis k
    int16_t vx[8], vy[8];
    for (int v = 0; v < 8; v++) {
        int32_t p[3] = { 0, 0, s->dist };
        for (int k = 0; k < 3; k++)
            for (int i = 0; i < 3; i++) p[i] += (v >> k) & 1 ? e[k][i] : -e[k][i];
        vx[v] = 80 * 64 + p[0] * (RC_FOCAL * 64) / p[2];
        vy[v] = 60 * 64 + p[1] * (RC_FOCAL * 64) / p[2];
    }

    nfaces = 0;
    for (int f = 0; f < 6 && nfaces < 3; f++) {
        int ax = f >> 1, neg = f & 1;
        int32_t n[3], o[3];
        for (int i = 0; i < 3; i++) n[i] = neg ? -e[ax][i] : e[ax][i];
        if (((n[2] * (s->dist >> 4)) >> 8) + 4096 >= 0) continue;        // facing away
        int nx = ax == 2 ? 0 : ax + 1, nn = ax == 0 ? 2 : ax - 1;
        int iu = neg ? nx : nn, iv = neg ? nn : nx;                     // U x V points into the cube
        const int32_t *u = e[iu], *v = e[iv];
        for (int i = 0; i < 3; i++) o[i] = n[i] - u[i] - v[i];
        o[2] += s->dist;
        rc_face_t *q = &face[nfaces++];
        cross(q->a, v, o);
        cross(q->b, o, u);
        cross(q->c, u, v);
        int base = neg ? 0 : 1 << ax;
        for (int k = 0; k < 4; k++) {
            int c = base | ((k == 1 || k == 2) << iu) | ((k >= 2) << iv);
            q->xy[k][0] = vx[c];
            q->xy[k][1] = vy[c];
        }
        // Light from the viewer's upper left
        int32_t lit = (-n[0] * 3 - n[1] * 5 - n[2] * 6) >> 10;            // about -33..33
        int big = tex_has128 && s->dist < 12800;
        q->lg  = big ? 7 : 6;
        q->tex = (big ? PK_FACE128 + (f << 14) : PK_FACE64 + (f << 12)) + shade_clamp((27 - lit) >> 2) * tex_stride;
    }
}

static void rc_frame(const rc_scene_t *s) {
    room_setup(s);
    cube_setup(s);
}

// x where the edge crosses yc (both Q6). The same for both faces sharing it.
static int32_t edge_x(const int16_t *p, const int16_t *q, int32_t yc) {
    if (p[1] > q[1]) { const int16_t *t = p; p = q; q = t; }
    return p[0] + (q[0] - p[0]) * (yc - p[1]) / (q[1] - p[1]);
}

static inline int32_t face_uv(int32_t num, int32_t den) {
    int32_t t = (num * 512) / den;                     // 0..64 texels, Q8
    return t < 0 ? 0 : t > 16383 ? 16383 : t;
}

RC_HOT static void cube_row(uint8_t *line, int y, int *lo, int *hi) {
    int32_t yc = y * 64 + 32, y2 = 2 * y - 119;
    for (int f = 0; f < nfaces; f++) {
        const rc_face_t *q = &face[f];
        int32_t xl = 1 << 20, xr = -(1 << 20);
        for (int k = 0; k < 4; k++) {
            const int16_t *p0 = q->xy[k], *p1 = q->xy[(k + 1) & 3];
            if ((p0[1] <= yc) == (p1[1] <= yc)) continue;
            int32_t x = edge_x(p0, p1, yc);
            if (x < xl) xl = x;
            if (x > xr) xr = x;
        }
        int x = (xl + 31) >> 6, xb = (xr + 31) >> 6;
        if (xl > xr) continue;
        if (x < 0) x = 0;
        if (xb > RC_W) xb = RC_W;
        if (x >= xb) continue;
        if (x < *lo) *lo = x;
        if (xb > *hi) *hi = xb;

        const uint8_t *tex = tex_base + q->tex;
        int lg = q->lg, vs = 14 - lg;
        int32_t a = q->a[0] * (2 * x - 159) + q->a[1] * y2 + q->a[2] * (2 * RC_FOCAL);
        int32_t b = q->b[0] * (2 * x - 159) + q->b[1] * y2 + q->b[2] * (2 * RC_FOCAL);
        int32_t c = q->c[0] * (2 * x - 159) + q->c[1] * y2 + q->c[2] * (2 * RC_FOCAL);
        int32_t d = c >> 4;
        if (d < 1) d = 1;
        int32_t u0 = face_uv(a, d), v0 = face_uv(b, d);
        while (x < xb) {
            int n = xb - x;
            if (n > 8) n = 8;
            // Exact texture position n pixels on; a straight line in between
            a += q->a[0] * 2 * n; b += q->b[0] * 2 * n; c += q->c[0] * 2 * n;
            d = c >> 4;
            if (d < 1) d = 1;
            int32_t u1 = face_uv(a, d), v1 = face_uv(b, d);
            int32_t du = (u1 - u0) / n, dv = (v1 - v0) / n;
            for (int i = 0; i < n; i++) {
                line[x++] = tex[((v0 >> vs) << lg) + (u0 >> vs)];
                u0 += du; v0 += dv;
            }
            u0 = u1; v0 = v1;
            PUMP();
        }
    }
}

RC_HOT static void room_row(uint8_t *line, int y, int from, int to) {
    int32_t y2 = 2 * y - 119, ay = y2 < 0 ? -y2 : y2;
    // Floor and ceiling: one distance for the whole row
    int32_t dist = (2 * RC_FOCAL * 4096) / ay;
    if (dist > 1 << 16) dist = 1 << 16;                   // hidden by walls out there
    int32_t sx = (dist >> 4) * (ray_dx >> 2) >> 6, sy = (dist >> 4) * (ray_dy >> 2) >> 6;   // Q16
    int32_t wx = (cam_x << 4) + (dist >> 4) * (ray_x0 >> 4) / 16 + sx * from;
    int32_t wy = (cam_y << 4) + (dist >> 4) * (ray_y0 >> 4) / 16 + sy * from;
    const uint8_t *flat = tex_base + (y2 < 0 ? PK_CEIL : PK_FLOOR) + shade_clamp((dist >> 12) - 1) * tex_stride;

    for (int x = from; x < to; x++) {
        if (ay < col_hh[x]) {
            uint32_t t = col_tex[x];
            uint16_t v = (uint32_t)(y2 * col_step[x]) >> 1;
            line[x] = tex_base[(t >> 7) * tex_stride + PK_ROOM + ((t & 127) << 6) + (v >> 10)];
        } else {
            line[x] = flat[((wy >> 10) & 63) << 6 | ((wx >> 10) & 63)];
        }
        wx += sx; wy += sy;
        if ((x & 7) == 7) PUMP();
    }
}

static void rc_row(uint8_t *line, int y) {
    int lo = RC_W, hi = 0;
    cube_row(line, y, &lo, &hi);
    if (lo >= hi) { room_row(line, y, 0, RC_W); return; }
    room_row(line, y, 0, lo);
    room_row(line, y, hi, RC_W);
}

#endif
