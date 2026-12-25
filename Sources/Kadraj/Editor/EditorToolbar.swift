import KadrajCore
import SwiftUI

struct EditorToolbar: View {
    @ObservedObject var model: EditorModel
    var onCopy: () -> Void
    var onSave: () -> Void
    var onSaveProject: () -> Void
    var onPin: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                ToolButtons(model: model)
                Divider().frame(height: 20)
                UndoButtons(model: model)
                Spacer(minLength: 8)
                Button("Pin", action: onPin).help("Pin to screen")
                Button("Copy", action: onCopy).help("Copy (⌘C)")
                Button("Save", action: onSave).help("Save (⌘S)") // no default-button: Return must not overwrite the file
            }
            HStack(spacing: 10) {
                StyleControls(model: model)
                Spacer(minLength: 8)
                Menu("Background") {
                    Button("None") { model.setBackdrop(nil) }
                    ForEach(Array(Backdrop.presets.enumerated()), id: \.offset) { index, backdrop in
                        Button(String(localized: "Background \(index + 1)")) { model.setBackdrop(backdrop) }
                    }
                }
                .fixedSize().help("Add a gradient, padding and a shadow around the image")
                Button("Save Project…", action: onSaveProject)
                    .help("Keeps the annotations editable. The file also contains the original image, including anything you covered.")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
