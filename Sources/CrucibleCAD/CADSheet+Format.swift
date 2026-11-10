import Foundation

extension CADSheet {
    /// The kinds of file a sheet is written as; the raw value is the ending of the file.
    public enum Format: String, CaseIterable, Sendable {
        case pdf, svg, dxf
    }

    /// The sheet as the bytes of a file of `format`.
    public func data(as format: Format) throws -> Data {
        switch format {
        case .pdf: try pdf()
        case .svg: Data(svg().utf8)
        case .dxf: Data(dxf().utf8)
        }
    }
}
