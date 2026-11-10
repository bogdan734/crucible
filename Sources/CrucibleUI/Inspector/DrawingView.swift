import AppKit
import CrucibleCAD
import CrucibleCore
import SwiftUI
import UniformTypeIdentifiers

/// The drawing of a CAD part: the sides to draw, the sheet as a picture, and a menu that writes it as PDF, SVG or DXF.
struct DrawingView: View {
    let model: DrawingModel
    let part: ComponentID

    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            sides
            HStack {
                Button("Начертить", systemImage: "pencil.and.ruler") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? "Проекция точного тела детали, размеры, рамка и основная надпись" : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
    }

    private var sides: some View {
        let drawn = model.sides(of: part)
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 112), alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(CADDrawing.Side.allCases, id: \.self) { side in
                Toggle(
                    DrawingModel.title(of: side),
                    isOn: Binding(get: { drawn.contains(side) }, set: { _ in model.toggle(side, of: part) })
                )
                .toggleStyle(.checkbox)
            }
        }
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .drawn(let sheet)?:
            if let picture = model.picture(of: part) {
                Image(decorative: picture, scale: 1)
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay(Rectangle().strokeBorder(.separator))
                    .accessibilityLabel("Чертёж, масштаб \(sheet.scale.label)")
            }
            Text("Масштаб \(sheet.scale.label). Размеры, мм: \(sheet.dimensions.joined(separator: ", "))")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Menu("Сохранить", systemImage: "square.and.arrow.up") {
                    ForEach(CADSheet.Format.allCases, id: \.self) { format in
                        Button("\(format.rawValue.uppercased())…") { save(format) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Лист в PDF, SVG или DXF; DXF открывают все CAD-программы и станки с ЧПУ")
            }
            if let saveError { Text(saveError).font(.caption).foregroundStyle(.red) }
        case .refused(let message)?:
            Text(message).font(.caption).foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    private func save(_ format: CADSheet.Format) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = UTType(filenameExtension: format.rawValue).map { [$0] } ?? []
        panel.nameFieldStringValue = model.fileName(of: part, as: format)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        saveError = model.save(part, as: format, to: url)
    }
}
