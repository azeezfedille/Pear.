AetherEngine 7.87.0 (https://github.com/superuser404notfound/AetherEngine), under its own LICENSE.

Changed from upstream:
- Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift: two fixes so it compiles with Xcode 26.
- Package.swift: only the AetherEngine library is kept (no SMB, CLI, examples or tests).

To update: replace Sources/AetherEngine and Package.swift with a newer release, then redo the changes if still needed.
