#!/usr/bin/env python3
"""ppm2png.py in.ppm out.png: for the pictures that the testbench writes"""
import struct, sys, zlib
f = open(sys.argv[1], "rb")
head = f.readline().split(); w, h = int(head[1]), int(head[2]); d = f.read()
raw = b"".join(b"\0" + d[y * w * 3:(y + 1) * w * 3] for y in range(h))
chunk = lambda t, b: struct.pack(">I", len(b)) + t + b + struct.pack(">I", zlib.crc32(t + b))
open(sys.argv[2], "wb").write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))
