import SwiftUI
import UIKit

struct RemoteDesktopView: View {
    let session: RemoteScreenSession
    let onClose: () -> Void

    @StateObject var controller = RemoteDesktopController()
    @State var showControls = true
    @State var keyboardActive = false

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.09, blue: 0.10)
                .ignoresSafeArea()

            NoVNCWebView(
                url: session.url,
                vncPassword: session.vncPassword,
                controller: controller
            )
            .ignoresSafeArea(edges: .bottom)

            RemoteTouchSurface(
                pointerMode: controller.pointerMode,
                dragModeEnabled: controller.dragModeEnabled,
                cursorPosition: $controller.cursorPosition,
                onEvent: controller.handleTouch
            )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(!controller.needsWebPageInput)
                .accessibilityHidden(true)

            if controller.pointerMode == .trackpad
                && !controller.needsWebPageInput
                && !controller.isLoading
                && controller.loadError == nil {
                RemoteVirtualCursorOverlay(
                    normalizedPosition: controller.cursorPosition,
                    pulseToken: controller.cursorPulseToken,
                    pulseKind: controller.cursorPulseKind,
                    isDragging: controller.isCursorDragging
                )
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }

            RemoteKeyboardInput(
                isActive: $keyboardActive,
                onText: controller.sendText,
                onBackspace: controller.sendBackspace,
                onReturn: { controller.sendShortcut(.enter) }
            )
            .frame(width: 1, height: 1)
            .accessibilityHidden(true)

            if controller.isLoading {
                VStack(spacing: 12) {
                    ProgressView()
                        .tint(.white)
                    Text("正在连接 \(session.title) 桌面…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                    Text(session.subtitle)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.white.opacity(0.75))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }

            if let error = controller.loadError {
                VStack(spacing: 12) {
                    Image(systemName: "display.trianglebadge.exclamationmark")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(PocketPalette.amber)
                    Text("无法加载远程屏幕")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                    Text("请确认电脑已启动 VNC 与 noVNC（websockify），且端口设置与配置一致。")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.68))
                        .multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("重试") { controller.reload() }
                            .buttonStyle(.borderedProminent)
                            .tint(PocketPalette.accent)
                        Button("返回") { onClose() }
                            .buttonStyle(.bordered)
                            .tint(.white)
                    }
                    .padding(.top, 4)
                }
                .padding(20)
                .frame(maxWidth: 320)
                .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(.white.opacity(0.18), lineWidth: 1)
                }
                .padding(24)
            }

            VStack {
                if showControls {
                    topBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                } else {
                    HStack {
                        Spacer()
                        collapsedControlsPill
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .topTrailing)))
                }
                Spacer()
                if showControls {
                    shortcutBar
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .statusBarHidden(!showControls)
        .onDisappear {
            keyboardActive = false
            controller.releaseAllModifiers()
            controller.cancelPendingTasks()
        }
    }

}
