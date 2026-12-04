#!/usr/bin/env python3
"""List OPN/OPNA register writes from an uncompressed VGM file.

Usage:
  scripts/vgm_reg_writes.py file.vgm [--reg 0x27] [--port 0|1] [--limit N]

Prints one line per write: time in seconds (44.1 kHz VGM ticks), port, register
and value. Handles the YM2203 (0x55) and YM2608 (0x56 port 0, 0x57 port 1)
commands plus waits; data blocks are skipped. Use it with BootTester's
`BOOTTEST_VGM` to see what a program writes.

VGMLogger leaves out the timer registers ($24-$26) and logs only the mode
bits of $27, so for timer or raw $27 values use BootTester's port trace
(`BOOTTEST_PORT_TRACE_PATH`, `BOOTTEST_PORT_TRACE_PORTS=44,45`) instead.
"""
import argparse
import struct
import sys


def iter_writes(data):
  version = struct.unpack_from("<I", data, 0x08)[0]
  offset = 0x40
  if version >= 0x150:
    rel = struct.unpack_from("<I", data, 0x34)[0]
    if rel:
      offset = 0x34 + rel
  pos, ticks = offset, 0
  while pos < len(data):
    cmd = data[pos]
    if cmd in (0x55, 0x56, 0x57):
      port = 1 if cmd == 0x57 else 0
      yield ticks, port, data[pos + 1], data[pos + 2]
      pos += 3
    elif cmd == 0x61:
      ticks += struct.unpack_from("<H", data, pos + 1)[0]
      pos += 3
    elif cmd == 0x62:
      ticks += 735; pos += 1
    elif cmd == 0x63:
      ticks += 882; pos += 1
    elif 0x70 <= cmd <= 0x7F:
      ticks += (cmd & 0x0F) + 1; pos += 1
    elif cmd == 0x66:
      return
    elif cmd == 0x67:
      size = struct.unpack_from("<I", data, pos + 3)[0]
      pos += 7 + size
    elif 0x30 <= cmd <= 0x3F:
      pos += 2
    elif 0x40 <= cmd <= 0x5F:
      pos += 3
    elif 0xA0 <= cmd <= 0xBF:
      pos += 3
    elif 0xC0 <= cmd <= 0xDF:
      pos += 4
    elif 0xE0 <= cmd <= 0xFF:
      pos += 5
    else:
      sys.exit(f"unknown VGM command 0x{cmd:02X} at 0x{pos:X}")


def main():
  ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
  ap.add_argument("vgm")
  ap.add_argument("--reg", type=lambda s: int(s, 0))
  ap.add_argument("--port", type=int, choices=(0, 1))
  ap.add_argument("--limit", type=int, default=0)
  args = ap.parse_args()
  with open(args.vgm, "rb") as f:
    data = f.read()
  if data[:4] != b"Vgm ":
    sys.exit("not an uncompressed VGM file")
  shown = 0
  for ticks, port, reg, value in iter_writes(data):
    if args.reg is not None and reg != args.reg:
      continue
    if args.port is not None and port != args.port:
      continue
    print(f"{ticks / 44100:9.4f}s  port{port}  reg 0x{reg:02X} = 0x{value:02X}")
    shown += 1
    if args.limit and shown >= args.limit:
      break


if __name__ == "__main__":
  main()
