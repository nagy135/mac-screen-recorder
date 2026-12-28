import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The recording is already safe on disk. Only this panel handles the destination shortcuts.
@MainActor
final class RecordingDestinationPanel: NSPanel {
    enum Destination { case finder, editor, trash }

    private var selection: CheckedContinuation<Destination?, Never>?
    override var canBecomeKey: Bool { true }

    init() {
        let bounds = NSRect(x: 0, y: 0, width: 276, height: 154)
        super.init(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        setAccessibilityLabel("Recording saved")
        contentView = NSHostingView(rootView: DestinationView { [weak self] in self?.finish($0) })
    }

    func choose() async -> Destination? {
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let rect = screen.visibleFrame
            setFrameOrigin(NSPoint(x: rect.midX - frame.width / 2, y: rect.midY - frame.height / 2))
        }
        return await withCheckedContinuation { continuation in
            selection = continuation
            makeKeyAndOrderFront(nil)
        }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch Int(event.keyCode) {
            case kVK_UpArrow: finish(.finder)
            case kVK_DownArrow: finish(.editor)
            case kVK_Escape: finish(nil)
            case _ where event.charactersIgnoringModifiers?.lowercased() == "q"
                && event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift, .function])
                && !event.isARepeat:
                finish(.trash)
            default: super.sendEvent(event)
            }
        } else {
            super.sendEvent(event)
        }
    }

    private func finish(_ destination: Destination?) {
        guard let selection else { return }
        self.selection = nil
        orderOut(nil)
        selection.resume(returning: destination)
    }
}

private struct DestinationView: View {
    let choose: (RecordingDestinationPanel.Destination?) -> Void
    @State private var hovered: RecordingDestinationPanel.Destination?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Button { choose(nil) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss (Esc)")
                .accessibilityLabel("Dismiss and keep recording")
                Text("Recording saved").fontWeight(.semibold)
                Spacer()
                Button(role: .destructive) { choose(.trash) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash.fill")
                        Text("Q")
                    }
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)
                .help("Move recording to Trash (Q)")
                .accessibilityLabel("Move recording to Trash, Q")
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            row(.finder, "Show in Finder", icon: "folder", arrow: "up")
            row(.editor, "Trim in Video Editor", icon: "scissors", arrow: "down")
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.white.opacity(0.16)))
        .environment(\.colorScheme, .dark)
    }

    private func row(_ destination: RecordingDestinationPanel.Destination, _ title: String,
                     icon: String, arrow: String) -> some View {
        Button { choose(destination) } label: {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18).foregroundStyle(.secondary)
                Text(title)
                Spacer()
                Image(systemName: "arrow.\(arrow)")
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 26, height: 24)
                    .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            }
            .padding(.horizontal, 10)
            .frame(height: 44)
            .background(.white.opacity(hovered == destination ? 0.16 : 0.07), in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in hovered = inside ? destination : nil }
        .accessibilityLabel("\(title), \(arrow) arrow")
    }
}
