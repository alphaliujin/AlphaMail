// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at http://mozilla.org/MPL/2.0/

import Account
import Foundation
import MIME
import QuickLook
import SwiftUI

/// The filename and size shown for one attachment.
struct AttachmentInfo {
    let attachment: EmailAttachment

    init(_ attachment: EmailAttachment) {
        self.attachment = attachment
    }

    var filename: String {
        guard let filename: String = attachment.contentDisposition.file?.filename, !filename.isEmpty else {
            return "attachment"
        }
        let name: String = (filename as NSString).lastPathComponent
        return name.isEmpty || name == "." || name == ".." ? "attachment" : name
    }

    var sizeText: String {
        ByteCountFormatter.string(fromByteCount: Int64(attachment.data.count), countStyle: .file)
    }

    /// Whether the part is an attachment rather than inline content already shown in the body.
    var isAttachment: Bool {
        if case .attachment = attachment.contentDisposition { true } else { false }
    }

    var systemImage: String {
        switch attachment.contentType {
        case .image:
            "photo"
        case .text:
            "doc.text"
        case .application("pdf"):
            "doc.richtext"
        default:
            "paperclip"
        }
    }
}

/// A row for one attachment: its type icon, file name and size. Tapping it writes the attachment to a temporary file
/// and opens a QuickLook preview, which also offers sharing.
struct AttachmentRowView: View {
    let attachment: EmailAttachment
    @State private var previewURL: URL?
    @State private var temporaryDirectory: URL?

    private var info: AttachmentInfo { AttachmentInfo(attachment) }

    var body: some View {
        HStack {
            Image(systemName: info.systemImage)
                .frame(width: 28)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading) {
                Text(info.filename)
                    .lineLimit(1)
                Text(info.sizeText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
        .onTapGesture {
            previewURL = writeTemporaryFile()
        }
        .quickLookPreview($previewURL)
        .onChange(of: previewURL) {
            if previewURL == nil {
                removeTemporaryFiles()
            }
        }
        .onDisappear {
            removeTemporaryFiles()
        }
    }

    private func writeTemporaryFile() -> URL? {
        removeTemporaryFiles()
        let directory: URL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url: URL = directory.appendingPathComponent(info.filename)
            try attachment.data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            temporaryDirectory = directory
            return url
        } catch {
            return nil
        }
    }

    private func removeTemporaryFiles() {
        guard let temporaryDirectory else { return }
        try? FileManager.default.removeItem(at: temporaryDirectory)
        self.temporaryDirectory = nil
        previewURL = nil
    }
}
