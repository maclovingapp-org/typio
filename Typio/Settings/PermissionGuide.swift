import AppKit
import SwiftUI

/// Step-by-step instructions for turning on Accessibility, with a picture of
/// the switch to look for, a draggable Typio for adding it to the list, and
/// the fix for a switch that's on but not working.
struct PermissionStepsView: View {
    let permission: AccessibilityPermission

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.xxLarge) {
            VStack(alignment: .leading, spacing: Spacing.large) {
                NumberedStep(number: 1, title: "Click **Open System Settings** below",
                             detail: "Typio opens Privacy & Security → Accessibility for you.")
                NumberedStep(number: 2, title: "Turn on the switch next to **Typio**",
                             detail: "Not in the list? Click **+** and choose Typio from Applications, or drag the icon on the right into the list.")
                NumberedStep(number: 3, title: "Confirm with Touch ID or your password",
                             detail: "macOS asks so that only you can grant this.")
                NumberedStep(number: 4, title: "Come back here",
                             detail: "Typio notices on its own. There’s no need to restart it.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: Spacing.large) {
                SettingsPreview(isGranted: permission.isGranted)
                DraggableAppIcon()
            }
            .frame(width: 210)
        }
    }
}

/// Shown when the switch is on but shortcuts still don't expand.
struct PermissionTroubleshooting: View {
    @State private var isExpanded = false

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            Text("macOS remembers the exact copy of Typio you allowed. After Typio is updated or rebuilt, the old entry can stop working. In the Accessibility list, select Typio, click **−** to remove it, then click **+** and add Typio again.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, Spacing.xSmall)
        } label: {
            Text("The switch is on, but shortcuts don’t expand?")
                .font(.subheadline)
        }
    }
}

private struct NumberedStep: View {
    let number: Int
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.medium) {
            Text("\(number)")
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Color.accentColor, in: .circle)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Spacing.xxSmall) {
                Text(title).font(.subheadline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Step \(number)"))
    }
}

/// A small picture of the Accessibility list with Typio's switch turning on,
/// so it's obvious what to look for in System Settings.
private struct SettingsPreview: View {
    let isGranted: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isOn = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.small) {
                Image(systemName: "accessibility")
                    .font(.subheadline)
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Color.blue, in: .rect(cornerRadius: 4))
                Text("Accessibility").font(.subheadline.weight(.semibold))
            }
            .padding(Spacing.medium)

            Divider()
            PreviewRow(name: "Typio", icon: Image(nsImage: NSApp.applicationIconImage), isOn: isGranted || isOn, isHighlighted: true)
            Divider().padding(.leading, 36)
            PreviewRow(name: nil, icon: nil, isOn: true, isHighlighted: false)
            Divider()
            HStack(spacing: Spacing.medium) {
                Image(systemName: "plus")
                Image(systemName: "minus")
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Spacing.medium)
            .padding(.vertical, Spacing.small)
        }
        .background(.background, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.quaternary))
        .shadow(color: .black.opacity(0.08), radius: 6, y: 2)
        .accessibilityElement()
        .accessibilityLabel("In System Settings, the switch next to Typio in the Accessibility list is turned on.")
        .task(id: isGranted) {
            guard !isGranted, !reduceMotion else {
                isOn = true
                return
            }
            // Flip the switch on and off slowly, to show what to do.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.snappy) { isOn.toggle() }
            }
        }
    }
}

private struct PreviewRow: View {
    let name: String?
    let icon: Image?
    let isOn: Bool
    let isHighlighted: Bool

    var body: some View {
        HStack(spacing: Spacing.small) {
            if let icon {
                icon.resizable().frame(width: 20, height: 20)
            } else {
                RoundedRectangle(cornerRadius: 5).fill(.quaternary).frame(width: 20, height: 20)
            }
            if let name {
                Text(name).font(.subheadline)
            } else {
                Capsule().fill(.quaternary).frame(width: 64, height: 6)
            }
            Spacer()
            Capsule()
                .fill(isOn ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(width: 26, height: 15)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle().fill(.white).padding(1.5).shadow(radius: 0.5)
                }
        }
        .padding(.horizontal, Spacing.medium)
        .padding(.vertical, Spacing.small)
        .background(isHighlighted ? Color.accentColor.opacity(0.08) : .clear)
        .opacity(isHighlighted ? 1 : 0.5)
    }
}

/// Typio's icon, which can be dragged straight into the Accessibility list.
private struct DraggableAppIcon: View {
    var body: some View {
        VStack(spacing: Spacing.xSmall) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 52, height: 52)
                .onDrag { NSItemProvider(contentsOf: Bundle.main.bundleURL) ?? NSItemProvider() }
                .help("Drag Typio into the Accessibility list")
                .accessibilityLabel("Typio app icon. Drag it into the Accessibility list.")
            Text("Drag into the list if Typio is missing")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
            .buttonStyle(.link)
            .font(.subheadline)
        }
    }
}
