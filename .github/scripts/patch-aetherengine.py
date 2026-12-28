#!/usr/bin/env python3
"""AetherEngine 7.87.0: Swift gives up type-checking one expression in a benchmark helper.
Rewrite it with explicit types in the checked-out package. Delete once a release fixes it."""
import os, re, stat

path = "build/SourcePackages/checkouts/AetherEngine/Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift"
new = """        var nals: [[UInt8]] = [[70, 1, 0x50], sei]
        for i in 0 ..< 4 {
            var slice: [UInt8] = [38, 1]
            for j in 0 ..< sliceBytes / 4 {
                let step: Int = j &* 7 &+ i
                let value: UInt8 = 0x11 &+ UInt8(truncatingIfNeeded: step)
                slice.append(value | 1)
            }
            nals.append(slice)
        }
        var packet: [UInt8] = []
        for nal in nals {
            let count: Int = nal.count
            for shift in [24, 16, 8, 0] {
                packet.append(UInt8((count >> shift) & 0xFF))
            }
            packet.append(contentsOf: nal)
        }
        return packet
    }
"""
source = open(path).read()
pattern = r"        let nals: \[\[UInt8\]\] = \[\[35 << 1.*?return nals\.flatMap \{ nal in.*?\n        \}\n    \}\n"
source, count = re.subn(pattern, lambda _: new, source, flags=re.S)
if count != 1:
    raise SystemExit("patch-aetherengine: the expected code was not found")
os.chmod(path, os.stat(path).st_mode | stat.S_IWUSR)
open(path, "w").write(source)
print("Patched PerFrameBenchmark.swift")
