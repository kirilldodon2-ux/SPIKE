import AppKit
import SwiftUI

enum DeepSettingsPage: String, CaseIterable {
    case appearance = "Appearance", identity = "Image", visual = "Visual"
}

/// UI commands stay in AppKit; values continue to belong to the existing controllers.
struct DeepSettingsActions {
    var close: () -> Void = {}
    var chooseColor: () -> Void = {}
    var toggleGlass: () -> Void = {}
    var toggleTransparency: () -> Void = {}
    var toggleRainbow: () -> Void = {}
    var toggleSystemColors: () -> Void = {}
    var resetColor: () -> Void = {}
    var changeOpacity: (Double) -> Void = { _ in }
    var changeGlass: (SurfaceGlassSettings) -> Void = { _ in }
    var additional: () -> Void = {}
    var toggleSurface: () -> Void = {}
    var open: () -> Void = {}
}

struct DeepSettingsView: View {
    @ObservedObject var state: SurfaceState
    @Environment(\.surfaceAppearance) private var appearance

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(appearance.primary.opacity(0.10)).frame(height: 1)
                .accessibilityHidden(true)
            DeepSegments(title: "Settings page", selection: $state.settingsPage,
                options: DeepSettingsPage.allCases.map { ($0, $0.rawValue) }, height: 26)
                .padding(.top, 10)
                .padding(.bottom, 16)
            // Fixed-height page: no scroll surface. Each page is laid out to fit.
            VStack(spacing: 0) {
                Group {
                    switch state.settingsPage {
                    case .appearance: DeepAppearanceSettings(state: state)
                    case .identity: DeepIdentitySettings(identity: state.identity)
                    case .visual: DeepVisualSettings(controller: state.audioVisual,
                        showsMedia: state.contentMode == .media)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            // minHeight 0 makes the page take the offered height: an overfull page is clipped
            // here instead of pushing the whole settings block over the live surface.
            .frame(minHeight: 0, maxHeight: .infinity, alignment: .top)
            .clipped()
            HStack {
                Button(action: state.settingsActions.additional) {
                    HStack(spacing: 10) {
                        Text("More…")
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium))
                    }
                    .padding(.trailing, 8).frame(height: 28)
                }
                .buttonStyle(DeepControlStyle())
                .accessibilityLabel("More…")
                Spacer()
                Button(action: state.settingsActions.close) {
                    Text("Done").padding(.horizontal, 16).frame(minWidth: 70, minHeight: 28)
                }
                    .buttonStyle(DeepControlStyle(filled: true, radius: 14))
            }
            .frame(height: 28).padding(.top, 16)
        }
        .font(.system(size: SurfaceLayout.menuBarFont.pointSize))
        .controlSize(.small)
        .tint(appearance.hasSystemPalette ? appearance.accent : appearance.primary.opacity(0.65))
        .padding(.horizontal, SurfaceLayout.sideTabsContentPadding)
        .padding(.bottom, 14)
        .surfaceInkLegibility()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("SPIKE settings")
    }
}

private struct DeepAppearanceSettings: View {
    @ObservedObject var state: SurfaceState
    @Environment(\.surfaceAppearance) private var appearance

