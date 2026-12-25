import AppKit
import NatureAtlasCore
import SwiftUI

/// What a MyEBirdData download holds, said before it is imported.
struct DownloadSummary: Equatable {
    let checklists: Int
    let species: Int
    let first: String?
    let last: String?
    /// Lines that cannot be read: such a file is checked in 整理 rather than written at once.
    let problems: Int

    init(_ file: ObservationImportFile) {
        checklists = Set(file.rows.compactMap { $0.checklist?.submissionID }).count
        species = Set(file.rows.compactMap { $0.observation?.originalScientificName }.compactMap(Self.species)).count
        let days = file.rows.compactMap { $0.observation?.observedOn }
        first = days.min(); last = days.max()
        problems = file.rows.filter { $0.issue != nil }.count
    }
    /// A species' two words; a subspecies counts as its species, and "sp.", slashes and hybrids as none.
    static func species(_ name: String) -> String? {
        let words = name.split(separator: " ")
        guard words.count >= 2, !name.contains("/"), !name.contains("("), !words.contains(where: { $0 == "x" || $0 == "×" || $0.hasPrefix("sp.") }) else { return nil }
        return words.prefix(2).joined(separator: " ").lowercased()
    }
    var title: String { L("\(checklists.grouped) 次出行 · \(species.grouped) 种") }
    /// "2017年1月 – 2026年12月"
    var span: String {
        guard let first, let last else { return "" }
        let from = Self.month(first), to = Self.month(last)
        return from == to ? from : from + " – " + to
    }
    private static func month(_ day: String) -> String { L("\(day.prefix(4))年\(Int(day.dropFirst(5).prefix(2)) ?? 0)月") }
}

/// The setup assistant of a library nobody has been named in: the language, the members with their photo folders, how the
/// app looks, and the first eBird download. Nothing is written to the library or to disk before the last step ends.
@MainActor final class SetupModel: ObservableObject {
    enum Step: Int, CaseIterable { case welcome, members, display, ebird }
    struct Member: Identifiable {
        /// Becomes the person's own ID, so the avatar keeps the colour it has here.
        let id: UUID
        init(id: UUID = UUID()) { self.id = id }
        var name = ""
        /// Typed by the person; until then (or when emptied again) the code follows the name.
        var code: String?
        var avatar: (data: Data, crop: PersonAvatarCrop)?
        var picture: NSImage?
        /// Chosen folders; none means the standard place, which follows the name.
        var originals: URL?
        var works: URL?
        var file: ObservationImportFile?
        var summary: DownloadSummary?
        var reading = false
        var fileProblem: String?
        /// Set once written, so going on after a failure does not name the same person twice.
        var person: Person?
        var imported = false

        var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
        func folder(_ kind: MemberFolders.Kind) -> URL { (kind == .originals ? originals : works) ?? MemberFolders.standard(kind, name: trimmed) }
        /// The standard place chosen by hand is the standard place, and goes on following the name.
        mutating func setFolder(_ kind: MemberFolders.Kind, _ url: URL?) {
            let own = url.flatMap { !trimmed.isEmpty && $0.standardizedFileURL.path == MemberFolders.standard(kind, name: trimmed).standardizedFileURL.path ? nil : $0 }
            if kind == .originals { originals = own } else { works = own }
        }
    }
    @Published var step = Step.welcome
    /// Which way the pages last went, for how they slide.
    @Published private(set) var forward = true
    @Published var members: [Member]
    /// What is missing for a member, beside their name.
    @Published var problem: Problem?
    struct Problem: Equatable { let member: UUID; let text: String; var isCode = false }
    @Published var working = false
    @Published var progress: ObservationImportProgress?
    @Published var failure: String?

    /// Nobody is named beforehand: the Mac's account name is often not how a person writes their name.
    init() { members = [Member()] }

    var hasDownload: Bool { members.contains { $0.file != nil } }
    /// Everyone is written, only an import is left to try again.
    var membersSaved: Bool { members.allSatisfy { $0.person != nil } }

    /// Everyone's code: the typed ones as they are, the rest from their names and different from all others.
    static func codes(of members: [Member]) -> [UUID: String] {
        var codes: [UUID: String] = [:]
        for member in members { if let code = member.code, !code.isEmpty { codes[member.id] = code } }
        for member in members where codes[member.id] == nil && !member.trimmed.isEmpty { codes[member.id] = PersonCode.suggested(for: member.trimmed, taken: codes.values) }
        return codes
    }
    var codes: [UUID: String] { Self.codes(of: members) }

