import NatureAtlasCore
import SwiftUI

/// 拍摄时间, on the page where a card is checked before it is copied: each camera's photos and the time they span. A clock that
/// was wrong is put right here for all of them at once (2026-12-25, with the person): it is one camera's, and what is made
/// from the photos later has the right time from the start.
struct CaptureClocks: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject private var copy = PhotoCopyStatus.shared
    let cameras: [CameraTimes]
    @State private var editing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L("拍摄时间")).font(AtlasStyle.Scale.body.weight(.semibold)).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(cameras) { camera in
                    if camera.id != cameras.first?.id { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1).padding(.horizontal, 12) }
                    row(camera)
                }
            }
            .background(AtlasStyle.Palette.card, in: .rect(cornerRadius: AtlasStyle.Radius.card))
        }
        .padding(.top, AtlasStyle.Spacing.small)
        .accessibilityElement(children: .contain).accessibilityIdentifier("photoCopy.clocks")
    }

    private func row(_ camera: CameraTimes) -> some View {
        HStack(spacing: AtlasStyle.Spacing.small) {
            CameraClockLabel(camera: camera, name: model.cameraName(camera))
            Spacer(minLength: 8)
            if camera.shift != 0 { Button(L("恢复")) { Task { await model.correctPendingClock(camera.id, by: 0) } }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("photoCopy.clock.restore") }
            Button(L("修正…")) { editing = editing == camera.id ? nil : camera.id }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("photoCopy.clock.correct")
                .atlasFloatingMenu(isPresented: Binding(get: { editing == camera.id }, set: { if !$0, editing == camera.id { editing = nil } }), width: CameraClockEditor.width) {
                    CameraClockEditor(camera: camera, close: { editing = nil }) { seconds in
                        editing = nil; Task { await model.correctPendingClock(camera.id, by: seconds) }
                    }
                }
        }
        .padding(.horizontal, 12).padding(.vertical, 9).disabled(copy.replans)
    }

    /// "2026年10月4日 06:05 – 10月5日 11:40", "2026年10月4日 07:18 – 10:02".
    static func span(_ start: String, _ end: String) -> String {
        let first = OutingText.full(String(start.prefix(10))) + " " + clock(start)
        guard start.prefix(16) != end.prefix(16) else { return first }
        if start.prefix(10) == end.prefix(10) { return first + " – " + clock(end) }
        return first + " – " + (start.prefix(4) == end.prefix(4) ? PhotoTimeline.shortDayTitle(String(end.prefix(10))) : OutingText.full(String(end.prefix(10)))) + " " + clock(end)
    }
    /// "10:46–13:33", where the day is known.
    static func hours(_ camera: CameraTimes) -> String { clock(camera.start) == clock(camera.end) ? clock(camera.start) : clock(camera.start) + "–" + clock(camera.end) }
    static func clock(_ time: String) -> String { String(time.dropFirst(11).prefix(5)) }
    /// "已延后 1 小时", "已提前 1 天 2 小时 30 分".
    static func moved(_ seconds: Int) -> String { seconds > 0 ? L("已延后 \(amount(seconds))") : L("已提前 \(amount(seconds))") }
    static func amount(_ seconds: Int) -> String {
        let all = abs(seconds), days = all / 86_400, hours = all / 3600 % 24, minutes = all / 60 % 60, rest = all % 60
        return [days > 0 ? L("\(days) 天") : nil, hours > 0 ? L("\(hours) 小时") : nil, minutes > 0 ? L("\(minutes) 分") : nil, rest > 0 ? L("\(rest) 秒") : nil].compactMap { $0 }.joined(separator: " ")
    }
}

/// A camera, how many photos it took and when, and by how much they are moved.
private struct CameraClockLabel: View {
    let camera: CameraTimes
    let name: String
    /// Left out where the page is of one day.
    var showsDay = true
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name + " · " + L("\(camera.count) 张")).font(AtlasStyle.Scale.body).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 0) {
                Text(showsDay || camera.start.prefix(10) != camera.end.prefix(10) ? CaptureClocks.span(camera.start, camera.end) : CaptureClocks.hours(camera)).foregroundStyle(AtlasStyle.Palette.soft)
                if camera.shift != 0 { Text(" · " + (camera.shift.map(CaptureClocks.moved) ?? L("部分已修正"))).foregroundStyle(AtlasStyle.Palette.blue) }
            }
            .font(AtlasStyle.Scale.supporting).monospacedDigit().lineLimit(1)
        }
    }
}

/// In a floating menu: the clock of the one camera there is, or first which camera.
struct CameraClockChooser: View {
    let cameras: [CameraTimes]
    let model: AppModel
    let close: () -> Void
    let save: (CameraTimes, Int) -> Void
    @State private var chosen: String?
    var body: some View {
        if let camera = cameras.count == 1 ? cameras[0] : cameras.first(where: { $0.id == chosen }) {
            CameraClockEditor(camera: camera, restores: true, close: cameras.count == 1 ? close : { chosen = nil }) { save(camera, $0) }.environmentObject(model)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("拍摄时间")).font(AtlasStyle.Scale.body.weight(.semibold)).accessibilityAddTraits(.isHeader).padding(.bottom, 4)
                ForEach(cameras) { camera in
                    if camera.id != cameras.first?.id { Rectangle().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 1) }
                    HStack(spacing: AtlasStyle.Spacing.small) {
                        CameraClockLabel(camera: camera, name: model.cameraName(camera), showsDay: false)
                        Spacer(minLength: 8)
                        Button(L("修正…")) { chosen = camera.id }.buttonStyle(SettingsButtonStyle()).accessibilityIdentifier("clocks.camera.correct")
                    }
                    .padding(.vertical, 9)
                }
            }
            .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 5).foregroundStyle(AtlasStyle.Palette.ink)
        }
    }
}