    private var hexColor: String {
        let rgb = state.appearance.usesSystemColors && !showsGlass ? appearance.groundRGB : state.appearance.backgroundRGB
        return String(format: "#%02X%02X%02X", Int((rgb.x * 255).rounded()),
                      Int((rgb.y * 255).rounded()), Int((rgb.z * 255).rounded()))
    }
    private var color: Color {
        // Glass is tinted with the saved colour, never with the system palette.
        if showsGlass { return state.appearance.tintColor }
        let rgb = state.appearance.usesSystemColors ? appearance.groundRGB : state.appearance.backgroundRGB
        return Color(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z))
    }

    /// Glass knobs replace the solid-only rows, so the fixed-height page needs no scrolling.
    private var showsGlass: Bool { state.appearance.isGlass && appearance.isGlass }
    private var glass: SurfaceGlassSettings { state.appearance.glass }
    private func glassBinding<T>(_ keyPath: WritableKeyPath<SurfaceGlassSettings, T>) -> Binding<T> {
        Binding(get: { state.appearance.glass[keyPath: keyPath] }, set: { value in
            var next = state.appearance.glass
            next[keyPath: keyPath] = value
            state.settingsActions.changeGlass(next)
        })
    }

    var body: some View {
        DeepColumns {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Material")
                    DeepSegments(title: "Material", selection: Binding(get: { state.appearance.material }, set: { value in
                        guard value != .glass || SurfaceMaterialView.glassAvailable else { return }
                        if value != state.appearance.material { state.settingsActions.toggleGlass() }
                    }), options: [(.solid, "Solid"), (.glass, "Liquid Glass")],
                        disabled: SurfaceMaterialView.glassAvailable ? [] : [.glass])
                }
                if showsGlass {
                    Toggle("Clear glass", isOn: glassBinding(\.isClear))
                        .toggleStyle(DeepSwitchStyle())
                        .help("Off: frosted glass. On: more of what's behind SPIKE shows through.")
                } else if state.appearance.isGlass {
                    // The saved glass is replaced by a solid surface; say why in the row's place.
                    Text(SurfaceMaterialView.glassAvailable
                         ? "Solid for now: macOS Accessibility settings reduce transparency."
                         : "Liquid Glass needs macOS 26 or later.")
                        .font(.system(size: 11)).foregroundStyle(appearance.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: 28, alignment: .topLeading)
                } else {
                    // One row in both states, so the fixed-height page never grows: the opacity
                    // slider sits between the label and the switch while transparency is on.
                    HStack(spacing: 10) {
                        Text("Transparent").lineLimit(1)
                        if state.appearance.isTransparent && !appearance.isGlass {
                            Slider(value: Binding(get: { state.appearance.opacity }, set: { value in
                                state.settingsActions.changeOpacity(value)
                            }), in: 0...1)
                            .accessibilityLabel("Background opacity")
                            .accessibilityValue("\(Int((state.appearance.opacity * 100).rounded())) percent")
                            .help("Background opacity: \(Int((state.appearance.opacity * 100).rounded()))%")
                        } else {
                            Spacer(minLength: 0)
                        }
                        Toggle("Transparent background", isOn: Binding(get: { state.appearance.isTransparent }, set: { value in
                            if value != state.appearance.isTransparent { state.settingsActions.toggleTransparency() }
                        }))
                        .toggleStyle(DeepSwitchStyle(labelHidden: true)).fixedSize()
                        .accessibilityLabel("Transparent background")
                    }
                    .frame(height: 28)
                    .disabled(appearance.isGlass)
                }
            }
        } right: {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("SPIKE color")
                    HStack(spacing: 8) {
                        Button(action: state.settingsActions.chooseColor) {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 7).fill(color)
                                    .overlay(RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(appearance.primary.opacity(0.20)))
                                    .frame(width: 26, height: 26)
                                if !showsGlass {
                                    Text(state.appearance.usesSystemColors ? "macOS" : hexColor)
                                        .monospaced().foregroundStyle(appearance.secondary)
                                }
                            }
                            .frame(height: 28).padding(.horizontal, 2)
                        }
                        .buttonStyle(DeepControlStyle())
                        .disabled(state.appearance.usesSystemColors && !showsGlass)
                        .accessibilityLabel("SPIKE color: \(hexColor)")
                        .frame(width: showsGlass ? Self.glassLeading : nil, alignment: .leading)
                        if showsGlass {
                            // Glass keeps the solid layout's two rows: colour + tint, then depth.
                            glassSliderBody("Tint", value: glassBinding(\.tint), range: 0...1)
                                .help("How strongly the glass is tinted with this color.")
                        } else {
                            Spacer(minLength: 0)
                        }
                        if showsGlass {
                            DeepResetButton(title: "Reset tint and depth") {
                                state.settingsActions.changeGlass(glass.resettingSliders)
                            }
                            .disabled(glass == glass.resettingSliders)
                        } else {
                            DeepResetButton(title: "Reset to black", action: state.settingsActions.resetColor)
                                .disabled(state.appearance == state.appearance.resettingColor())
                        }
                    }
                }
                if showsGlass {
                    HStack(spacing: 8) {
                        Text("Depth").foregroundStyle(appearance.secondary)
                            .frame(width: Self.glassLeading, alignment: .leading)
                        glassSliderBody("Depth", value: glassBinding(\.depth), range: 0...SurfaceGlassSettings.maxDepth)
                        Color.clear.frame(width: 28, height: 28).accessibilityHidden(true)
                    }
                    .frame(height: 28)
                    .help("A window-colored veil over the glass keeps text readable on any wallpaper.")
                } else {
                HStack(spacing: 8) {
                    Button(action: state.settingsActions.toggleSystemColors) {
                        Text("System").frame(maxWidth: .infinity).frame(height: 28)
                    }
                    .buttonStyle(DeepControlStyle(selected: state.appearance.usesSystemColors, filled: true))
                    .accessibilityLabel("Use system colors")
                    .accessibilityAddTraits(state.appearance.usesSystemColors ? .isSelected : [])
                    .help("macOS colors. Click again to return to your own palette.")
                    Button(action: state.settingsActions.toggleRainbow) {
                        Text("Rainbow").frame(maxWidth: .infinity).frame(height: 28)
                    }
                    .buttonStyle(DeepControlStyle(selected: state.appearance.isRainbow
                        && !state.appearance.usesSystemColors, filled: true))
                    .accessibilityAddTraits(state.appearance.isRainbow
                        && !state.appearance.usesSystemColors ? .isSelected : [])
                }
                .disabled(appearance.isGlass)
                }
                if state.appearance.usesSystemColors && !showsGlass && !appearance.hasSystemPalette {
                    Text("The system palette isn't available yet.")
                        .font(.system(size: 11)).foregroundStyle(appearance.secondary)
                }
            }
        }
    }

    /// Width shared by the colour swatch and the "Depth" label, so both sliders start together.
    private static let glassLeading: CGFloat = 44

    private func glassSliderBody(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Slider(value: value, in: range).accessibilityLabel(title)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .monospacedDigit().foregroundStyle(appearance.secondary).frame(width: 36, alignment: .trailing)
        }
        .frame(height: 28)
    }
}

