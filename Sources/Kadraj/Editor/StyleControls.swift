import AppKit
import KadrajCore
import SwiftUI

/// Tool buttons shared by the editor and the capture overlay.
struct ToolButtons: View {
    @ObservedObject var model: EditorModel
    var tools: [EditorTool] = EditorTool.allCases

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tools, id: \.self) { tool in
                Button { model.tool = tool } label: {
                    Image(systemName: tool.symbol).frame(width: 24, height: 22).contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .background(model.tool == tool ? Color.accentColor.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .help(Text(verbatim: "\(tool.title) (\(String(tool.shortcut).uppercased()))"))
                .accessibilityLabel(Text(tool.title))
                .accessibilityAddTraits(model.tool == tool ? .isSelected : [])
            }
        }
    }
}

/// Color, width, fill and the sensitive-text finder, shared by the editor and the capture overlay.
struct StyleControls: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        HStack(spacing: 5) {
            ForEach(RGBAColor.palette, id: \.self) { color in
                let selected = model.style.color == color
                Button { model.style.color = color } label: {
                    Circle().fill(Color(cgColor: color.cgColor)).frame(width: 15, height: 15)
                        .overlay(Circle().stroke(selected ? Color.accentColor : .secondary.opacity(0.5), lineWidth: selected ? 2.5 : 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(color.name))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            ColorPicker("Custom color", selection: customColor, supportsOpacity: false)
                .labelsHidden().help("Custom color")
            Picker("Stroke width", selection: $model.style.width) {
                Text(verbatim: "S").tag(StrokeWidth.small)
                Text(verbatim: "M").tag(StrokeWidth.medium)
                Text(verbatim: "L").tag(StrokeWidth.large)
            }
            .labelsHidden().pickerStyle(.segmented).frame(width: 84).help("Stroke width")
            Toggle(isOn: $model.style.filled) { Image(systemName: "square.lefthalf.filled") }
                .toggleStyle(.button)
                .help("Fill shapes and text background").accessibilityLabel(Text("Fill shapes and text background"))
            Button { model.hideSensitiveText() } label: {
                HStack(spacing: 4) {
                    Image(systemName: "wand.and.stars")
                    if let notice = model.notice { Text(notice).font(.caption) }
                }
            }
            .disabled(model.isScanning)
            .help("Cover e-mail addresses, phone, card and account numbers. Check the result before sharing.")
            .accessibilityLabel(Text(model.notice ?? String(localized: "Hide sensitive text")))
        }
    }

    private var customColor: Binding<Color> {
        Binding(get: { Color(cgColor: model.style.color.cgColor) }, set: { color in
            guard let c = NSColor(color).usingColorSpace(.sRGB) else { return }
            model.style.color = RGBAColor(r: c.redComponent, g: c.greenComponent, b: c.blueComponent)
        })
    }
}

struct UndoButtons: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
            .disabled(!model.history.canUndo).help("Undo (⌘Z)").accessibilityLabel(Text("Undo"))
        Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
            .disabled(!model.history.canRedo).help("Redo (⇧⌘Z)").accessibilityLabel(Text("Redo"))
    }
}

private extension RGBAColor {
    var name: String {
        switch self {
        case .red: String(localized: "Red")
        case .orange: String(localized: "Orange")
        case .yellow: String(localized: "Yellow")
        case .green: String(localized: "Green")
        case .blue: String(localized: "Blue")
        case .black: String(localized: "Black")
        default: String(localized: "White")
        }
    }
}
