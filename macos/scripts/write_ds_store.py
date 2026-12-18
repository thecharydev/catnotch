#!/usr/bin/env python3
"""Write a minimal, valid macOS .DS_Store for a DMG installer window.

Sets:
  - Window bounds (default 660x348 content area, toolbar/sidebar/pathbar/statusbar hidden)
  - Icon view with configurable icon size (default 104px), 13pt labels, and custom background image
  - Exact icon coordinates for CatNotch.app and Applications
"""

import argparse
import os
import plistlib
import struct
from pathlib import Path


def alias_record(target_path: Path, mount_root: Path) -> bytes:
    """Build a classic macOS Alias v2 record for target_path inside mount_root.

    Finder's .DS_Store `backgroundImageAlias` expects a classic AliasRecord (`alis`),
    not a modern `book` bookmark blob.
    """
    st_vol = os.stat(mount_root)
    st_file = os.stat(target_path)
    st_parent = os.stat(target_path.parent)
    mac_epoch = 2082844800
    vol_created = (int(getattr(st_vol, "st_birthtime", st_vol.st_mtime)) + mac_epoch) & 0xFFFFFFFF
    file_created = (int(getattr(st_file, "st_birthtime", st_file.st_mtime)) + mac_epoch) & 0xFFFFFFFF
    vol_name = mount_root.name or "CatNotch"
    file_name = target_path.name
    parent_name = target_path.parent.name
    rel_posix = target_path.relative_to(mount_root).as_posix()

    def pstring(s: str, max_len: int) -> bytes:
        raw = s.encode("mac_roman", errors="replace")[:max_len]
        return bytes([len(raw)]) + raw + b"\x00" * (max_len - len(raw))

    def tag(tag_id: int, data: bytes) -> bytes:
        pad = b"\x00" if len(data) % 2 else b""
        return struct.pack(">HH", tag_id, len(data)) + data + pad

    vol_u16 = vol_name.encode("utf-16-be")
    file_u16 = file_name.encode("utf-16-be")
    carbon_path = f"{vol_name}:{rel_posix.replace('/', ':')}".encode("mac_roman", errors="replace")

    extras = bytearray()
    extras += tag(0, parent_name.encode("mac_roman", errors="replace"))
    extras += tag(1, struct.pack(">I", st_parent.st_ino & 0xFFFFFFFF))
    extras += tag(2, carbon_path)
    extras += tag(14, struct.pack(">H", len(file_name)) + file_u16)
    extras += tag(15, struct.pack(">H", len(vol_name)) + vol_u16)
    extras += tag(18, rel_posix.encode("utf-8"))
    extras += tag(19, str(mount_root).encode("utf-8"))
    extras += struct.pack(">HH", 0xFFFF, 0)

    header_len = 150
    total_len = header_len + len(extras)

    body = bytearray()
    body += struct.pack(">IHHh", 0, total_len, 2, 0)  # appInfo, recordSize, version=2, kind=0 (file)
    body += pstring(vol_name, 27)
    body += struct.pack(">IHH", vol_created, 5, 0x482B)  # volumeCreated, volumeType=5, volumeSig='H+'
    body += struct.pack(">I", st_parent.st_ino & 0xFFFFFFFF)
    body += pstring(file_name, 63)
    body += struct.pack(">IIII", st_file.st_ino & 0xFFFFFFFF, file_created, 0, 0)
    body += struct.pack(">hhIH", -1, -1, 0, 0)
    body += b"\x00" * 10
    assert len(body) == header_len
    return bytes(body) + bytes(extras)


def encode_record(name: str, code: bytes, dtype: bytes, value: bytes | int) -> bytes:
    name_utf16 = name.encode("utf-16-be")
    out = bytearray()
    out += struct.pack(">I", len(name))
    out += name_utf16
    out += code
    out += dtype
    if dtype == b"blob":
        assert isinstance(value, (bytes, bytearray))
        out += struct.pack(">I", len(value))
        out += value
    elif dtype in (b"long", b"shor"):
        assert isinstance(value, int)
        out += struct.pack(">I", value)
    elif dtype == b"bool":
        assert isinstance(value, int)
        out += struct.pack("B", value & 1)
    else:
        raise ValueError(f"Unsupported dtype: {dtype!r}")
    return bytes(out)


def size_to_log2(n: int) -> int:
    k = 5  # minimum 32-byte buddy block
    while (1 << k) < n:
        k += 1
    return k