private struct DeepIdentitySettings: View {
    @ObservedObject var identity: IdentityController
    @Environment(\.surfaceAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        DeepColumns {
            VStack(alignment: .leading, spacing: 7) {
                Text("Your image")
                HStack(spacing: 8) {
                    Button { identity.chooseImage() } label: {
                        Text(identity.isLoading ? "Loading…" : "Change image…")
                            .padding(.horizontal, 10).frame(height: 28)
                    }
                        .buttonStyle(DeepControlStyle(filled: true))
                    Spacer(minLength: 0)
                    DeepResetButton(title: "Restore logo") { identity.restoreLogo() }
                }
                .disabled(identity.isLoading)
                Text("PNG · JPEG · GIF").foregroundStyle(appearance.secondary).font(.system(size: 11))
                if reduceMotion {
                    Text("Reduce Motion is on: effects stay still.")
                        .font(.system(size: 11)).foregroundStyle(appearance.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } right: {
            VStack(alignment: .leading, spacing: 7) {
                Text("Image effect")
                DeepSegments(title: "Image effect",
                    selection: Binding(get: { identity.effect }, set: { identity.selectEffect($0) }),
                    options: IdentityEffect.allCases.map { ($0, $0.title) })
                    .help(identity.effect.detail)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Effect strength")
                        Spacer()
                        Text("\(Int((identity.effectStrength * 100).rounded()))%")
                            .monospacedDigit().foregroundStyle(appearance.secondary)
                    }
                    .font(.system(size: 11))
                    Slider(value: Binding(get: { identity.effectStrength }, set: { identity.setEffectStrength($0) }), in: 0...1)
                        .accessibilityLabel("Image effect strength")
                }
            }
        }
    }
}

private struct DeepVisualSettings: View {
    @ObservedObject var controller: AudioVisualController
    let showsMedia: Bool
    @Environment(\.surfaceAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            DeepSegments(title: "Visual", selection: $controller.style,
                         options: VisualStyle.allCases.map { ($0, $0.title) },
                         disabled: controller.enabled ? [] : Set(VisualStyle.allCases))
            controls
        }
    }

