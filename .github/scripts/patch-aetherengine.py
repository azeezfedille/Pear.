#!/usr/bin/env python3
"""AetherEngine 7.87.0: two spots in a benchmark helper don't compile with Xcode 26.
1. Swift gives up type-checking the key frame packet expression: rewrite it with explicit types.
2. "sending 'key' risks causing data races": pass the values to median() instead of a key path.
Rewrites the checked-out package. Delete once a release fixes both."""
import os, re, stat

path = "build/SourcePackages/checkouts/AetherEngine/Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift"

packet = """        var nals: [[UInt8]] = [[70, 1, 0x50], sei]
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

# (regex, replacement, expected number of matches)
patches = [
    (r"        let nals: \[\[UInt8\]\] = \[\[35 << 1.*?return nals\.flatMap \{ nal in.*?\n        \}\n    \}\n",
     packet, 1),
    (re.escape("func median(_ key: KeyPath<FrameUpscaler.StageTimes, Double>) -> Double {"),
     "func median(_ values: [Double]) -> Double {", 1),
    (re.escape("let sorted = steps.map { $0[keyPath: key] }.sorted()"),
     "let sorted = values.sorted()", 1),
    (re.escape(r"median(\.ml), median(\.edge)"),
     "median(steps.map { $0.ml }), median(steps.map { $0.edge })", 1),
    (re.escape(r"median(\.metalGPU)"),
     "median(steps.map { $0.metalGPU })", 1),
]

source = open(path).read()
for pattern, new, expected in patches:
    source, count = re.subn(pattern, lambda _: new, source, flags=re.S)
    if count != expected:
        raise SystemExit(f"patch-aetherengine: the expected code was not found: {pattern}")
os.chmod(path, os.stat(path).st_mode | stat.S_IWUSR)
open(path, "w").write(source)
print("Patched PerFrameBenchmark.swift")
