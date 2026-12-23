import SwiftUI

/// Inline error banner (DESIGN.md §9: banners, not alert spam). One row per failed block.
struct ErrorBanner: View {
    let messages: [String]
    var onDismiss: (() -> Void)?

    var body: some View {
        if !messages.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Rectangle().fill(Theme.loss).frame(width: 2)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(messages, id: \.self) { message in
                        Text(message)
                            .font(Theme.small)
                            .foregroundStyle(Theme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.caption)
                            .foregroundStyle(Theme.inkSoft)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Dismiss")
                }
            }
            .padding(10)
            .background(Theme.loss.opacity(0.10))
            .overlay(Rectangle().stroke(Theme.loss.opacity(0.5), lineWidth: 0.5))
        }
    }
}