    private var controls: some View {
        DeepColumns {
            VStack(alignment: .leading, spacing: showsLyrics ? 2 : 12) {
                Toggle("Audio-reactive visual", isOn: Binding(get: { controller.enabled }, set: { value in
                    if value != controller.enabled { controller.toggle() }
                }))
                .toggleStyle(DeepSwitchStyle())
                if showsLyrics { lyricsSwitch } else if let note { status(note) }
            }
        } right: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text("Intensity")
                    Spacer()
                    Text("\(Int((controller.strength * 100).rounded()))%")
                        .monospacedDigit().foregroundStyle(appearance.secondary)
                }
                Slider(value: $controller.strength, in: 0...1).accessibilityLabel("Visual intensity")
                // The second switch takes the left column's free line, so the note moves here.
                if showsLyrics, let note { status(note).lineLimit(1).minimumScaleFactor(0.8) }
            }
        }
    }

    private var showsLyrics: Bool { controller.style == .press }

    private var note: String? {
        if reduceMotion { return "Reduce Motion is on in macOS settings." }
        return showsMedia ? controller.diagnostic : "Switch to Now Playing to preview."
    }

    private var lyricsSwitch: some View {
        Toggle(isOn: $controller.addsLyrics) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("Add lyrics")
                Text(lyricsNote).font(.system(size: 11)).foregroundStyle(appearance.secondary)
            }
        }
        .toggleStyle(DeepSwitchStyle())
        .disabled(!controller.enabled)
        .help("Sends the track's title, artist, album and length to lrclib.net and shows the words it returns.")
    }

    /// Names the server even before the switch is on: this is SPIKE's only network request.
    private var lyricsNote: String {
        guard controller.addsLyrics, controller.enabled, showsMedia, !reduceMotion else { return "asks lrclib.net" }
        return switch controller.lyrics {
        case .missing: "none for this track"
        case .failed: "no answer, will retry"
        case .found, nil: "from lrclib.net"
        }
    }

    private func status(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(appearance.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// Small, local styles for Deep; no preference or controller state lives here.
private func deepControlFill(_ amount: Float, appearance: SurfaceAppearance) -> Color {
    // These fills sit only behind primary ink; keep its contrast without flattening
    // the track to protect secondary text that is outside the control.
    if !appearance.isGlass && !appearance.isTransparent {
        let mixed = SurfaceAppearance.mix(appearance.groundRGB, appearance.inkRGB, amount)
        if SurfaceAppearance.contrast(appearance.inkRGB, mixed) < 4.5 {
            return appearance.fill(amount)
        }
    }
    return appearance.primary.opacity(Double(amount))
}

private struct DeepColumns<Left: View, Right: View>: View {
    @Environment(\.surfaceAppearance) private var appearance
    @ViewBuilder var left: () -> Left
    @ViewBuilder var right: () -> Right

    var body: some View {
        HStack(alignment: .top, spacing: 40) {
            left().frame(maxWidth: .infinity, alignment: .topLeading)
            right().frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .overlay {
            Rectangle().fill(appearance.primary.opacity(0.10))
                .frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
        }
    }
}

private struct DeepSegments<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(Value, String)]
    var disabled: Set<Value> = []
    var height: CGFloat = 24
    @Environment(\.surfaceAppearance) private var appearance

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options.indices, id: \.self) { index in
                let option = options[index]
                Button { selection = option.0 } label: {
                    Text(option.1).lineLimit(1).minimumScaleFactor(0.85)
                        .frame(maxWidth: .infinity).frame(height: height)
                }
                .buttonStyle(DeepControlStyle(selected: selection == option.0, radius: 11))
                .disabled(disabled.contains(option.0))
                .accessibilityAddTraits(selection == option.0 ? .isSelected : [])
                if index < options.count - 1 {
                    Rectangle().fill(appearance.primary.opacity(0.12))
                        .frame(width: 1, height: 14)
                        .opacity(selection == option.0 || selection == options[index + 1].0 ? 0 : 1)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(2)
        .background(deepControlFill(appearance.isGlass ? 0.10 : 0.06, appearance: appearance),
                    in: RoundedRectangle(cornerRadius: 13))
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

private struct DeepResetButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "arrow.counterclockwise").font(.system(size: 12))
                .frame(width: 28, height: 28)
        }
        .buttonStyle(DeepControlStyle())
        .accessibilityLabel(title).help(title)
    }
}