    func add() { members.append(Member(id: Self.distinctID(from: members.map(\.id)))); problem = nil }
    /// An ID whose colour is well apart from those already here: by chance two members could look alike. With many members
    /// there is no such colour any more, and it is the one furthest from the others.
    static func distinctID(from others: [UUID]) -> UUID {
        var best = (id: UUID(), apart: -1)
        for _ in 0..<200 {
            let id = UUID(), hue = PersonAvatarView.hue(id)
            let apart = others.map { let apart = abs(PersonAvatarView.hue($0) - hue); return min(apart, 360 - apart) }.min() ?? 180
            if apart >= 60 { return id }
            if apart > best.apart { best = (id, apart) }
        }
        return best.id
    }
    func remove(_ id: UUID) { members.removeAll { $0.id == id }; problem = nil }
    func update(_ id: UUID, _ change: (inout Member) -> Void) {
        guard let index = members.firstIndex(where: { $0.id == id }) else { return }
        change(&members[index])
    }

    /// The first thing to put right: a name missing or used twice (both would have one folder), or one folder for both kinds
    /// of photos, whose originals would then come in as works.
    static func problem(in members: [Member]) -> Problem? {
        var names = Set<String>(), used = Set<String>()
        let codes = codes(of: members)
        for member in members {
            let name = MemberFolders.folderName(member.trimmed)
            if name.isEmpty { return Problem(member: member.id, text: L("请填写名字")) }
            if !names.insert(name.lowercased()).inserted { return Problem(member: member.id, text: L("名字重复")) }
            if let code = codes[member.id], !used.insert(code).inserted { return Problem(member: member.id, text: L("代码重复"), isCode: true) }
            if member.folder(.originals).standardizedFileURL == member.folder(.works).standardizedFileURL { return Problem(member: member.id, text: L("两个文件夹相同")) }
        }
        return nil
    }
    func advance() {
        failure = nil
        if step == .members { problem = Self.problem(in: members); if problem != nil { return } }
        if let next = Step(rawValue: step.rawValue + 1) { forward = true; step = next }
    }
    func back() { failure = nil; problem = nil; if let previous = Step(rawValue: step.rawValue - 1) { forward = false; step = previous } }

    func read(_ url: URL, for id: UUID) async {
        update(id) { $0.reading = true; $0.fileProblem = nil }
        let result = await Task.detached(priority: .userInitiated) { Result { try ObservationCSVImporter.read(url) } }.value
        update(id) { member in
            member.reading = false
            switch result {
            case .failure(let error): member.fileProblem = error.localizedDescription
            case .success(let file):
                let summary = DownloadSummary(file)
                if let text = Self.refusal(file, summary) { member.fileProblem = text } else { member.file = file; member.summary = summary }
            }
        }
    }
    /// Why a file cannot be taken as it is here.
    static func refusal(_ file: ObservationImportFile, _ summary: DownloadSummary) -> String? {
        if file.format == .ebirdLifeList { return L("此文件是物种汇总，请选择 MyEBirdData") }
        if file.format != .ebirdMyData { return L("请选择从 eBird 下载的 MyEBirdData") }
        if summary.problems > 0 { return L("有 \(summary.problems) 行无法读取，请完成设置后在“整理”中导入") }
        if summary.checklists == 0 { return L("文件中没有清单") }
        return nil
    }

    /// Writes everything: the folders, then the members, then (unless left for later) their downloads.
    func finish(_ app: AppModel, importing: Bool) async {
        guard !working, let library = app.snapshot?.manifest.libraryID else { return }
        working = true; failure = nil
        defer { working = false; progress = nil }
        do {
            let store = try await app.workspace.library()
            for member in members where member.person == nil {
                for kind in MemberFolders.Kind.allCases { try FileManager.default.createDirectory(at: member.folder(kind), withIntermediateDirectories: true) }
            }
            let codes = codes
            for index in members.indices where members[index].person == nil {
                let member = members[index], code = codes[member.id] ?? PersonCode.suggested(for: member.trimmed, taken: codes.values)
                let person = try await store.savePerson(PersonInput(displayName: member.trimmed, photographerCode: code), newID: member.id)
                members[index].person = person
                if let avatar = member.avatar { try await store.setPersonAvatar(personID: person.id, imageData: avatar.data, crop: avatar.crop) }
                app.setPhotoFolders(person.id, library: library, originals: member.folder(.originals), works: member.folder(.works))
            }
            FirstSteps.begin(library)
            if importing {
                for index in members.indices where !members[index].imported {
                    guard let file = members[index].file, let person = members[index].person else { continue }
                    _ = try await app.importFirstDownload(file, for: person) { [weak self] value in
                        Task { @MainActor [weak self] in if self?.working == true { self?.progress = value } }
                    }
                    members[index].imported = true
                }
            }
            await app.endSetup(first: members.first?.person?.id)
        } catch { failure = app.describe(error) }
    }
}
