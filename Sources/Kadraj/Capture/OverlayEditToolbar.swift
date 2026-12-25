import KadrajCore
import SwiftUI

/// Tools and actions under a fresh selection: annotate in place, then copy, save, pin,
/// read text / QR, open the big editor — or just press Return.
struct OverlayEditToolbar: View {
    @ObservedObject var model: EditorModel
    var onAction: (OverlayAction) -> Void
    var onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ToolButtons(model: model, tools: EditorTool.allCases.filter { $0 != .crop })
                Divider().frame(height: 18)
                UndoButtons(model: model).buttonStyle(.borderless)
            }
            StyleControls(model: model).controlSize(.small)
            HStack(spacing: 6) {
                action(String(localized: "Text"), "text.viewfinder", .ocr, help: String(localized: "Recognize and copy text"))
                action("QR", "qrcode.viewfinder", .qr, help: String(localized: "Read QR code"))
                action(String(localized: "Pin"), "pin", .pin, help: String(localized: "Pin to screen"))
                action(String(localized: "Editor"), "macwindow", .editor, help: String(localized: "Open in the full editor"))
                Spacer(minLength: 12)
                Button { onCancel() } label: { Image(systemName: "xmark") }.help("Cancel (Esc)").accessibilityLabel(Text("Cancel"))
                action(String(localized: "Save"), "square.and.arrow.down", .save, help: String(localized: "Save to folder (⌘S)"))
                action(String(localized: "Copy"), "doc.on.doc", .copy, help: String(localized: "Copy to clipboard (⌘C)"))
                Button { onAction(.done) } label: { Label("Done", systemImage: "checkmark") }
                    .buttonStyle(.borderedProminent).help("Save / copy as set in Settings (Return)")
            }
            .controlSize(.small)
        }
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.15), lineWidth: 1))
    }

    private func action(_ title: String, _ symbol: String, _ value: OverlayAction, help: String) -> some View {
        Button { onAction(value) } label: {
            HStack(spacing: 4) {
                Label(title, systemImage: symbol)
                if let key = value.key {
                    Text(verbatim: String(key).uppercased())
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.secondary.opacity(0.2), in: RoundedRectangle(cornerRadius: 3))
                }
            }
        }
        .help(value.key.map { "\(help) (\(String($0).uppercased()))" } ?? help)
    }
}