private struct DeepSwitchStyle: ToggleStyle {
    var labelHidden = false
    func makeBody(configuration: Configuration) -> some View {
        DeepSwitchBody(configuration: configuration, labelHidden: labelHidden)
    }
}

private struct DeepSwitchBody: View {
    let configuration: ToggleStyleConfiguration
    var labelHidden = false
    @Environment(\.surfaceAppearance) private var appearance
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                if !labelHidden {
                    configuration.label.lineLimit(1).minimumScaleFactor(0.9)
                    Spacer(minLength: 0)
                }
                Capsule().fill(appearance.primary.opacity(configuration.isOn
                    ? (appearance.isGlass ? 0.55 : 0.30) : 0.14))
                    .frame(width: 36, height: 21)
                    .overlay {
                        Circle().fill(.white).frame(width: 17, height: 17)
                            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                            .offset(x: configuration.isOn ? 7.5 : -7.5)
                    }
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: configuration.isOn)
            }
            .frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(DeepControlStyle())
    }
}

private struct DeepControlStyle: ButtonStyle {
    var selected = false
    var filled = false
    var radius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        DeepControlBody(configuration: configuration, selected: selected, filled: filled, radius: radius)
    }
}

private struct DeepControlBody: View {
    let configuration: ButtonStyle.Configuration
    let selected: Bool
    let filled: Bool
    let radius: CGFloat
    @Environment(\.surfaceAppearance) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    private var selectionFill: Color {
        // In light glass a 40% white pill disappears on a white window.
        let amount: Float = colorScheme == .dark ? (appearance.isGlass ? 0.26 : 0.18) : (appearance.isGlass ? 0.90 : 0.40)
        if !appearance.isGlass {
            let mixed = SurfaceAppearance.mix(appearance.groundRGB, SIMD3(repeating: 1), amount)
            if SurfaceAppearance.contrast(appearance.inkRGB, mixed) < 4.5 {
                return appearance.oppositeInk.opacity(0.20)
            }
        }
        return .white.opacity(Double(amount))
    }

    var body: some View {
        configuration.label
            .foregroundStyle(isEnabled ? appearance.primary : appearance.muted)
            .contentShape(Rectangle())
            .background {
                let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
                if selected {
                    shape.fill(selectionFill)
                        .shadow(color: .black.opacity(appearance.isGlass ? 0.20 : 0), radius: 1.5, y: 0.5)
                        .overlay(shape.strokeBorder(appearance.primary.opacity(0.06)))
                } else {
                    shape.fill(deepControlFill(isEnabled && configuration.isPressed ? 0.14
                        : isEnabled && hovering ? 0.09 : filled ? 0.06 : 0, appearance: appearance))
                }
            }
            .opacity(isEnabled ? 1 : 0.45)
            .scaleEffect(isEnabled && configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .onHover { hovering = $0 }
    }
}
