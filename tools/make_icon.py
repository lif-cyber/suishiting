"""纯标准库 PNG 读取/双线性放大/写回，用于从网页 HTML 里提取的 180px 图标生成 1024 主图标。

用法: python tools/make_icon.py <src.png> <dst.png> <size>
"""
import sys
import zlib
import struct


def _paeth(a, b, c):
    p = a + b - c
    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    return b if pb <= pc else c


def read_png(path):
    data = open(path, "rb").read()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a png"
    pos, idat, plte, trns = 8, b"", None, None
    w = h = ct = None
    while pos < len(data):
        (ln,) = struct.unpack(">I", data[pos:pos + 4])
        typ = data[pos + 4:pos + 8]
        chunk = data[pos + 8:pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            w, h, bd, ct, _comp, _filt, inter = struct.unpack(">IIBBBBB", chunk)
            assert bd == 8 and inter == 0, "only 8-bit non-interlaced supported"
        elif typ == b"PLTE":
            plte = chunk
        elif typ == b"tRNS":
            trns = chunk
        elif typ == b"IDAT":
            idat += chunk
        elif typ == b"IEND":
            break

    ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    raw = zlib.decompress(idat)
    stride = w * ch
    prev = bytearray(stride)
    out = []
    p = 0
    for _ in range(h):
        f = raw[p]
        p += 1
        line = bytearray(raw[p:p + stride])
        p += stride
        if f == 1:
            for i in range(ch, stride):
                line[i] = (line[i] + line[i - ch]) & 0xFF
        elif f == 2:
            for i in range(stride):
                line[i] = (line[i] + prev[i]) & 0xFF
        elif f == 3:
            for i in range(stride):
                a = line[i - ch] if i >= ch else 0
                line[i] = (line[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif f == 4:
            for i in range(stride):
                a = line[i - ch] if i >= ch else 0
                c = prev[i - ch] if i >= ch else 0
                line[i] = (line[i] + _paeth(a, prev[i], c)) & 0xFF
        out.append(bytes(line))
        prev = line

    rgba = bytearray(w * h * 4)
    for y in range(h):
        line = out[y]
        for x in range(w):
            i = x * ch
            if ct == 6:
                r, g, b, a = line[i], line[i + 1], line[i + 2], line[i + 3]
            elif ct == 2:
                r, g, b, a = line[i], line[i + 1], line[i + 2], 255
            elif ct == 0:
                r = g = b = line[i]
                a = 255
            elif ct == 4:
                r = g = b = line[i]
                a = line[i + 1]
            else:  # palette
                idx = line[i]
                r, g, b = plte[idx * 3], plte[idx * 3 + 1], plte[idx * 3 + 2]
                a = trns[idx] if trns and idx < len(trns) else 255
            o = (y * w + x) * 4
            rgba[o:o + 4] = bytes((r, g, b, a))
    return w, h, rgba


def resize_bilinear(w, h, rgba, nw, nh):
    dst = bytearray(nw * nh * 4)
    sx = w / nw
    sy = h / nh
    for y in range(nh):
        fy = (y + 0.5) * sy - 0.5
        y0 = max(0, min(h - 1, int(fy)))
        y1 = min(h - 1, y0 + 1)
        wy = max(0.0, fy - y0)
        for x in range(nw):
            fx = (x + 0.5) * sx - 0.5
            x0 = max(0, min(w - 1, int(fx)))
            x1 = min(w - 1, x0 + 1)
            wx = max(0.0, fx - x0)
            o00 = (y0 * w + x0) * 4
            o10 = (y0 * w + x1) * 4
            o01 = (y1 * w + x0) * 4
            o11 = (y1 * w + x1) * 4
            o = (y * nw + x) * 4
            for c in range(4):
                top = rgba[o00 + c] * (1 - wx) + rgba[o10 + c] * wx
                bot = rgba[o01 + c] * (1 - wx) + rgba[o11 + c] * wx
                dst[o + c] = int(top * (1 - wy) + bot * wy + 0.5)
    return dst


def write_png(path, w, h, rgba):
    def chunk(t, d):
        return struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)

    raw = b"".join(b"\x00" + bytes(rgba[y * w * 4:(y + 1) * w * 4]) for y in range(h))
    head = b"\x89PNG\r\n\x1a\n"
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    open(path, "wb").write(head + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


if __name__ == "__main__":
    src, dst, size = sys.argv[1], sys.argv[2], int(sys.argv[3])
    w, h, px = read_png(src)
    if (w, h) == (size, size):
        write_png(dst, w, h, px)
    else:
        write_png(dst, size, size, resize_bilinear(w, h, px, size, size))
    print("ok %dx%d -> %d" % (w, h, size))
