#!/usr/bin/env python3 -I
"""Write the Finder window layout (.DS_Store) for the SPIKE installer DMG.

Standard library only. Produces a single-leaf Finder store: icon view, no toolbar or sidebar,
fixed window size and an icon position for every item. Usage: dmg-layout.py /path/.DS_Store
"""
import plistlib
import struct
import sys

WINDOW = (600, 360)        # content size in points
ICON_SIZE = 112
TEXT_SIZE = 13
POSITIONS = {              # icon centres in window coordinates
    "SPIKE.app": (160, 150),
    "Applications": (440, 150),
    "START.txt": (240, 285),
    "LICENSE.txt": (360, 285),
}


def record(name, code, kind, payload):
    encoded = name.encode("utf-16-be")
    head = struct.pack(">I", len(encoded) // 2) + encoded + code.encode() + kind.encode()
    return head + payload


def blob(data):
    return struct.pack(">I", len(data)) + data


def records():
    bwsp = plistlib.dumps({
        "ContainerShowSidebar": False, "ShowPathbar": False, "ShowSidebar": False,
        "ShowStatusBar": False, "ShowTabView": False, "ShowToolbar": False, "SidebarWidth": 0,
        "WindowBounds": "{{200, 160}, {%d, %d}}" % WINDOW,
    }, fmt=plistlib.FMT_BINARY)
    icvp = plistlib.dumps({
        "arrangeBy": "none", "backgroundType": 0,
        "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
        "gridOffsetX": 0.0, "gridOffsetY": 0.0, "gridSpacing": 100.0,
        "iconSize": float(ICON_SIZE), "textSize": float(TEXT_SIZE), "labelOnBottom": True,
        "showIconPreview": True, "showItemInfo": False, "viewOptionsVersion": 1,
    }, fmt=plistlib.FMT_BINARY)
    items = [
        (".", "bwsp", "blob", blob(bwsp)),
        (".", "icvp", "blob", blob(icvp)),
        (".", "vSrn", "long", struct.pack(">I", 1)),
        (".", "vstl", "type", b"icnv"),
    ]
    for name, (x, y) in POSITIONS.items():
        items.append((name, "Iloc", "blob", blob(struct.pack(">II", x, y) + b"\xff" * 6 + b"\x00\x00")))
    # Finder expects records sorted by case-insensitive name, then code.
    items.sort(key=lambda r: (r[0].lower(), r[1]))
    return [record(*r) for r in items]


class Buddy:
    """Minimal buddy allocator matching the .DS_Store 'Bud1' container."""

    def __init__(self):
        self.free = [[] for _ in range(32)]
        self.free[31] = [0]

    def allocate(self, size):
        width = max(5, (size - 1).bit_length())
        level = width
        while not self.free[level]:
            level += 1
        offset = self.free[level].pop(0)
        while level > width:   # split, keeping the upper buddy free
            level -= 1
            self.free[level].append(offset + (1 << level))
            self.free[level].sort()
        return offset, width


def build():
    leaf_records = records()
    leaf = struct.pack(">II", 0, len(leaf_records)) + b"".join(leaf_records)
    assert len(leaf) <= 0x1000, "layout must fit one B-tree page"

    alloc = Buddy()
    alloc.allocate(32)                       # file header
    root_off, root_w = alloc.allocate(2048)  # allocator info (block 0)
    dsdb_off, dsdb_w = alloc.allocate(32)    # B-tree header (block 1)
    leaf_off, leaf_w = alloc.allocate(0x1000)  # leaf node (block 2)
    offsets = [root_off | root_w, dsdb_off | dsdb_w, leaf_off | leaf_w]

    dsdb = struct.pack(">IIIII", 2, 0, len(leaf_records), 1, 0x1000)
    root = struct.pack(">II", len(offsets), 0) + struct.pack(">%dI" % len(offsets), *offsets)
    root += b"\0" * 4 * (256 - len(offsets) % 256)
    root += struct.pack(">I", 1) + struct.pack(">B", 4) + b"DSDB" + struct.pack(">I", 1)
    for level in alloc.free:
        root += struct.pack(">I", len(level)) + b"".join(struct.pack(">I", o) for o in level)
    assert len(root) <= 2048

    size = leaf_off + 0x1000
    data = bytearray(size + 4)

    def put(offset, payload):
        data[4 + offset:4 + offset + len(payload)] = payload

    data[0:4] = struct.pack(">I", 1)
    put(0, b"Bud1" + struct.pack(">III", root_off, 2048, root_off)
        + bytes.fromhex("0000100c000000870000200b00000000"))
    put(root_off, root)
    put(dsdb_off, dsdb)
    put(leaf_off, leaf)
    return bytes(data)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("usage: dmg-layout.py /path/.DS_Store")
    with open(sys.argv[1], "wb") as out:
        out.write(build())
