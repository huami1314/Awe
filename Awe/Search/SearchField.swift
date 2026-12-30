// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UIKit

/// 点击和下拉操作同一个输入框。导航栏尚未挂载时保留一次焦点请求。
@MainActor final class SearchKeyboard {
    fileprivate weak var field: UITextField?
    fileprivate var pending = false

    var isEditing: Bool { field?.isFirstResponder == true }

    func focus() {
        pending = true
        guard let field, field.window != nil else { return }
        if field.isFirstResponder || field.becomeFirstResponder() {
            pending = false
            return
        }
        // 导航栏切换布局时首次请求可能被拒绝，只在同一输入框上补试一次。
        DispatchQueue.main.async { [weak self, weak field] in
            guard let self, self.pending, let field, self.field === field, field.window != nil else { return }
            self.pending = false
            if !field.isFirstResponder { field.becomeFirstResponder() }
        }
    }

    func clear() {
        field?.unmarkText()
        field?.text = ""
        focus()
    }

    func dismissAfterSwipe() {
        // 不打断拼音等输入法还未确认的组合文字。
        guard field?.markedTextRange == nil else { return }
        dismiss()
    }

    func dismiss() {
        pending = false
        field?.resignFirstResponder()
    }
}

private struct SearchInput: UIViewRepresentable {
    @Binding var text: String
    let hint: String
    let keyboard: SearchKeyboard
    let submit: () -> Void

    final class Input: UITextField, UITextFieldDelegate {
        weak var keyboard: SearchKeyboard?
        var onChange: ((String) -> Void)?
        var submit: (() -> Void)?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let keyboard else { return }
            guard window != nil else {
                if keyboard.field === self { keyboard.field = nil }
                return
            }
            keyboard.field = self
            if keyboard.pending { keyboard.focus() }
        }

        @objc func edited() {
            guard markedTextRange == nil else { return }
            onChange?(text ?? "")
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            guard markedTextRange == nil else { return false }
            edited()
            submit?()
            return false
        }
    }

    func makeUIView(context: Context) -> Input {
        let field = Input()
        field.keyboard = keyboard
        field.delegate = field
        field.returnKeyType = .search
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.font = .preferredFont(forTextStyle: .callout)
        field.adjustsFontForContentSizeCategory = true
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.addTarget(field, action: #selector(Input.edited), for: .editingChanged)
        return field
    }

    func updateUIView(_ field: Input, context: Context) {
        field.placeholder = hint
        field.submit = submit
        field.onChange = { text = $0 }
        if field.markedTextRange == nil, field.text != text { field.text = text }
    }
}

/// 和返回键同一行的搜索框。空着点「搜索」就搜灰字那个词
struct SearchField: View {
    @Binding var text: String
    let hint: String
    let keyboard: SearchKeyboard
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            SearchInput(text: $text, hint: hint, keyboard: keyboard, submit: submit)
                .frame(maxWidth: .infinity, minHeight: 44)
            if !text.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") { keyboard.clear(); text = "" }
                    .labelStyle(.iconOnly).foregroundStyle(.tertiary).buttonStyle(.plain)
                    .frame(width: 28, height: 44).contentShape(.rect)
            }
            Divider().frame(height: 16)
            Button("搜索", action: submit).fontWeight(.medium).buttonStyle(.plain).frame(minHeight: 44).contentShape(.rect)
        }
        .font(.callout)
        .padding(.leading, 14).padding(.trailing, 16)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}
