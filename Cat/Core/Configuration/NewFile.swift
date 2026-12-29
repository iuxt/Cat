import Foundation

struct NewFile: @MainActor RCBase {
    static func == (lhs: NewFile, rhs: NewFile) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    var ext: String
    var name: String
    var enabled = true
    var idx: Int
    var icon: String
    var id: String
    var openApp: URL?
    var template: URL?

    init(ext: String, name: String, enabled: Bool = true, idx: Int, icon: String = "document", id: String = UUID().uuidString) {
        self.ext = ext
        self.name = name
        self.enabled = enabled
        self.idx = idx
        self.icon = icon
        self.id = id
    }
}

extension NewFile {
    /// Declaration order defines the initial and reset menu order. IDs stay stable
    /// across releases so saved configurations and custom labels keep working.
    private enum BuiltIn: Int, CaseIterable {
        case txt, md, json, docx, pptx, xlsx, pages, key, numbers

        var file: NewFile {
            switch self {
            case .txt: NewFile(ext: ".txt", name: "TXT", idx: rawValue, icon: "doc.text", id: "txt")
            case .md: NewFile(ext: ".md", name: "Markdown", idx: rawValue, icon: "doc.richtext", id: "md")
            case .json: NewFile(ext: ".json", name: "JSON", enabled: false, idx: rawValue, icon: "curlybraces", id: "json")
            case .docx: NewFile(ext: ".docx", name: "DOCX", idx: rawValue, icon: "doc.richtext.fill", id: "docx")
            case .pptx: NewFile(ext: ".pptx", name: "PPTX", idx: rawValue, icon: "rectangle.on.rectangle.fill", id: "pptx")
            case .xlsx: NewFile(ext: ".xlsx", name: "XLSX", idx: rawValue, icon: "tablecells", id: "xlsx")
            case .pages: NewFile(ext: ".pages", name: "Pages", idx: rawValue, icon: "doc.richtext", id: "pages")
            case .key: NewFile(ext: ".key", name: "Keynote", idx: rawValue, icon: "rectangle.on.rectangle", id: "key")
            case .numbers: NewFile(ext: ".numbers", name: "Numbers", idx: rawValue, icon: "tablecells", id: "numbers")
            }
        }
    }

    static let all = BuiltIn.allCases.map { $0.file }
    static let txt = BuiltIn.txt.file
    static let md = BuiltIn.md.file
    static let json = BuiltIn.json.file
    static let docx = BuiltIn.docx.file
    static let pptx = BuiltIn.pptx.file
    static let xlsx = BuiltIn.xlsx.file
    static let pages = BuiltIn.pages.file
    static let key = BuiltIn.key.file
    static let numbers = BuiltIn.numbers.file

    /// Only translate built-in names the user has kept unchanged.
    var displayName: String {
        guard let original = Self.all.first(where: { $0.id == id }), name == original.name else { return name }
        return AppLocalization.localized(original.name)
    }
}