/// When the first of a camera's photos was really taken; the others are moved by as much.
struct CameraClockEditor: View {
    /// Of the floating menu it is in: three buttons in English beside each other.
    static let width: CGFloat = 330
    let camera: CameraTimes
    /// What would bring them to the outing's checklist, from what the camera recorded: filled in, and said so.
    var suggested: Int? = nil
    /// Whether the time the camera recorded can be taken back here.
    var restores = false
    let close: () -> Void
    let save: (Int) -> Void
    @State private var day: String
    @State private var time: String
    @FocusState private var typing: Bool

    init(camera: CameraTimes, suggested: Int? = nil, restores: Bool = false, close: @escaping () -> Void, save: @escaping (Int) -> Void) {
        self.camera = camera; self.suggested = suggested; self.restores = restores; self.close = close; self.save = save
        let now = (suggested ?? camera.shift).flatMap { CaptureClock.moved(camera.firstTime, by: $0) } ?? camera.firstTime
        _day = State(initialValue: String(now.prefix(10))); _time = State(initialValue: CaptureClocks.clock(now))
    }
    /// Minutes are what is typed: the camera's seconds stay.
    private var shift: Int? {
        guard var clock = PhotoEditDraft.clock(time), let camera = CaptureClock.seconds(camera.firstTime) else { return nil }
        if time.filter({ $0 == ":" || $0 == "：" }).count < 2, time.count < 6 { clock = String(clock.prefix(6)) + self.camera.firstTime.suffix(2) }
        return CaptureClock.seconds(day + "T" + clock).map { $0 - camera }
    }
    private var note: String {
        guard let shift else { return L("时间写作 16:01 或 16:01:27") }
        guard shift != 0 else { return L("与相机记录一致") }
        let amount = CaptureClocks.amount(shift)
        if shift == suggested { return shift > 0 ? L("\(camera.count) 张均延后 \(amount)，与清单时间一致") : L("\(camera.count) 张均提前 \(amount)，与清单时间一致") }
        if camera.count == 1 { return shift > 0 ? L("延后 \(amount)") : L("提前 \(amount)") }
        return shift > 0 ? L("\(camera.count) 张均延后 \(amount)") : L("\(camera.count) 张均提前 \(amount)")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let url = camera.first.url { FileThumbnail(url: url).frame(width: 48, height: 48) }
                else if let work = camera.first.work { StoredPhotoImage(photoID: work, fill: true, targetPixelSize: 256).frame(width: 48, height: 48).clipShape(.rect(cornerRadius: AtlasStyle.Radius.photo)) }
                VStack(alignment: .leading, spacing: 3) {
                    Text((camera.count > 1 ? L("首张 ") : "") + camera.first.name).font(AtlasStyle.Scale.body.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(L("相机记录：") + OutingText.full(String(camera.firstTime.prefix(10))) + " " + CaptureClocks.clock(camera.firstTime)).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(L("实际时间")).font(AtlasStyle.Scale.body)
                    Spacer(minLength: 4)
                    SettingsDayField(day: day, placeholder: "") { day = $0 }.fixedSize()
                    SettingsTextField(placeholder: L("时:分"), text: $time, width: 74, monospaced: true, onSubmit: done).focused($typing)
                        .accessibilityLabel(L("拍摄时间")).accessibilityIdentifier("photoCopy.clock.time")
                }
                Text(note).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(shift == nil ? AtlasStyle.Palette.amberText : AtlasStyle.Palette.soft)
            }
            HStack(spacing: 8) {
                if restores, camera.shift != 0 { Button(L("恢复")) { save(0) }.buttonStyle(AtlasButtonStyle(kind: .secondary)).accessibilityIdentifier("photoCopy.clock.restore") }
                Spacer(minLength: 0)
                Button(L("取消"), action: close).buttonStyle(AtlasButtonStyle(kind: .secondary))
                Button(L("修正 \(camera.count) 张"), action: done).buttonStyle(AtlasButtonStyle(kind: .primary)).disabled(shift == nil || shift == camera.shift).accessibilityIdentifier("photoCopy.clock.save")
            }
        }
        .padding(14).foregroundStyle(AtlasStyle.Palette.ink).onAppear { typing = true }
    }
    private func done() { if let shift, shift != camera.shift { save(shift) } }
}

extension AppModel {
    func cameraName(_ camera: CameraTimes) -> String { camera.id.isEmpty ? L("未记录相机") : cameraName(make: camera.make, model: camera.model) }
    /// A camera as 设置 names it, or as it will be named once a finished photo of it is there. Known originals keep the model
    /// only, and some models begin with their brand in capitals: "NIKON Z f" is Nikon Z f either way.
    func cameraName(make: String, model: String) -> String {
        var make = make.trimmingCharacters(in: .whitespacesAndNewlines)
        if make.isEmpty, let word = model.split(separator: " ").first, word.count > 3, word.count < model.count, word.allSatisfy({ $0.isUppercase }) { make = String(word) }
        let key = CameraIdentity.normalize(model)
        if let alias = snapshot?.aliases.first(where: { CameraIdentity.normalize($0.rawModel) == key }), let device = snapshot?.cameras.first(where: { $0.id == alias.cameraDeviceID }) { return device.displayName }
        return CameraIdentity.suggestion(make: make, model: model, takenCodes: [])?.displayName ?? model
    }
}
