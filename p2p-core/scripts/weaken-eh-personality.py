#!/usr/bin/env python3
"""Mark _rust_eh_personality as a weak definition in a thin Rust static library, in place.

libp2p_core.a and LibDovi's libdovi.a are both Rust static libraries, so each defines this symbol and
the app fails to link with "duplicate symbol". A weak copy merges with libdovi's. Making ours local
instead would add a second personality routine, and compact unwind allows only three per binary.
Xcode ships no objcopy, so this sets the Mach-O N_WEAK_DEF bit directly. LibTrueHD's build.sh does the same.
"""
import struct
import sys

SYMBOL = b"_rust_eh_personality"


def weaken(data, base):
    """Weaken the symbol in the Mach-O object that starts at `base`. Returns the definitions found."""
    if data[base:base + 4] != b"\xcf\xfa\xed\xfe":  # not a 64-bit Mach-O object
        return 0
    ncmds = struct.unpack_from("<I", data, base + 16)[0]
    offset, hits = base + 32, 0
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        if cmd == 0x2:  # LC_SYMTAB
            symoff, nsyms, stroff = struct.unpack_from("<III", data, offset + 8)
            for i in range(nsyms):
                entry = base + symoff + 16 * i
                strx, ntype, _, desc = struct.unpack_from("<IBBH", data, entry)
                start = base + stroff + strx
                external_definition = ntype & 0x01 and ntype & 0x0E == 0x0E
                if external_definition and data[start:start + len(SYMBOL) + 1] == SYMBOL + b"\0":
                    struct.pack_into("<H", data, entry + 6, desc | 0x0080)  # N_WEAK_DEF
                    hits += 1
        offset += size
    return hits


def main(path):
    with open(path, "rb") as f:
        data = bytearray(f.read())
    if data[:8] != b"!<arch>\n":
        sys.exit(f"{path}: not a thin static library")
    offset, hits = 8, 0
    while offset + 60 <= len(data):
        name = data[offset:offset + 16].decode().strip()
        size = int(data[offset + 48:offset + 58])
        body = offset + 60
        if name.startswith("#1/"):  # BSD long name, stored in front of the contents
            body += int(name[3:])
        hits += weaken(data, body)
        offset += 60 + size + (size & 1)
    if not hits:
        sys.exit(f"{path}: no definition of {SYMBOL.decode()} found")
    with open(path, "wb") as f:
        f.write(data)
    print(f"weakened {SYMBOL.decode()} ({hits}) in {path}")


if __name__ == "__main__":
    main(sys.argv[1])
