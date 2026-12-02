import AppKit
import SwiftUI

/// The Thaw menu: two slots for the apps that stay clear, and what to put in the second one.
struct ThawView: View {
    let model: ThawModel
    let actions: ThawActions

    var body: some View {
        VStack(spacing: 0) {
            if model.mode != .off {
                menu
                    .transition(.asymmetric(
                        insertion: .move(edge: .top).combined(with: .opacity),
                        removal: .move(edge: .top).combined(with: .opacity)
                    ))
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: model.mode)
        .animation(.spring(response: 0.42, dampingFraction: 0.84), value: model.slots)
    }

    @ViewBuilder private var menu: some View {
        if model.mode == .rest {
            Button(action: actions.open) {
                HStack(spacing: -5) {
                    ForEach(model.filled) { app in
                        AppIcon(image: app.icon, size: 22)
                            .shadow(color: .thaw.opacity(0.8), radius: 3)
                    }
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 5)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: .capsule)
            .help("Open the Thaw menu")
            .onHover(perform: actions.hover)
            .padding(.top, 2)
        } else {
            HStack(alignment: .bottom, spacing: 14) {
                content
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .glassEffect(.regular, in: .rect(cornerRadius: 24))
            .onHover(perform: actions.hover)
            .padding(.top, 2)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.mode {
        case .pick:
            let open = model.candidates.filter(\.isOpen)
            let suggested = model.candidates.filter { !$0.isOpen }
            LabeledGroup(label: "Clear") { slots }
            if !model.candidates.isEmpty { Rule() }
            if !open.isEmpty {
                LabeledGroup(label: "Open") {
                    ForEach(open) { candidate in
                        CandidateButton(candidate: candidate, number: number(of: candidate)) { actions.pick(candidate) }
                    }
                }
            }
            if !suggested.isEmpty {
                LabeledGroup(label: "Usually with \(model.primary?.name ?? "this")") {
                    ForEach(suggested) { candidate in
                        CandidateButton(candidate: candidate, number: number(of: candidate)) { actions.pick(candidate) }
                    }
                }
            }
        case .two:
            LabeledGroup(label: "Clear · 2 of 2") { slots }
            Rule()
            LabeledGroup(label: "Melt") { KeyCap(text: model.shortcut) }
        case .knock:
            if let knock = model.knock {
                LabeledGroup(label: "\(knock.name) is frozen") {
                    AppIcon(image: knock.icon, size: 36)
                        .frozen(true)
                        .frame(width: 46, height: 46)
                        .modifier(Knock(trigger: knock.pid))
                }
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(height: 46)
                LabeledGroup(label: "Swap it in for") {
                    ForEach(Array(model.slots.enumerated()), id: \.offset) { index, app in
                        if let app {
                            SlotButton(app: app, help: "Swap \(knock.name) in for \(app.name) (\(index + 1))") { actions.swap(index) }
                        }
                    }
                }
                Rule()
                Button(action: actions.keep) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Keep both").font(.system(size: 12, weight: .medium))
                        Text("ESC").font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(.secondary)
                    }
                    .frame(height: 46)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        case .off, .rest:
            EmptyView()
        }
    }

    private var slots: some View {
        ForEach(0..<2, id: \.self) { index in
            if let app = model.slots[index] {
                SlotButton(app: app, help: "Freeze \(app.name) again") { actions.free(index) }
            } else {
                EmptySlot()
            }
        }
    }

    private func number(of candidate: Candidate) -> Int {
        (model.candidates.firstIndex(of: candidate) ?? 0) + 1
    }
}

// MARK: Pieces

private struct LabeledGroup<Content: View>: View {
    let label: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label.uppercased())
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .tracking(0.5)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.leading, 2)
            HStack(spacing: 6) { content }
        }
    }
}

private struct Rule: View {
    var body: some View {
        Rectangle()
            .fill(.primary.opacity(0.12))
            .frame(width: 1, height: 46)
    }
}

struct AppIcon: View {
    let image: NSImage
    let size: CGFloat

    var body: some View {
        Image(nsImage: image)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

private extension View {
    /// A suggested or knocking app: drained of colour, under a thin layer of ice.
    func frozen(_ isFrozen: Bool) -> some View {
        saturation(isFrozen ? 0.25 : 1)
            .opacity(isFrozen ? 0.62 : 1)
            .overlay {
                if isFrozen {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(.white.opacity(0.22))
                        .padding(3)
                        .allowsHitTesting(false)
                }
            }
    }
}

private struct SlotButton: View {
    let app: AppRef
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            AppIcon(image: app.icon, size: 36)
                .frame(width: 46, height: 46)
                .background {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(.white.opacity(0.28))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.thawDeep, lineWidth: 1.5)
                }
                .shadow(color: .thaw.opacity(0.75), radius: 6)
                .offset(y: hovering ? -2 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .help(help)
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: hovering)
    }
}

private struct EmptySlot: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 13, style: .continuous)
            .strokeBorder(.primary.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
            .frame(width: 46, height: 46)
            .overlay {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .light))
                    .foregroundStyle(.tertiary)
            }
    }
}

private struct CandidateButton: View {
    let candidate: Candidate
    let number: Int
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            AppIcon(image: candidate.icon, size: 36)
                .frozen(!candidate.isOpen && !hovering)
                .frame(width: 46, height: 46)
                .background {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(.primary.opacity(hovering ? 0.08 : 0))
                }
                .overlay(alignment: .bottom) {
                    if candidate.isOpen {
                        Circle().fill(.primary.opacity(0.45)).frame(width: 3.5, height: 3.5).offset(y: 2)
                    }
                }
                .offset(y: hovering ? -2 : 0)
                .contentShape(RoundedRectangle(cornerRadius: 13))
        }
        .buttonStyle(.plain)
        .help("\(candidate.isOpen ? "Thaw" : "Open and thaw") \(candidate.name) (\(number))")
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.2), value: hovering)
    }
}

private struct KeyCap: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .frame(height: 46)
            .background {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.primary.opacity(0.06))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    }
            }
    }
}

/// The knocking app shakes its head, twice.
private struct Knock: ViewModifier {
    let trigger: pid_t

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat(0), trigger: trigger) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            KeyframeTrack {
                LinearKeyframe(0, duration: 0.2)
                SpringKeyframe(-4, duration: 0.08)
                SpringKeyframe(4, duration: 0.1)
                SpringKeyframe(-3, duration: 0.1)
                SpringKeyframe(2, duration: 0.1)
                SpringKeyframe(0, duration: 0.15)
            }
        }
    }
}