def build_ds_store(records: list[tuple[str, bytes, bytes, bytes | int]]) -> bytes:
    # Sort records case-insensitively by UTF-16 name, then 4-byte code.
    sorted_recs = sorted(records, key=lambda r: (r[0].lower().encode("utf-16-be"), r[1]))

    # B-tree leaf node (block 1)
    leaf = bytearray()
    leaf += struct.pack(">II", 0, len(sorted_recs))
    for rec in sorted_recs:
        leaf += encode_record(*rec)
    leaf_log2 = size_to_log2(len(leaf))
    leaf_size = 1 << leaf_log2
    leaf_padded = bytes(leaf) + b"\x00" * (leaf_size - len(leaf))

    # DSDB header (block 2)
    dsdb = struct.pack(">IIIII", 1, 0, len(sorted_recs), 1, 0x1000)
    dsdb_log2 = size_to_log2(len(dsdb))
    dsdb_size = 1 << dsdb_log2
    dsdb_padded = dsdb + b"\x00" * (dsdb_size - len(dsdb))

    # Lay out blocks in the Buddy allocator address space (offsets relative to byte 4).
    # Keep block 0 (root) at offset >= 0x1000 or place data blocks first starting at 0x20.
    # Let's place leaf at 0x1000 (aligned to 4096) or sequentially aligned to each block's size.
    # Standard Buddy allocator places blocks at offsets aligned to their own size.
    cursor = 0x1000

    def alloc_at(size: int) -> int:
        nonlocal cursor
        if cursor % size != 0:
            cursor = ((cursor // size) + 1) * size
        off = cursor
        cursor += size
        return off

    leaf_off = alloc_at(leaf_size)
    dsdb_off = alloc_at(dsdb_size)

    # Root block (block 0): Buddy allocator pads the block address table to multiples of 256 entries.
    n_blocks = 3
    table_slots = 256
    root_body_len = 8 + 4 * table_slots + 4 + (1 + 4 + 4) + 32 * 4
    root_log2 = size_to_log2(root_body_len)
    root_size = 1 << root_log2
    root_off = alloc_at(root_size)

    block_addrs = [
        (root_off & ~0x1F) | root_log2,
        (leaf_off & ~0x1F) | leaf_log2,
        (dsdb_off & ~0x1F) | dsdb_log2,
    ] + [0] * (table_slots - n_blocks)

    root = bytearray()
    root += struct.pack(">II", n_blocks, 0)
    for addr in block_addrs:
        root += struct.pack(">I", addr)
    root += struct.pack(">I", 1)  # 1 directory entry
    root += struct.pack("B", 4) + b"DSDB" + struct.pack(">I", 2)
    root += b"\x00" * (32 * 4)  # 32 empty free lists
    root_padded = bytes(root) + b"\x00" * (root_size - len(root))

    total_after_4 = root_off + root_size
    buf = bytearray(4 + total_after_4)
    buf[0:4] = b"\x00\x00\x00\x01"
    # Buddy header at offset 4 (32 bytes): Bud1 + root_off + root_size + root_off + 16 zeros
    buf[4:36] = b"Bud1" + struct.pack(">III", root_off, root_size, root_off) + b"\x00" * 16
    buf[4 + leaf_off : 4 + leaf_off + leaf_size] = leaf_padded
    buf[4 + dsdb_off : 4 + dsdb_off + dsdb_size] = dsdb_padded
    buf[4 + root_off : 4 + root_off + root_size] = root_padded
    return bytes(buf)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mount", required=True, help="Mounted DMG volume path")
    parser.add_argument("--app-name", default="CatNotch.app")
    parser.add_argument("--background", required=True, help="Path to background image inside mount")
    parser.add_argument("--window-pos", default="240,260", help="Window origin x,y")
    parser.add_argument("--window-size", default="660,348", help="Window width,height")
    parser.add_argument("--icon-size", type=int, default=104)
    parser.add_argument("--text-size", type=int, default=13)
    parser.add_argument("--app-pos", default="195,138", help="App icon x,y")
    parser.add_argument("--apps-pos", default="465,138", help="Applications icon x,y")
    args = parser.parse_args()

    win_x, win_y = (int(v) for v in args.window_pos.split(","))
    win_w, win_h = (int(v) for v in args.window_size.split(","))
    app_x, app_y = (int(v) for v in args.app_pos.split(","))
    apps_x, apps_y = (int(v) for v in args.apps_pos.split(","))

    mount = Path(args.mount)
    bg_path = Path(args.background)
    alias = alias_record(bg_path, mount)

    bwsp = plistlib.dumps(
        {
            "ContainerShowSidebar": False,
            "ShowPathbar": False,
            "ShowSidebar": False,
            "ShowStatusBar": False,
            "ShowTabView": False,
            "ShowToolbar": False,
            "WindowBounds": f"{{{{{win_x}, {win_y}}}, {{{win_w}, {win_h}}}}}",
        },
        fmt=plistlib.FMT_BINARY,
    )

    icvp = plistlib.dumps(
        {
            "arrangeBy": "none",
            "backgroundColorBlue": 0.0,
            "backgroundColorGreen": 0.0,
            "backgroundColorRed": 0.0,
            "backgroundImageAlias": alias,
            "backgroundType": 2,
            "gridOffsetX": 0.0,
            "gridOffsetY": 0.0,
            "gridSpacing": 100.0,
            "iconSize": float(args.icon_size),
            "labelOnBottom": True,
            "showIconPreview": True,
            "showItemInfo": False,
            "textSize": float(args.text_size),
            "viewOptionsVersion": 1,
        },
        fmt=plistlib.FMT_BINARY,
    )

    def iloc(x: int, y: int) -> bytes:
        return struct.pack(">II", x, y) + b"\xff\xff\xff\xff\xff\xff\x00\x00"

    records = [
        (".", b"bwsp", b"blob", bwsp),
        (".", b"icvp", b"blob", icvp),
        (".", b"vSrn", b"long", 1),
        (args.app_name, b"Iloc", b"blob", iloc(app_x, app_y)),
        ("Applications", b"Iloc", b"blob", iloc(apps_x, apps_y)),
    ]

    ds_store_bytes = build_ds_store(records)
    (mount / ".DS_Store").write_bytes(ds_store_bytes)


if __name__ == "__main__":
    main()
