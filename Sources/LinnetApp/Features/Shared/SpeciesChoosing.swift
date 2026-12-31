import AppKit
import LinnetCore
import SwiftUI

// The pieces a species is chosen with, the same in 整理's inspector and in the panel of 更改物种 / 添加物种 / 指定物种: the model's
// suggestions with their keys, a search over every species, and the day's checklist.

/// The key that does what stands beside it.
struct SpeciesKeycap: View {
    let key: String
    var body: some View {
        Text(key).font(AtlasStyle.Scale.keycap).foregroundStyle(AtlasStyle.Palette.soft)
            .frame(minWidth: 18).padding(.horizontal, 4).padding(.vertical, 2)
            .background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.photo))
            .overlay { RoundedRectangle(cornerRadius: AtlasStyle.Radius.photo).strokeBorder(AtlasStyle.Palette.ink.opacity(0.12), lineWidth: 0.5) }
    }
}

/// A suggestion: its key, name, whether that day's checklist has it, the likelihood, and a thin bar (blue when on the
/// checklist) — as on the outings desk.
struct SpeciesSuggestionRow: View {
    let number: Int
    let candidate: BirdCandidate
    let title: String
    var current = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                SpeciesKeycap(key: String(number))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        CardName(name: AtlasTypesetting.text(title).font(AtlasStyle.Scale.body.weight(.medium)), full: title)
                        if candidate.recordedOnOuting {
                            Text(L("清单内")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                        } else if candidate.regionWeight < 1 {
                            Text(L("本地罕见")).font(AtlasStyle.Scale.label).foregroundStyle(AtlasStyle.Palette.amberText).fixedSize()
                        }
                        Spacer(minLength: 4)
                        if current { SpeciesCurrentMark() }
                        Text(candidate.score < 0.01 ? "<1%" : "\(Int((candidate.score * 100).rounded()))%")
                            .font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft).fixedSize()
                    }
                    Capsule().fill(AtlasStyle.Palette.ink.opacity(0.08)).frame(height: 3)
                        .overlay(alignment: .leading) {
                            GeometryReader { proxy in
                                Capsule().fill(candidate.recordedOnOuting ? AtlasStyle.Palette.blue : AtlasStyle.Palette.soft)
                                    .frame(width: max(3, proxy.size.width * candidate.score))
                            }
                        }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(kind: .row))
    }
}

/// The species the photo has now.
struct SpeciesCurrentMark: View {
    var body: some View { AtlasIcon(symbol: "checkmark", size: 12).foregroundStyle(AtlasStyle.Palette.blue).accessibilityLabel(L("当前物种")) }
}

/// A species found by the search or on the day's checklist: one click chooses it.
struct SpeciesChoiceRow: View {
    let title: String
    var subtitle: String? = nil
    var trailing: String? = nil
    var current = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    CardName(name: AtlasTypesetting.text(title).font(AtlasStyle.Scale.body), full: title)
                    if let subtitle { AtlasTypesetting.text(subtitle).font(AtlasStyle.Scale.supporting).italic().foregroundStyle(AtlasStyle.Palette.soft).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if current { SpeciesCurrentMark() }
                if let trailing, !trailing.isEmpty {
                    Text(trailing).font(AtlasStyle.Scale.supporting).foregroundStyle(AtlasStyle.Palette.soft).monospacedDigit().fixedSize()
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(AtlasButtonStyle(kind: .row))
    }
}

struct SpeciesSearchField: View {
    @Binding var text: String
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 6) {
            AtlasIcon(symbol: "magnifyingglass", size: 12).foregroundStyle(AtlasStyle.Palette.faint)
            TextField(L("搜索中文、英文或学名"), text: $text).textFieldStyle(.plain).font(AtlasStyle.Scale.body).onSubmit(submit)
            if !text.isEmpty {
                AtlasCloseButton(title: L("清除", as: "search"), size: 18) { text = "" }.padding(.trailing, -4)
            }
        }
        .padding(.horizontal, 10).frame(height: 30).background(AtlasStyle.Palette.raised, in: .rect(cornerRadius: AtlasStyle.Radius.control))
    }
}

struct SpeciesSectionTitle: View {
    let text: String
    var count: String? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(text).font(AtlasStyle.Scale.body.weight(.semibold))
            if let count { Text(count).font(AtlasStyle.Scale.supporting).monospacedDigit().foregroundStyle(AtlasStyle.Palette.soft) }
        }
    }
}

/// Number keys while a place to choose a species is on screen. A key typed into a text field, or held with ⌘, ⌥ or ⌃, goes
/// on as usual, and so does one the handler does not use. `whileSearching`: also from the search field while nothing is
/// typed in it, for a panel that opens with the field ready (no bird's name begins with a digit).
struct SpeciesDigitKeys: NSViewRepresentable {
    var whileSearching = false
    let handle: (Int) -> Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView(), coordinator = context.coordinator
        coordinator.handle = handle; coordinator.whileSearching = whileSearching
        coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak view, weak coordinator] event in
            guard let view, let window = view.window, event.window === window, !PageTourWindowLayer.covers(window), let coordinator,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty,
                  let characters = event.charactersIgnoringModifiers, characters.count == 1, let digit = Int(characters), (0...3).contains(digit) else { return event }
            // An input method picks its candidates with these keys.
            if let text = window.firstResponder as? NSText, !coordinator.whileSearching || !text.string.isEmpty || (text as? NSTextView)?.hasMarkedText() == true { return event }
            return coordinator.handle?(digit) == true ? nil : event
        }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.handle = handle; context.coordinator.whileSearching = whileSearching }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
    }
    final class Coordinator {
        var monitor: Any?
        var handle: ((Int) -> Bool)?
        var whileSearching = false
    }
}
