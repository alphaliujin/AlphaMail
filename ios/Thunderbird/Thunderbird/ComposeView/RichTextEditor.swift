// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import SwiftUI
import UIKit

/// Applies formatting commands to the editor's selected text.
@MainActor
final class RichTextController {
    weak var textView: UITextView?

    func toggleBold() {
        textView?.toggleBoldface(nil)
    }

    func toggleItalic() {
        textView?.toggleItalics(nil)
    }

    func toggleUnderline() {
        textView?.toggleUnderline(nil)
    }
}

/// An HTML-backed text editor for message bodies.
struct RichTextEditor: UIViewRepresentable {
    @Binding var html: String
    @Binding var plainText: String
    let controller: RichTextController

    func makeUIView(context: Context) -> UITextView {
        let textView: UITextView = UITextView()
        textView.delegate = context.coordinator
        textView.isEditable = true
        textView.isScrollEnabled = true
        textView.allowsEditingTextAttributes = true
        textView.font = .preferredFont(forTextStyle: .body)
        textView.textContainerInset = UIEdgeInsets(top: 12, left: 8, bottom: 12, right: 8)
        textView.attributedText = RichTextHTML.attributedString(fromHTML: html) ?? NSAttributedString(string: plainText)
        context.coordinator.lastHTML = html
        controller.textView = textView
        return textView
    }

    func updateUIView(_ textView: UITextView, context: Context) {
        controller.textView = textView
        guard html != context.coordinator.lastHTML,
            let attributed: NSAttributedString = RichTextHTML.attributedString(fromHTML: html)
        else {
            return
        }
        textView.attributedText = attributed
        context.coordinator.lastHTML = html
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextEditor
        var lastHTML: String

        init(_ parent: RichTextEditor) {
            self.parent = parent
            self.lastHTML = parent.html
        }

        func textViewDidChange(_ textView: UITextView) {
            let html: String = RichTextHTML.html(from: textView.attributedText)
            lastHTML = html
            parent.html = html
            parent.plainText = textView.attributedText.string
        }
    }
}
