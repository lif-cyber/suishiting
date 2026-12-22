/*
 * apkbox_bridge.c — 把 QEMU 的画面与输入接到 APKBox
 *
 * 版本基线：QEMU 8.x（UTM 2024+ 的 sysroot）
 * 如果你的 QEMU 版本 API 有出入，只需要改这个文件，Swift 侧不用动。
 */
#ifdef APKBOX_HAVE_QEMU
#include "qemu/osdep.h"
#endif

#include <stdint.h>
#include <string.h>
#include "apkbox_bridge.h"

#if defined(__has_include)
#  if __has_include("ui/console.h") && __has_include("ui/input.h")
#    define APKBOX_QEMU_REAL 1
#  endif
#endif

/* ---------------- 有 QEMU 头文件：真实现 ---------------- */
#ifdef APKBOX_QEMU_REAL

#include "ui/console.h"
#include "ui/input.h"

#define VIS __attribute__((used, visibility("default")))

static DisplayChangeListener *g_dcl = NULL;
static uint64_t g_seq = 0;
static uint8_t *g_convert_buf = NULL;
static size_t g_convert_size = 0;

static void apkbox_dpy_refresh(DisplayChangeListener *dcl)
{
    (void)dcl;
    g_seq++;
}

static void apkbox_dpy_gfx_update(DisplayChangeListener *dcl, int x, int y, int w, int h)
{
    (void)dcl; (void)x; (void)y; (void)w; (void)h;
    g_seq++;
}

static void apkbox_dpy_gfx_switch(DisplayChangeListener *dcl, struct DisplaySurface *new_surface)
{
    (void)dcl; (void)new_surface;
    g_seq++;
}

static const DisplayChangeListenerOps apkbox_ops = {
    .dpy_name          = "apkbox",
    .dpy_refresh       = apkbox_dpy_refresh,
    .dpy_gfx_update    = apkbox_dpy_gfx_update,
    .dpy_gfx_switch    = apkbox_dpy_gfx_switch,
};

VIS int apkbox_display_attach(void)
{
    if (g_dcl) {
        return 0;
    }
    QemuConsole *con = qemu_console_lookup_by_index(0);
    if (!con) {
        return -1;
    }
    if (!qemu_console_surface(con)) {
        return -2;
    }
    g_dcl = g_new0(DisplayChangeListener, 1);
    g_dcl->ops = &apkbox_ops;
    register_displaychangelistener(g_dcl);
    g_seq = 1;
    return 0;
}

VIS void apkbox_display_detach(void)
{
    if (g_dcl) {
        unregister_displaychangelistener(g_dcl);
        g_free(g_dcl);
        g_dcl = NULL;
    }
}

VIS int apkbox_frame(const uint8_t **data, uint32_t *w, uint32_t *h,
                     uint32_t *stride, uint64_t *seq, int *is_bgra)
{
    QemuConsole *con = qemu_console_lookup_by_index(0);
    if (!con) {
        return -1;
    }
    DisplaySurface *s = qemu_console_surface(con);
    if (!s) {
        return -2;
    }

    int width  = surface_width(s);
    int height = surface_height(s);
    int sstride = surface_stride(s);
    uint8_t *src = surface_data(s);
    if (!src || width <= 0 || height <= 0) {
        return -3;
    }

    int bits = PIXMAN_FORMAT_BPP(surface_format(s));

    if (bits == 16) {
        /* r5g6b5 之类：就地转成 32 位 RGBA，避免 Swift 端处理多种格式 */
        size_t need = (size_t)width * (size_t)height * 4;
        if (need > g_convert_size) {
            g_convert_buf = g_realloc(g_convert_buf, need);
            g_convert_size = need;
        }
        for (int y = 0; y < height; y++) {
            const uint16_t *src_row = (const uint16_t *)(src + (size_t)y * sstride);
            uint8_t *dst_row = g_convert_buf + (size_t)y * width * 4;
            for (int x = 0; x < width; x++) {
                uint16_t p = src_row[x];
                uint8_t r = (uint8_t)(((p >> 11) & 0x1F) * 255 / 31);
                uint8_t g = (uint8_t)(((p >> 5)  & 0x3F) * 255 / 63);
                uint8_t b = (uint8_t)((p & 0x1F) * 255 / 31);
                dst_row[x * 4 + 0] = r;
                dst_row[x * 4 + 1] = g;
                dst_row[x * 4 + 2] = b;
                dst_row[x * 4 + 3] = 255;
            }
        }
        *data = g_convert_buf;
        *stride = (uint32_t)width * 4;
        *is_bgra = 0;
    } else {
        *data = src;
        *stride = (uint32_t)sstride;
        *is_bgra = (PIXMAN_FORMAT_TYPE(surface_format(s)) == PIXMAN_TYPE_BGRA ||
                    PIXMAN_FORMAT_TYPE(surface_format(s)) == PIXMAN_TYPE_ARGB) ? 1 : 0;
    }

    *w = (uint32_t)width;
    *h = (uint32_t)height;
    *seq = g_seq;
    return 0;
}

VIS void apkbox_touch(int x, int y, int width, int height, int down)
{
    if (width <= 0 || height <= 0) {
        return;
    }
    if (x < 0) { x = 0; }
    if (y < 0) { y = 0; }
    if (x >= width)  { x = width - 1; }
    if (y >= height) { y = height - 1; }

    qemu_input_queue_abs(NULL, INPUT_AXIS_X, x, 0, width);
    qemu_input_queue_abs(NULL, INPUT_AXIS_Y, y, 0, height);
    if (down >= 0) {
        qemu_input_queue_btn(NULL, INPUT_BUTTON_LEFT, down ? true : false);
    }
    qemu_input_event_sync();
}

VIS void apkbox_key(int keycode, int down)
{
    qemu_input_event_send_key_number(NULL, keycode, down ? true : false);
    qemu_input_event_sync();
}

/* ---------------- 没有 QEMU 头文件：桩 ---------------- */
#else

#define VIS __attribute__((used, visibility("default")))

VIS int apkbox_display_attach(void) { return -1; }
VIS void apkbox_display_detach(void) { }
VIS int apkbox_frame(const uint8_t **data, uint32_t *w, uint32_t *h,
                     uint32_t *stride, uint64_t *seq, int *is_bgra)
{
    (void)data; (void)w; (void)h; (void)stride; (void)seq; (void)is_bgra;
    return -1;
}
VIS void apkbox_touch(int x, int y, int width, int height, int down)
{
    (void)x; (void)y; (void)width; (void)height; (void)down;
}
VIS void apkbox_key(int keycode, int down)
{
    (void)keycode; (void)down;
}

#endif
