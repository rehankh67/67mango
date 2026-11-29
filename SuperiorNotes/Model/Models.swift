import Foundation
import CoreGraphics

/// Page geometry, in "document units" (96 per inch, US Letter width).
enum DocGeometry {
    static let width: CGFloat = 816
    static let letterHeight: CGFloat = 1056
    static let gap: CGFloat = 36
}

struct PageInfo: Codable, Hashable, Identifiable {
    var id: UUID = UUID()
    var paper: PaperKind? = nil
    var pdfIndex: Int? = nil
    var height: CGFloat = DocGeometry.letterHeight

    init(paper: PaperKind? = nil, pdfIndex: Int? = nil, height: CGFloat = DocGeometry.letterHeight) {
        self.paper = paper; self.pdfIndex = pdfIndex; self.height = height
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        paper = try c.decodeIfPresent(PaperKind.self, forKey: .paper)
        pdfIndex = try c.decodeIfPresent(Int.self, forKey: .pdfIndex)
        height = try c.decodeIfPresent(CGFloat.self, forKey: .height) ?? DocGeometry.letterHeight
    }
}

struct PageFrame: Hashable {
    let index: Int
    let rect: CGRect
    let info: PageInfo
}

struct TutorMark: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var number: Int
    var page: Int
    var rect: CGRect
    var kind: String
    var shape: String
    var title: String
    var explain: String
    var hint: String
    var fix: String
    var done: Bool = false
}

struct TutorMessage: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var role: String
    var text: String
    var markIDs: [UUID] = []
}

struct NoteComment: Codable, Identifiable, Hashable {
    var id: UUID = UUID()
    var point: CGPoint
    var text: String = ""
    var ink: Data? = nil
    var color: String = "purple"
    var created: Date = Date()
}

struct NotebookMeta: Codable {
    var id: UUID = UUID()
    var paper: PaperKind = .engineering
    var pages: [PageInfo] = [PageInfo()]
    var created: Date = Date()
    var modified: Date = Date()
    var tutorMarks: [TutorMark] = []
    var tutorChat: [TutorMessage] = []
    var comments: [NoteComment] = []

    init(paper: PaperKind, pages: [PageInfo]) { self.paper = paper; self.pages = pages }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        paper = try c.decodeIfPresent(PaperKind.self, forKey: .paper) ?? .engineering
        pages = try c.decodeIfPresent([PageInfo].self, forKey: .pages) ?? [PageInfo()]
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date()
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? Date()
        tutorMarks = try c.decodeIfPresent([TutorMark].self, forKey: .tutorMarks) ?? []
        tutorChat = try c.decodeIfPresent([TutorMessage].self, forKey: .tutorChat) ?? []
        comments = try c.decodeIfPresent([NoteComment].self, forKey: .comments) ?? []
    }
}

struct FolderMeta: Codable, Equatable {
    var color: String = "blue"
    var symbol: String? = nil
    var isGroup: Bool = false
    var paper: PaperKind? = nil

    init(color: String = "blue", symbol: String? = nil, isGroup: Bool = false, paper: PaperKind? = nil) {
        self.color = color; self.symbol = symbol; self.isGroup = isGroup; self.paper = paper
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        color = try c.decodeIfPresent(String.self, forKey: .color) ?? "blue"
        symbol = try c.decodeIfPresent(String.self, forKey: .symbol)
        isGroup = try c.decodeIfPresent(Bool.self, forKey: .isGroup) ?? false
        paper = try c.decodeIfPresent(PaperKind.self, forKey: .paper)
    }
}

struct LinkItem: Codable {
    var url: String
    var note: String?
}

struct OCRLine: Codable, Hashable {
    var text: String
    var rect: CGRect
}

struct PageOCR: Codable {
    var signature: String
    var lines: [OCRLine]
}

enum ItemKind: Hashable {
    case folder, group, notebook, link, loosePDF
}

struct LibraryItem: Identifiable, Hashable {
    let url: URL
    var kind: ItemKind
    var name: String
    var modified: Date
    var folderMeta: FolderMeta?
    var childCount: Int = 0
    var id: URL { url }
}

extension JSONEncoder {
    static var sn: JSONEncoder { let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]; e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var sn: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
