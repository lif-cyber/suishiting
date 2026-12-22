/*
 * apkbox_bridge.h — Swift ↔ QEMU 显示/输入 的稳定 C 接口
 *
 * 为什么要这一层：
 *   QEMU 的 DisplaySurface / DisplayChangeListener 结构体布局随版本变化，
 *   Swift 侧直接按偏移读内存迟早出错。所以把「碰结构体」的活全部放在 C 里，
 *   Swift 只通过下面这几个稳定的函数签名交互。
 *
 * 编译说明：
 *   工程里这份 .c 默认以「桩」的形式编译（没有 QEMU 头文件时所有函数返回 -1），
 *   把 UTM 的 sysroot include 目录加到 HEADER_SEARCH_PATHS 后，自动切到真实现。
 */
#ifndef APKBOX_BRIDGE_H
#define APKBOX_BRIDGE_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* 注册显示监听、绑定 console 0。返回 0 成功，负数失败。 */
int apkbox_display_attach(void);

/* 拆掉监听。 */
void apkbox_display_detach(void);

/*
 * 取当前帧。
 * data    ：像素首地址（32 位 RGBA/BGRA）
 * w/h     ：宽高
 * stride  ：每行字节数
 * seq     ：帧序号，没变化说明画面没更新
 * is_bgra ：1 表示通道是 B,G,R,A，渲染时需要交换
 * 返回 0 成功。
 */
int apkbox_frame(const uint8_t **data,
                 uint32_t *w,
                 uint32_t *h,
                 uint32_t *stride,
                 uint64_t *seq,
                 int *is_bgra);

/* 触摸：坐标系是 guest 像素，down=1 按下 / 0 抬起 */
void apkbox_touch(int x, int y, int width, int height, int down);

/* 按键：linux input keycode（BACK=158 HOME=102 APP_SWITCH=580 POWER=116 …） */
void apkbox_key(int keycode, int down);

#ifdef __cplusplus
}
#endif

#endif /* APKBOX_BRIDGE_H */
