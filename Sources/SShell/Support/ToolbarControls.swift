import SwiftUI

enum ToolbarControlMetrics {
    static let height: CGFloat = 26
    static let iconWidth: CGFloat = 34
    static let cornerRadius: CGFloat = 7
}

struct ToolbarPillButton: View {
    let title: String
    let systemImage: String
    var showsTitle = true
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                if showsTitle {
                    Text(title)
                        .lineLimit(1)
                }
            }
            .font(.callout)
            .foregroundColor(prominent ? .white : .primary)
            .padding(.horizontal, showsTitle ? 10 : 0)
            .frame(
                minWidth: showsTitle ? nil : ToolbarControlMetrics.iconWidth,
                minHeight: ToolbarControlMetrics.height,
                maxHeight: ToolbarControlMetrics.height
            )
            .background(
                prominent ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
            )
            .overlay {
                if !prominent {
                    RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                        .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
                }
            }
        }
        .buttonStyle(.plain)
        .help(title)
    }
}

struct ToolbarStaticPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.callout.monospaced())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 10)
            .frame(height: ToolbarControlMetrics.height)
            .background(
                Color(nsColor: .controlBackgroundColor),
                in: RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: ToolbarControlMetrics.cornerRadius, style: .continuous)
                    .stroke(Color(nsColor: .separatorColor).opacity(0.45), lineWidth: 0.5)
            }
    }
}
