import AppKit
import CrucibleCAD
import CrucibleCore
import SwiftUI
import UniformTypeIdentifiers

/// The flat pattern of a sheet-metal part: the k of its bends, the blank as a picture of its sheet, and a menu that writes the
/// sheet as PDF, SVG or DXF.
struct FlatView: View {
    let model: FlatModel
    let part: ComponentID

    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Коэффициент k")
                TextField("k", value: Binding(get: { model.k(of: part) }, set: { model.setK($0, of: part) }), format: .number)
                    .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(maxWidth: 64)
                    .help("Где лежит нейтральная линия изгиба: от 0 до 1 толщины от внутренней стороны. 0,44, если не знаете k своего пресса")
            }
            HStack {
                Button("Развернуть", systemImage: "square.dashed") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? "Заготовка под раскрой, отверстия и линии изгиба" : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .laid(let pattern, let sheet)?:
            if let picture = model.picture(of: part) {
                Image(decorative: picture, scale: 1)
                    .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay(Rectangle().strokeBorder(.separator))
                    .accessibilityLabel("Развёртка, масштаб \(sheet.scale.label)")
            }
            Text(FlatModel.summary(of: pattern, scale: sheet.scale.label)).font(.caption).foregroundStyle(.secondary)
            HStack {
                Menu("Сохранить", systemImage: "square.and.arrow.up") {
                    ForEach(CADSheet.Format.allCases, id: \.self) { format in
                        Button("\(format.rawValue.uppercased())…") { save(format) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize()
                .help("Лист в PDF, SVG или DXF; в DXF контур реза и линии изгиба на разных слоях, VISIBLE и BEND")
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
