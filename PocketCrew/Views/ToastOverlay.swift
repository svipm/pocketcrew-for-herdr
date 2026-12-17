import SwiftUI
import UIKit

struct ToastMessage: Identifiable, Equatable, Sendable {
    enum Style: Equatable, Sendable {
        case info
        case success
        case warning
        case error

        var symbol: String {
            switch self {
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .error: return "xmark.octagon.fill"
            }
        }

        var tint: Color {
            switch self {
            case .info: return PocketPalette.accent
            case .success: return PocketPalette.success
            case .warning: return PocketPalette.amber
            case .error: return PocketPalette.danger
            }
        }
    }

    let id: UUID
    let style: Style
    let title: String
    let detail: String?

    init(
        id: UUID = UUID(),
        style: Style = .info,
        title: String,
        detail: String? = nil
    ) {
        self.id = id
        self.style = style
        self.title = title
        self.detail = detail
    }
}

struct ToastBannerView: View {
    let toast: ToastMessage
    var onDismiss: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(toast.style.tint.opacity(0.14))
                    .frame(width: 32, height: 32)
                Image(systemName: toast.style.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(toast.style.tint)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(PocketPalette.ink)
                    .lineLimit(2)

                if let detail = toast.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(PocketPalette.muted)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 4)

            Image(systemName: "xmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(PocketPalette.muted.opacity(0.8))
                .padding(6)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(PocketPalette.elevatedCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(toast.style.tint.opacity(0.24), lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.14), radius: 16, x: 0, y: 8)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture {
            PocketHaptics.selection()
            onDismiss()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint("轻点关闭提示")
    }
}

@MainActor
enum PocketHaptics {
    static var isEnabled: Bool = true

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard isEnabled else { return }
        let generator = UIImpactFeedbackGenerator(style: style)
        generator.prepare()
        generator.impactOccurred()
    }

    static func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        guard isEnabled else { return }
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(type)
    }

    static func selection() {
        guard isEnabled else { return }
        let generator = UISelectionFeedbackGenerator()
        generator.prepare()
        generator.selectionChanged()
    }
}

private struct ToastOverlayModifier: ViewModifier {
    @Binding var toast: ToastMessage?
    let duration: TimeInterval

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                if let current = toast {
                    ToastBannerView(toast: current) {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            toast = nil
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(100)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.86), value: toast)
            .task(id: toast?.id) {
                guard let currentID = toast?.id, duration > 0 else { return }
                let nanos = UInt64(duration * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled, toast?.id == currentID else { return }
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    toast = nil
                }
            }
    }
}

extension View {
    func toastOverlay(toast: Binding<ToastMessage?>, duration: TimeInterval = 3.2) -> some View {
        modifier(ToastOverlayModifier(toast: toast, duration: duration))
    }
}
