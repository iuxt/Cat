import SwiftUI
import UniformTypeIdentifiers

/// Snapshot the selected keys or settings before presenting the save sheet.
/// SwiftUI writes the document after the user confirms a destination.
nonisolated struct CatFileExport: FileDocument {
    static var readableContentTypes: [UTType] { [] }
    static var writableContentTypes: [UTType] { [.propertyList, .plainText, publicKeyType] }
    static var publicKeyType: UTType { UTType(filenameExtension: "asc") ?? .plainText }

    let data: Data
    let filename: String
    let type: UTType
    let success: String

    init(data: Data, filename: String, type: UTType, success: String) {
        self.data = data
        self.filename = filename
        self.type = type
        self.success = success
    }

    init(configuration: ReadConfiguration) throws {
        throw CocoaError(.fileReadUnsupportedScheme)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

extension View {
    func catFileExporter(_ export: Binding<CatFileExport?>, completion: @escaping (Result<String, Error>) -> Void) -> some View {
        let document = export.wrappedValue
        return fileExporter(isPresented: Binding(get: { export.wrappedValue != nil },
                                                set: { if !$0 { export.wrappedValue = nil } }),
                            document: document, contentTypes: [document?.type ?? .data],
                            defaultFilename: document?.filename) { result in
            if let document { completion(result.map { _ in document.success }) }
        }
    }
}
