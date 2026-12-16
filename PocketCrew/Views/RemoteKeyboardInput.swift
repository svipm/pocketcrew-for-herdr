import SwiftUI
import UIKit

/// A native iOS keyboard proxy that forwards committed text to the focused remote desktop.
struct RemoteKeyboardInput: UIViewRepresentable {
    @Binding var isActive: Bool
    let onText: (String) -> Void
    let onBackspace: () -> Void
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(isActive: $isActive, onText: onText, onBackspace: onBackspace, onReturn: onReturn)
    }

    func makeUIView(context: Context) -> UITextField {
        let textField = BackspaceAwareTextField(frame: .zero)
        textField.onDeleteBackwardWhenEmpty = { [weak coordinator = context.coordinator] in
            coordinator?.onBackspace()
        }
        textField.delegate = context.coordinator
        textField.keyboardType = .default
        textField.autocapitalizationType = .none
        textField.autocorrectionType = .no
        textField.spellCheckingType = .no
        textField.smartQuotesType = .no
        textField.smartDashesType = .no
        textField.textContentType = .none
        textField.returnKeyType = .default
        textField.textColor = .clear
        textField.tintColor = .clear
        textField.backgroundColor = .clear
        textField.alpha = 0.02
        textField.accessibilityLabel = "远程电脑键盘输入"
        return textField
    }

    func updateUIView(_ uiView: UITextField, context: Context) {
        context.coordinator.onText = onText
        context.coordinator.onBackspace = onBackspace
        context.coordinator.onReturn = onReturn

        if isActive, !uiView.isFirstResponder {
            DispatchQueue.main.async {
                uiView.becomeFirstResponder()
            }
        } else if !isActive, uiView.isFirstResponder {
            uiView.resignFirstResponder()
        }
    }

    final class BackspaceAwareTextField: UITextField {
        var onDeleteBackwardWhenEmpty: (() -> Void)?

        override func deleteBackward() {
            let hadText = !(text?.isEmpty ?? true) || markedTextRange != nil
            super.deleteBackward()
            if !hadText {
                onDeleteBackwardWhenEmpty?()
            }
        }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        @Binding var isActive: Bool
        var onText: (String) -> Void
        var onBackspace: () -> Void
        var onReturn: () -> Void

        init(
            isActive: Binding<Bool>,
            onText: @escaping (String) -> Void,
            onBackspace: @escaping () -> Void,
            onReturn: @escaping () -> Void
        ) {
            self._isActive = isActive
            self.onText = onText
            self.onBackspace = onBackspace
            self.onReturn = onReturn
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if isActive {
                DispatchQueue.main.async {
                    self.isActive = false
                }
            }
        }

        func textFieldDidChangeSelection(_ textField: UITextField) {
            guard textField.markedTextRange == nil,
                  let committedText = textField.text,
                  !committedText.isEmpty else {
                return
            }

            onText(committedText)
            textField.text = ""
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            onReturn()
            return false
        }
    }
}
