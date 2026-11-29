import QuickLook
import SwiftUI
import UIKit

/// A file of the host that was brought to this device to be looked at.
struct LocalDocument: Identifiable {
    let id = UUID()
    let name: String
    let url: URL
}

/// The files iOS shows as what they are (a PDF as pages, a Word document as a document, a
/// photo as a photo) instead of as text or bytes.
enum Documents {
    private static let endings: Set<String> = [
        "pdf", "doc", "docx", "ppt", "pptx", "xls", "rtf", "pages", "numbers", "key",
        "png", "jpg", "jpeg", "gif", "heic", "heif", "bmp", "tif", "tiff", "webp",
        "mp3", "m4a", "wav", "mp4", "m4v", "mov",
    ]

    /// A tap on this file opens it as a document.
    static func shows(_ name: String) -> Bool {
        return endings.contains((name as NSString).pathExtension.lowercased())
    }

    /// A one-page PDF for the pictures of a test run.
    static func sample() -> LocalDocument {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("packing-list.pdf")
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 26)]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14)]
            ("Packing list 100234" as NSString).draw(at: CGPoint(x: 56, y: 60), withAttributes: title)
            for line in 0..<12 {
                let text = "ITEM-\(line * 37 % 900 + 100)    \(line % 6 + 1) cases    Sample item \(line + 1)" as NSString
                text.draw(at: CGPoint(x: 56, y: 120 + CGFloat(line) * 26), withAttributes: body)
            }
        }
        try? data.write(to: url, options: .atomic)
        return LocalDocument(name: "packing-list.pdf", url: url)
    }
}

/// A document, full screen: Quick Look of iOS draws it, so it can be scrolled, enlarged and
/// searched the way the Files app shows it. The share key hands it to another app or saves it.
struct DocumentViewer: View {
    let document: LocalDocument
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            QuickLookPage(url: document.url)
                .ignoresSafeArea(edges: .bottom)
                .background(AppColors.page.ignoresSafeArea())
                .navigationTitle(Text(verbatim: document.name))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done") { dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: document.url) {
                            Image(systemName: "square.and.arrow.up")
                        }
                        .accessibilityLabel("Share or save")
                    }
                }
        }
    }
}

/// Quick Look as a view.
private struct QuickLookPage: UIViewControllerRepresentable {
    let url: URL

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            return 1
        }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            return url as NSURL
        }
    }

    func makeCoordinator() -> Coordinator {
        return Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}
}
