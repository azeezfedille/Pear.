import SwiftUI

/// A small orange "Experimental" tag, for features that work but may be incomplete or change between versions
/// (Pear.pair today).
struct ExperimentalBadge: View {
    var body: some View {
        Text("Experimental")
            .font(.archivo(size: 10, weight: .bold))
            .textCase(.uppercase)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.orange)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.orange.opacity(0.18), in: Capsule())
            .accessibilityLabel("Experimental")
    }
}
