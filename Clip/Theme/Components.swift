import Astryx

// Parts Astryx has in core but its Apple package does not ship yet
// (IconButton, Switch, Divider), plus the menu's surface. Each draws only
// from the theme's tokens, like the package's components, and matches the
// sibling apps built on the same theme.

/// A square ghost button around one icon (core `IconButton`).
struct IconButton: View {
    let icon: IconName
    /// The accessible name, also shown as the pointer tooltip.
    let label: String
    /// Keeps the hover fill, for a button whose section is open.
    var isActive = false
    /// Draws the icon in the error color, for a destructive action that waits
    /// for its confirmation.
    var isDestructive = false
    let action: () -> Void

    var body: some View {
        SwiftUI.Button(action: action) {
            Icon(icon, size: .sm)
        }
        .buttonStyle(IconButtonStyle(isActive: isActive, isDestructive: isDestructive))
        .help(label)
        .accessibilityLabel(label)
    }
}

private struct IconButtonStyle: ButtonStyle {
    let isActive: Bool
    let isDestructive: Bool

    func makeBody(configuration: Configuration) -> some View {
        IconButtonChrome(configuration: configuration, isActive: isActive, isDestructive: isDestructive)
    }
}

/// A view, not the style itself, because hover needs `@State`.
private struct IconButtonChrome: View {
    let configuration: ButtonStyleConfiguration
    let isActive: Bool
    let isDestructive: Bool
    @Environment(\.astryx) private var astryx
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        let color = astryx.tokens.color
        let side = astryx.tokens.size.elementSm
        let highlighted = isEnabled && (isHovering || isActive)
        configuration.label
            .foregroundStyle(
                !isEnabled ? color.iconDisabled
                    : isDestructive ? color.iconError
                    : highlighted ? color.iconPrimary : color.iconSecondary
            )
            .frame(width: side, height: side)
            .background(
                RoundedRectangle(cornerRadius: astryx.tokens.radius.element, style: .continuous)
                    .fill(configuration.isPressed && isEnabled ? color.overlayPressed : highlighted ? color.overlayHover : .clear)
            )
            .scaleEffect(configuration.isPressed && isEnabled ? 0.96 : 1)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .animation(.easeOut(duration: 0.12), value: isHovering)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// An on/off switch (core `Switch`). The row that holds it shows its words;
/// `label` is what VoiceOver reads.
struct ToggleSwitch: View {
    let label: String
    @Binding var isOn: Bool
    @Environment(\.astryx) private var astryx

    var body: some View {
        let color = astryx.tokens.color
        SwiftUI.Button {
            isOn.toggle()
        } label: {
            // Off, the rail takes the secondary text's hue: the theme's track
            // gray was too close to the light surface for the white knob to read.
            Capsule()
                .fill(isOn ? color.accent : color.textSecondary.opacity(0.45))
                .frame(width: 32, height: 18)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(color.onAccent)
                        .padding(2)
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.18), value: isOn)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

/// A hairline between two parts of the menu (core `Divider`).
struct Separator: View {
    @Environment(\.astryx) private var astryx

    var body: some View {
        Rectangle()
            .fill(astryx.tokens.color.border)
            .frame(height: astryx.tokens.size.borderWidth)
    }
}

/// The shadow's window is larger than the menu by these margins (see `Panel`).
/// macOS's own window shadow, traced from a clear window, lagged behind each
/// resize and showed square corners under the rounded ones, so SwiftUI draws
/// it. Sized for Astryx's `high` shadow (24-point blur, 8 down).
enum PanelMetrics {
    static let shadowInsets = EdgeInsets(top: 16, leading: 28, bottom: 36, trailing: 28)
}

extension View {
    /// The menu's ground and edge: the system's Liquid Glass from macOS 26, the
    /// theme's popover color before. The content is clipped to the same shape,
    /// so a scrolled row never shows past the rounded corners. The shadow is
    /// `PanelShadow`, in a window of its own.
    func panelSurface() -> some View {
        modifier(PanelSurface())
    }

    /// Astryx lays a Button or a TextInput out at 44 points tall at least, its
    /// touch target, whatever height it draws. With a pointer the drawn height
    /// is the target, so this gives the surplus back and rows keep the token
    /// spacing.
    func pointerHeight(_ drawn: CGFloat) -> some View {
        padding(.vertical, -max(0, 44 - drawn) / 2)
    }
}

private struct PanelSurface: ViewModifier {
    @Environment(\.astryx) private var astryx

    // `Self.Content`: Clip's own `Content`, the history model, would shadow the protocol's.
    func body(content: Self.Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: astryx.tokens.radius.container, style: .continuous)
        ground(content.clipShape(shape), in: shape)
    }

    @ViewBuilder
    private func ground(_ content: some View, in shape: RoundedRectangle) -> some View {
        if #available(macOS 26, *) {
            // Regular glass takes most of its tone from what is behind it: light
            // glass over a black window turns mid-gray, and the theme's text,
            // fixed per mode, loses contrast there. A veil of the popover color
            // keeps the glass within its mode's tones and still lets it show.
            // 0.7 is the value the sibling apps settled on across backdrops.
            // Clipped after the glass: Liquid Glass draws a soft halo past its
            // shape, which the menu's window, exactly the menu's size, cut off
            // square at the corners. `PanelShadow` gives the elevation instead.
            content
                .background(astryx.tokens.color.backgroundPopover.opacity(0.7), in: shape)
                .glassEffect(.regular, in: shape)
                .clipShape(shape)
        } else {
            content
                .background(astryx.tokens.color.backgroundPopover, in: shape)
                .overlay(shape.strokeBorder(astryx.tokens.color.border, lineWidth: astryx.tokens.size.borderWidth))
        }
    }
}

/// The menu's drop shadow, the theme's `high` elevation, for a window that is
/// larger than the menu by `PanelMetrics.shadowInsets` and sits behind it. It is
/// drawn outside the menu's shape only, so the see-through glass shows no shadow
/// beneath it. Astryx draws its card shadows the same way, in a helper its
/// package keeps internal.
struct PanelShadow: View {
    @Environment(\.astryx) private var astryx

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: astryx.tokens.radius.container, style: .continuous)
        let layers = astryx.tokens.shadow.high.filter { !$0.isInset }
        ZStack {
            ForEach(Array(layers.enumerated()), id: \.offset) { _, layer in
                // A CSS blur is twice SwiftUI's shadow radius.
                shape.fill(.black).shadow(color: layer.color, radius: layer.blur / 2, x: layer.x, y: layer.y)
            }
        }
        .mask {
            Rectangle()
                .padding(-48)
                .overlay(shape.fill(.black).blendMode(.destinationOut))
                .compositingGroup()
        }
        .padding(PanelMetrics.shadowInsets)
    }
}
