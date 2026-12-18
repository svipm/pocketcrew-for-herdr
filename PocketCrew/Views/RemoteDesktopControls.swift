import SwiftUI
import UIKit

extension RemoteDesktopView {
    var collapsedControlsPill: some View {
        Button {
            PocketHaptics.selection()
            withAnimation(.snappy(duration: 0.24)) {
                showControls = true
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: controller.pointerMode.symbol)
                    .font(.system(size: 11, weight: .semibold))
                if controller.currentZoomScale > 1.01 {
                    Text(String(format: "%.1fx", controller.currentZoomScale))
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                }
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 10)
            .frame(height: 30)
            .glassEffect(.regular.tint(.black.opacity(0.42)), in: .capsule)
        }
        .buttonStyle(.plain)
        .opacity(0.78)
        .accessibilityLabel("展开远程桌面工具栏")
    }

    var topBar: some View {
        HStack(spacing: 8) {
            Button(action: onClose) {
                Label("返回", systemImage: "chevron.left")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .capsule)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 1) {
                Text(session.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(session.isTunneled ? "SSH 加密隧道" : "Tailscale 直连")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.48), in: Capsule())

            Spacer()

            if controller.currentZoomScale > 1.01 {
                Button {
                    PocketHaptics.selection()
                    controller.resetZoom()
                } label: {
                    Text(String(format: "%.1fx", controller.currentZoomScale))
                        .font(.caption.monospaced().weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(height: 36)
                        .glassEffect(.regular.tint(PocketPalette.accent.opacity(0.72)), in: .capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("重置缩放为 100%")
            }

            Button {
                PocketHaptics.impact(.light)
                controller.reload()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重新加载远程屏幕")

            Button {
                PocketHaptics.selection()
                withAnimation(.snappy(duration: 0.24)) {
                    showControls = false
                }
            } label: {
                Label("收起", systemImage: "chevron.up")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .glassEffect(.regular.tint(.black.opacity(0.38)), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起工具栏进入全屏")
        }
    }

    var pointerModeHintText: String {
        switch controller.pointerMode {
        case .direct:
            return controller.dragModeEnabled
                ? "拖拽模式已开启 · 单指按住拖动选区或窗口（双指仍可滚屏/缩放）"
                : "点按单击 · 双击左键 · 长按右键 · 拖动滚动 · 捏合缩放"
        case .trackpad:
            return controller.dragModeEnabled
                ? "触控板拖拽模式 · 单指拖动选区或窗口 · 双指滚屏/缩放"
                : "单指移光标 · 轻点左键 · 双指轻点右键 · 长按拖动 · 双指滚动/缩放"
        }
    }

    var pointerModeSwitchPill: some View {
        HStack(spacing: 2) {
            ForEach(RemotePointerMode.allCases) { mode in
                let isSelected = controller.pointerMode == mode
                Button {
                    controller.setPointerMode(mode)
                } label: {
                    Label(mode.rawValue, systemImage: mode.symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.74))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(PocketPalette.accent.opacity(0.9))
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(mode.rawValue)模式")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .glassEffect(.regular.tint(.black.opacity(0.5)), in: .capsule)
    }

    var shortcutBar: some View {
        VStack(spacing: 5) {
            if let hint = controller.transientHint {
                Text(hint)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.68), in: Capsule())
                    .transition(.opacity)
            } else {
                Text(pointerModeHintText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(controller.dragModeEnabled ? Color(red: 1.0, green: 0.78, blue: 0.36) : .white.opacity(0.86))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(.black.opacity(0.45), in: Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    pointerModeSwitchPill

                    Button {
                        PocketHaptics.selection()
                        keyboardActive.toggle()
                    } label: {
                        Label(keyboardActive ? "收起键盘" : "键盘", systemImage: "keyboard")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(height: 34)
                            .glassEffect(.regular.tint(PocketPalette.accent.opacity(0.75)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开 iOS 键盘，文字将发送到远程电脑当前焦点")

                    Button {
                        controller.toggleDragMode()
                    } label: {
                        Label("拖拽", systemImage: controller.dragModeEnabled ? "hand.draw.fill" : "hand.draw")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .glassEffect(
                                .regular.tint(controller.dragModeEnabled ? PocketPalette.amber.opacity(0.88) : .black.opacity(0.48)),
                                in: .capsule
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.dragModeEnabled ? "关闭左键拖拽模式" : "开启左键拖拽模式")

                    Button {
                        controller.pasteFromiOSClipboard()
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 11)
                            .frame(height: 34)
                            .glassEffect(.regular.tint(.black.opacity(0.48)), in: .capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("将 iPhone 剪贴板文本发送到远端焦点")

                    ForEach(RemoteModifierKey.allCases) { modifier in
                        let isLatched = controller.latchedModifiers.contains(modifier)
                        Button {
                            controller.toggleModifier(modifier)
                        } label: {
                            Text(modifier.rawValue)
                                .font(.caption.monospaced().weight(.semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 11)
                                .frame(height: 34)
                                .glassEffect(
                                    .regular.tint(isLatched ? PocketPalette.violet.opacity(0.88) : .black.opacity(0.48)),
                                    in: .capsule
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(modifier.rawValue) 修饰键\(isLatched ? "已按下" : "")")
                    }

                    ForEach(RemoteKeyShortcut.allCases) { shortcut in
                        Button {
                            PocketHaptics.impact(.light)
                            controller.sendShortcut(shortcut)
                        } label: {
                            Group {
                                if ["↑", "↓", "←", "→"].contains(shortcut.rawValue) {
                                    Text(shortcut.rawValue)
                                        .font(.caption.monospaced().weight(.bold))
                                        .frame(width: 34, height: 34)
                                } else {
                                    Text(shortcut.rawValue)
                                        .font(.caption.monospaced().weight(.semibold))
                                        .padding(.horizontal, 11)
                                        .frame(height: 34)
                                }
                            }
                            .foregroundStyle(.white)
                            .glassEffect(.regular.tint(.black.opacity(0.48)), in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(shortcut.accessibilityLabel)
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
            }
        }
    }
}
