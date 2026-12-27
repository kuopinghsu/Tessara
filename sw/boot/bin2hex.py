#!/usr/bin/env python3
"""bin2hex.py file.bin bytes: words of 16 bytes for $readmemh, filled with zeros"""
import sys
d = open(sys.argv[1], 'rb').read()
n = int(sys.argv[2])
if len(d) > n:
    sys.exit(f'{len(d)} bytes do not fit into {n}')
d += bytes(n - len(d))
for i in range(0, n, 16):
    print(d[i:i + 16][::-1].hex())
