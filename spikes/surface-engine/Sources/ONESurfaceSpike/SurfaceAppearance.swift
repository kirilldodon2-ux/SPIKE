import AppKit
import SwiftUI

enum SurfaceMaterial: String, Sendable {
    case solid, glass
}

/// Native Liquid Glass knobs. They only affect the glass material; the defaults are the
/// original look (regular, untinted, no veil).
struct SurfaceGlassSettings: Equatable, Sendable {
    var isClear = false
    /// Strength of the SPIKE colour tint, 0...1.
    var tint: Double = 0
    /// Window-colour veil over the glass for legibility, 0...maxDepth.
    var depth: Double = 0
    static let standard = SurfaceGlassSettings()
    static let maxDepth = 0.4
    /// Tint and depth back to none. Clear or frosted is a separate choice and stays.
    var resettingSliders: SurfaceGlassSettings { SurfaceGlassSettings(isClear: isClear) }

    private static let clearKey = "surface.glass.clear"
    private static let tintKey = "surface.glass.tint"
    private static let depthKey = "surface.glass.depth"
    // Retired knob from an unreleased build; removed on the next save.
    private static let interactiveKey = "surface.glass.interactive"

    static func load(from defaults: UserDefaults) -> SurfaceGlassSettings {
        var value = SurfaceGlassSettings()
        value.isClear = defaults.bool(forKey: clearKey)
        if let tint = defaults.object(forKey: tintKey) as? Double, tint.isFinite {
            value.tint = min(1, max(0, tint))
        }
        if let depth = defaults.object(forKey: depthKey) as? Double, depth.isFinite {
            value.depth = min(maxDepth, max(0, depth))
        }
        return value
    }
    func save(to defaults: UserDefaults) {
        if isClear { defaults.set(true, forKey: Self.clearKey) } else { defaults.removeObject(forKey: Self.clearKey) }
        defaults.removeObject(forKey: Self.interactiveKey)
        if tint > 0 { defaults.set(tint, forKey: Self.tintKey) } else { defaults.removeObject(forKey: Self.tintKey) }
        if depth > 0 { defaults.set(depth, forKey: Self.depthKey) } else { defaults.removeObject(forKey: Self.depthKey) }
    }
}

/// AppKit resolves dynamic colours on main; rendering receives only value types.
struct SurfaceSystemColors: Equatable, Sendable {
    let background: SIMD3<Float>
    let primary: SIMD3<Float>
    let secondary: SIMD3<Float>
    let muted: SIMD3<Float>
    let accent: SIMD3<Float>

    @MainActor static func resolve(for appearance: NSAppearance) -> SurfaceSystemColors? {
        var result: SurfaceSystemColors?
        appearance.performAsCurrentDrawingAppearance {
            func rgba(_ color: NSColor) -> SIMD4<Float>? {
                guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
                let values = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent, rgb.alphaComponent]
                guard values.allSatisfy(\.isFinite) else { return nil }
                let v = values.map { Float(min(1, max(0, $0))) }
                return SIMD4(v[0], v[1], v[2], v[3])
            }
            guard let window = rgba(.windowBackgroundColor), let label = rgba(.labelColor),
                  let secondary = rgba(.secondaryLabelColor), let muted = rgba(.tertiaryLabelColor),
                  let accent = rgba(.controlAccentColor) else { return }
            let background = SIMD3(window.x, window.y, window.z)
            func overWindow(_ color: SIMD4<Float>) -> SIMD3<Float> {
                SurfaceAppearance.mix(background, SIMD3(color.x, color.y, color.z), color.w)
            }
            result = SurfaceSystemColors(background: background, primary: overWindow(label),
                secondary: overWindow(secondary), muted: overWindow(muted), accent: overWindow(accent))
        }
        return result
    }
}

/// Saved colour settings and an independent material; media keep their opacity.
struct SurfaceAppearance: Equatable, Sendable {
    let backgroundRGB: SIMD3<Float>
    var isTransparent = false
    var isRainbow = false
    var opacity: Double = 0.35
    var material: SurfaceMaterial = .solid
    var glass = SurfaceGlassSettings.standard
    var usesSystemColors = false
    // Resolved only on the view's copy. Saved RGB/Rainbow are never replaced.
    private var systemColors: SurfaceSystemColors?
    // Theme behind the glass, also known only to the view's copy.
    private var themeIsDark = false
    static let black = SurfaceAppearance(backgroundRGB: .zero)
    private static let defaultsKey = "surface.background.sRGB"
    private static let transparencyKey = "surface.background.transparent"
    private static let opacityKey = "surface.background.opacity"
    private static let rainbowKey = "surface.background.rainbow"
    private static let materialKey = "surface.material"
    private static let systemColorsKey = "surface.colors.system"

    // Bright stops keep one dark foreground readable across the whole gradient.
    static let rainbowRGB: [SIMD3<Float>] = [
        SIMD3(1, 0.42, 0.54), SIMD3(1, 0.67, 0.35), SIMD3(0.98, 0.88, 0.40),
        SIMD3(0.42, 0.84, 0.58), SIMD3(0.34, 0.76, 0.96), SIMD3(0.68, 0.54, 0.98),
        SIMD3(0.96, 0.47, 0.80)
    ]
    private static let rainbowReference: SIMD3<Float> = rainbowSamples.min {
        ArtworkPalette.luminance($0) < ArtworkPalette.luminance($1)
    }!
    private static var rainbowSamples: [SIMD3<Float>] {
        (0..<(rainbowRGB.count - 1)).flatMap { index in
            (0...100).map { mix(rainbowRGB[index], rainbowRGB[index + 1], Float($0) / 100) }
        }
    }
    var isGlass: Bool { material == .glass }
    /// Glass is tinted with the saved colour; the system palette belongs to the solid surface.
    private var palette: SurfaceSystemColors? { isGlass ? nil : systemColors }
    var hasSystemPalette: Bool { palette != nil }
    private var rendersRainbow: Bool { isRainbow && !hasSystemPalette }
    /// Estimated colour of the glass itself: the theme's window colour, the tint over it, then the
    /// veil. A strong tint can make light glass dark or dark glass light, and the ink must follow.
    private func glassSurface(dark: Bool) -> SIMD3<Float> {
        let base = SIMD3<Float>(repeating: dark ? 0.118 : 1)
        let tinted = Self.mix(base, isRainbow ? Self.rainbowRGB[5] : backgroundRGB, Float(glass.tint))
        return Self.mix(tinted, base, Float(glass.depth))
    }
    private var glassIsDark: Bool { Self.prefersWhite(on: glassSurface(dark: themeIsDark)) }
    private static func prefersWhite(on rgb: SIMD3<Float>) -> Bool {
        contrast(SIMD3(repeating: 1), rgb) >= contrast(.zero, rgb)
    }
    /// Untinted glass keeps the system's own ink; a tint needs ink chosen against the result.
    private var usesSystemInk: Bool { isGlass && glass.tint == 0 }
    /// What actually lies under text and controls.
    var groundRGB: SIMD3<Float> { isGlass ? glassSurface(dark: glassIsDark) : contrastRGB }
    var usesLightText: Bool { Self.prefersWhite(on: groundRGB) }

    /// The solid colour, even in glass. ASCII Flow reads this pair and must keep its look
    /// (owner's request, 2026-12-27); text and controls use `groundRGB`.
    var contrastRGB: SIMD3<Float> {
        systemColors?.background ?? (rendersRainbow && !isGlass ? Self.rainbowReference : backgroundRGB)
    }
    var needsClearCanvas: Bool { isGlass || isTransparent || rendersRainbow }

    var usesLightInk: Bool { Self.prefersWhite(on: contrastRGB) }
    var inkRGB: SIMD3<Float> { palette?.primary ?? (usesLightText ? SIMD3(repeating: 1) : .zero) }
    var secondaryRGB: SIMD3<Float> { palette?.secondary ?? readable(Self.mix(groundRGB, inkRGB, 0.60)) }
    var mutedRGB: SIMD3<Float> { palette?.muted ?? readable(Self.mix(groundRGB, inkRGB, 0.35), minimum: 3) }
    var headerRGB: SIMD3<Float> { palette?.primary ?? readable(Self.mix(groundRGB, inkRGB, 0.90)) }
    var surface: Color { Self.color(groundRGB).opacity(isTransparent ? opacity : 1) }
    @ViewBuilder var background: some View {
        if rendersRainbow {
            RainbowSurfaceBackground(colors: Self.rainbowRGB.map(Self.color))
                .opacity(isTransparent ? opacity : 1)
        } else { surface }
    }
    var primary: Color { usesSystemInk ? .primary : Self.color(inkRGB) }
    // Over clear glass the system's secondary ink is too faint next to text from other windows.
    var secondary: Color { usesSystemInk ? (glass.isClear ? .primary.opacity(0.74) : .secondary) : Self.color(secondaryRGB) }
    var muted: Color { usesSystemInk ? (glass.isClear ? .primary.opacity(0.52) : .secondary.opacity(0.7)) : Self.color(mutedRGB) }
    var header: Color { usesSystemInk ? .primary.opacity(0.9) : Self.color(headerRGB) }
    var accent: Color { isGlass ? .accentColor : Self.color(palette?.accent ?? readable(SIMD3(0, 0.82, 0.9))) }
    var recording: Color { isGlass ? .red : Self.color(readable(SIMD3(1, 0.23, 0.19))) }
    var oppositeInk: Color { usesLightText ? .black : .white }
    /// What actually lies under the ink, without transparency.
    var opaqueSurface: Color { Self.color(groundRGB) }
    var inkOutline: Color { isGlass ? Color(nsColor: .windowBackgroundColor) : oppositeInk }
    /// The SPIKE colour used to tint glass, independent of transparency.
    var tintColor: Color { Self.color(isRainbow ? Self.rainbowRGB[5] : backgroundRGB) }
    var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(backgroundRGB.x), green: CGFloat(backgroundRGB.y),
                blue: CGFloat(backgroundRGB.z), alpha: isTransparent ? opacity : 1)
    }

    /// Limit state fills near middle grey so even pressed controls keep legible ink.
    func fillRGB(_ amount: Float) -> SIMD3<Float> {
        let backgroundRGB = groundRGB
        let secondary = secondaryRGB
        let requested = Self.mix(backgroundRGB, inkRGB, amount)
        guard Self.contrast(secondary, requested) < 4.5 else { return requested }
        var low: Float = 0, high = amount
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if Self.contrast(secondary, Self.mix(backgroundRGB, inkRGB, mid)) >= 4.5 { low = mid }
            else { high = mid }
        }
        return Self.mix(backgroundRGB, inkRGB, low)
    }
    func fill(_ amount: Float) -> Color {
        if isGlass || hasSystemPalette { return primary.opacity(Double(amount)) }
        let rgb = fillRGB(amount)
        guard needsClearCanvas else { return Self.color(rgb) }
        return primary.opacity(Double(fillAlpha(amount)))
    }
    private func fillAlpha(_ amount: Float) -> Float {
        // An opaque fill would cover the gradient or leave tiles on a clear surface.
        let rgb = fillRGB(amount)
        let delta = inkRGB - groundRGB
        let index = (0..<3).max { abs(delta[$0]) < abs(delta[$1]) }!
        let fraction = (rgb[index] - groundRGB[index]) / delta[index]
        return max(0, min(1, fraction))
    }

    func opaqueFallback(_ required: Bool, glassAvailable: Bool = true) -> SurfaceAppearance {
        var value = self
        if required { value.isTransparent = false }
        if required || !glassAvailable { value.material = .solid }
        return value
    }

    func resolvingSystemColors(_ colors: SurfaceSystemColors?) -> SurfaceAppearance {
        var value = self
        value.systemColors = usesSystemColors ? colors : nil
        return value
    }

    func resolvingTheme(dark: Bool) -> SurfaceAppearance {
        var value = self
        value.themeIsDark = dark
        return value
    }

    func resettingColor() -> SurfaceAppearance {
        var value = Self.black
        value.material = material
        value.glass = glass
        return value
    }

    func pressOpacity(_ requested: Double, on background: SIMD3<Float>? = nil,
                      ink: SIMD3<Float>? = nil) -> Double {
        if isGlass { return requested }
        let background = background ?? groundRGB, ink = ink ?? inkRGB
        var low = Float(requested), high: Float = 1
        if Self.contrast(Self.mix(background, ink, low), background) >= 4.5 { return requested }
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if Self.contrast(Self.mix(background, ink, mid), background) >= 4.5 { high = mid }
            else { low = mid }
        }
        return Double(high)
    }

    private func readable(_ candidate: SIMD3<Float>, minimum: Float = 4.5) -> SIMD3<Float> {
        let backgroundRGB = groundRGB
        if Self.contrast(candidate, backgroundRGB) >= minimum { return candidate }
        var low: Float = 0, high: Float = 1
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if Self.contrast(Self.mix(candidate, inkRGB, mid), backgroundRGB) >= minimum { high = mid }
            else { low = mid }
        }
        return Self.mix(candidate, inkRGB, high)
    }

    static func contrast(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        let first = ArtworkPalette.luminance(a), second = ArtworkPalette.luminance(b)
        return (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }
    static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ amount: Float) -> SIMD3<Float> {
        a + (b - a) * amount
    }
    private static func color(_ rgb: SIMD3<Float>) -> Color {
        Color(.sRGB, red: Double(rgb.x), green: Double(rgb.y), blue: Double(rgb.z), opacity: 1)
    }

    @MainActor init?(color: NSColor, preserving previous: SurfaceAppearance) {
        guard let rgb = color.usingColorSpace(.sRGB) else { return nil }
        let components = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map(Double.init)
        guard components.allSatisfy(\.isFinite) else { return nil }
        self.init(components: components.map { min(1, max(0, $0)) })
        material = previous.material
        glass = previous.glass
        isTransparent = previous.isTransparent
        // Opacity changes keep Rainbow; choosing a different RGB returns to flat colour.
        isRainbow = previous.isRainbow && (0..<3).allSatisfy {
            abs(backgroundRGB[$0] - previous.backgroundRGB[$0]) < 0.00001
        }
        opacity = isTransparent ? min(1, max(0, Double(rgb.alphaComponent))) : previous.opacity
    }
    init(backgroundRGB: SIMD3<Float>, isTransparent: Bool = false, opacity: Double = 0.35,
         isRainbow: Bool = false) {
        self.backgroundRGB = backgroundRGB
        self.isTransparent = isTransparent
        self.opacity = opacity
        self.isRainbow = isRainbow
    }
    private init?(components: [Double]) {
        guard components.count == 3, components.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return nil }
        backgroundRGB = SIMD3(Float(components[0]), Float(components[1]), Float(components[2]))
    }
    static func load(from defaults: UserDefaults = .standard) -> SurfaceAppearance {
        var appearance = SurfaceAppearance.black
        if let values = defaults.array(forKey: defaultsKey) as? [Double],
           let decoded = SurfaceAppearance(components: values) {
            appearance = decoded
        }
        if let raw = defaults.string(forKey: materialKey), let material = SurfaceMaterial(rawValue: raw) {
            appearance.material = material
        }
        appearance.glass = SurfaceGlassSettings.load(from: defaults)
        appearance.isTransparent = defaults.bool(forKey: transparencyKey)
        appearance.isRainbow = defaults.bool(forKey: rainbowKey)
        appearance.usesSystemColors = defaults.bool(forKey: systemColorsKey)
        if let value = defaults.object(forKey: opacityKey) as? Double, value.isFinite, (0...1).contains(value) {
            appearance.opacity = value
        }
        return appearance
    }
    func save(to defaults: UserDefaults = .standard) {
        if usesSystemColors { defaults.set(true, forKey: Self.systemColorsKey) }
        else { defaults.removeObject(forKey: Self.systemColorsKey) }
        glass.save(to: defaults)
        if material == .solid { defaults.removeObject(forKey: Self.materialKey) }
        else { defaults.set(material.rawValue, forKey: Self.materialKey) }
        if backgroundRGB == .zero { defaults.removeObject(forKey: Self.defaultsKey) }
        else { defaults.set([Double(backgroundRGB.x), Double(backgroundRGB.y), Double(backgroundRGB.z)],
                            forKey: Self.defaultsKey) }
        if isTransparent { defaults.set(true, forKey: Self.transparencyKey) }
        else { defaults.removeObject(forKey: Self.transparencyKey) }
        if isRainbow { defaults.set(true, forKey: Self.rainbowKey) }
        else { defaults.removeObject(forKey: Self.rainbowKey) }
        if opacity != 0.35 { defaults.set(opacity, forKey: Self.opacityKey) }
        else { defaults.removeObject(forKey: Self.opacityKey) }
    }

    @MainActor static func check() {
        // Include the white/black crossover and saturated colours, not just extremes.
        for r in 0...10 { for g in 0...10 { for b in 0...10 {
            let appearance = SurfaceAppearance(backgroundRGB: SIMD3(Float(r), Float(g), Float(b)) / 10)
            for ink in [appearance.inkRGB, appearance.secondaryRGB, appearance.headerRGB] {
                precondition(contrast(ink, appearance.backgroundRGB) >= 4.499)
            }
            precondition(contrast(appearance.mutedRGB, appearance.backgroundRGB) >= 2.999)
            for amount: Float in [0.06, 0.10, 0.16, 0.22] {
                precondition(contrast(appearance.inkRGB, appearance.fillRGB(amount)) >= 4.499)
                precondition(contrast(appearance.secondaryRGB, appearance.fillRGB(amount)) >= 4.499)
            }
        } } }
        let suite = "local.one.appearance-check.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let selected = SurfaceAppearance(backgroundRGB: SIMD3(0.23, 0.55, 0.8))
        selected.save(to: defaults)
        precondition(load(from: defaults) == selected)
        var system = selected
        system.usesSystemColors = true
        system.isRainbow = true
        system.save(to: defaults)
        precondition(load(from: defaults) == system,
            "System colour choice must survive reload without replacing the manual palette")
        let light = SurfaceSystemColors.resolve(for: NSAppearance(named: .aqua)!)!
        let dark = SurfaceSystemColors.resolve(for: NSAppearance(named: .darkAqua)!)!
        precondition(ArtworkPalette.luminance(light.background) > ArtworkPalette.luminance(dark.background))
        for colors in [light, dark] {
            let resolved = system.resolvingSystemColors(colors)
            precondition(resolved.backgroundRGB == selected.backgroundRGB && resolved.isRainbow)
            precondition(resolved.contrastRGB == colors.background && resolved.inkRGB == colors.primary)
            precondition(resolved.secondaryRGB == colors.secondary && resolved.mutedRGB == colors.muted)
            precondition(Self.contrast(resolved.inkRGB, resolved.contrastRGB) >= 4.5)
            precondition(!resolved.needsClearCanvas, "Saved Rainbow must not cover the system palette")
            resolved.save(to: defaults)
            precondition(load(from: defaults) == system, "Resolved colours must not leak into preferences")
            var returned = system
            returned.usesSystemColors = false
            precondition(returned.resolvingSystemColors(colors).contrastRGB == Self.rainbowReference)
            precondition(!returned.resolvingSystemColors(colors).hasSystemPalette)
            precondition(resolved.opaqueFallback(true).usesSystemColors)
            precondition(!resolved.resettingColor().usesSystemColors)
        }
        precondition(!system.resolvingSystemColors(nil).hasSystemPalette)
        selected.save(to: defaults)
        var glass = selected
        glass.material = .glass
        glass.save(to: defaults)
        precondition(load(from: defaults) == glass, "Glass selection must survive reload without losing RGB")
        precondition(glass.needsClearCanvas, "Glass must not be covered by an opaque Metal stage")
        precondition(SurfaceAppearance(color: .white, preserving: glass)?.material == .glass)
        precondition(glass.resettingColor().material == .glass)
        var tuned = glass
        tuned.glass = SurfaceGlassSettings(isClear: true, tint: 0.4, depth: 0.2)
        tuned.save(to: defaults)
        precondition(load(from: defaults).glass == tuned.glass, "Glass settings must persist")
        precondition(tuned.resettingColor().glass == tuned.glass, "Colour reset keeps glass settings")
        precondition(tuned.glass.resettingSliders == SurfaceGlassSettings(isClear: true),
                     "Resetting tint and depth must not switch clear glass off")
        var systemGlass = tuned
        systemGlass.usesSystemColors = true
        precondition(SurfaceAppearance(color: .red, preserving: systemGlass)?.usesSystemColors == false,
                     "Choosing a colour is the way out of System colours in glass")
        checkGlassInk()
        tuned.glass = .standard
        tuned.save(to: defaults)
        precondition(load(from: defaults).glass == .standard)
        precondition(glass.resettingColor().backgroundRGB == .zero)
        glass.isTransparent = true
        glass.isRainbow = true
        glass.opacity = 0.72
        glass.save(to: defaults)
        let fallback = glass.opaqueFallback(true)
        precondition(fallback.material == .solid && !fallback.isTransparent && fallback.isRainbow)
        precondition(load(from: defaults) == glass, "Accessibility fallback must not overwrite preferences")
        precondition(glass.opaqueFallback(false, glassAvailable: false).material == .solid)
        precondition(glass.opaqueFallback(false).material == .glass)
        var returned = glass
        returned.material = .solid
        precondition(returned.backgroundRGB == selected.backgroundRGB && returned.isRainbow
                     && returned.isTransparent && returned.opacity == 0.72)
        defaults.set([Double.nan, 0, 0], forKey: defaultsKey)
        precondition(load(from: defaults).material == .glass, "Invalid RGB must not reset material")
        defaults.set("unknown", forKey: materialKey)
        precondition(load(from: defaults).material == .solid)
        var clear = SurfaceAppearance(backgroundRGB: .zero, isTransparent: true, opacity: 0)
        clear.save(to: defaults)
        precondition(load(from: defaults) == clear)
        clear.opacity = 0.72
        clear.save(to: defaults)
        precondition(load(from: defaults) == clear)
        precondition(!clear.opaqueFallback(true).isTransparent && clear.isTransparent)
        var rainbow = SurfaceAppearance(backgroundRGB: selected.backgroundRGB, isTransparent: true,
                                        opacity: 0.72, isRainbow: true)
        rainbow.save(to: defaults)
        precondition(load(from: defaults) == rainbow)
        precondition(rainbow.needsClearCanvas && !rainbow.usesLightInk)
        let changedAlpha = NSColor(srgbRed: CGFloat(rainbow.backgroundRGB.x),
            green: CGFloat(rainbow.backgroundRGB.y), blue: CGFloat(rainbow.backgroundRGB.z), alpha: 0.2)
        precondition(SurfaceAppearance(color: changedAlpha, preserving: rainbow)?.isRainbow == true)
        precondition(SurfaceAppearance(color: .white, preserving: rainbow)?.isRainbow == false)
        for background in rainbowSamples {
            for ink in [rainbow.inkRGB, rainbow.secondaryRGB, rainbow.headerRGB] {
                precondition(contrast(ink, background) >= 4.499)
            }
            precondition(contrast(rainbow.mutedRGB, background) >= 2.999)
            for amount: Float in [0.06, 0.10, 0.16, 0.22] {
                // Rainbow state fills are dark translucent overlays, not flat tiles.
                let fill = mix(background, rainbow.inkRGB, rainbow.fillAlpha(amount))
                precondition(contrast(rainbow.inkRGB, fill) >= 4.499)
                precondition(contrast(rainbow.secondaryRGB, fill) >= 4.499)
            }
        }
        rainbow.isRainbow = false
        precondition(rainbow.backgroundRGB == selected.backgroundRGB)
        defaults.set(Double.nan, forKey: opacityKey)
        precondition(load(from: defaults).opacity == 0.35)
        black.save(to: defaults)
        precondition(load(from: defaults) == .black)
        for invalid: [Double] in [[1], [1, 2, 3], [-1, 0, 0], [.nan, 0, 0]] {
            defaults.set(invalid, forKey: defaultsKey)
            precondition(load(from: defaults) == .black)
        }
        print("Appearance checks passed: 1,331 solid backgrounds + 606 rainbow samples, readable fills, persistence/reset/fallback, picker transitions and independent Glass preference")
        print("System colours passed: AppKit light/dark palette, label contrast, saved source/manual/Rainbow, fallback/reset and resolved-copy persistence isolation")
    }
}

/// Glass must obey the same rule as the solid surface: ink stays readable for any tint.
private func checkGlassInk() {
    let white = SIMD3<Float>(repeating: 1)
    func glass(_ rgb: SIMD3<Float>, tint: Double, depth: Double = 0, clear: Bool = false,
               dark: Bool) -> SurfaceAppearance {
        var value = SurfaceAppearance(backgroundRGB: rgb)
        value.material = .glass
        value.glass = SurfaceGlassSettings(isClear: clear, tint: tint, depth: depth)
        return value.resolvingTheme(dark: dark)
    }
    precondition(!glass(.zero, tint: 0, dark: false).usesLightText && glass(.zero, tint: 0, dark: true).usesLightText,
                 "Untinted glass follows the theme, not the saved colour")
    for dark in [false, true] {
        let value = glass(SIMD3(0.2, 0.4, 0.6), tint: 0.84, dark: dark)
        precondition(value.contrastRGB == SIMD3(0.2, 0.4, 0.6), "ASCII Flow must keep its look in glass")
    }
    precondition(glass(.zero, tint: 0.84, dark: false).usesLightText, "Black glass needs white text in the light theme")
    precondition(!glass(white, tint: 0.84, dark: true).usesLightText, "White glass needs black text in the dark theme")
    for r in 0...4 { for g in 0...4 { for b in 0...4 { for step in 1...10 {
        let rgb = SIMD3(Float(r), Float(g), Float(b)) / 4
        for depth in [0, 0.4] { for clear in [false, true] { for dark in [false, true] {
            let value = glass(rgb, tint: Double(step) / 10, depth: depth, clear: clear, dark: dark)
            for ink in [value.inkRGB, value.secondaryRGB, value.headerRGB] {
                precondition(SurfaceAppearance.contrast(ink, value.groundRGB) >= 4.499,
                             "Tinted glass ink must contrast with the tinted surface")
            }
            precondition(SurfaceAppearance.contrast(value.mutedRGB, value.groundRGB) >= 2.999)
        } } }
    } } } }
    print("Glass ink checks passed: 10,000 tinted combinations in both themes")
}

/// Its timeline only redraws the decorative background, never publishes app state.
private struct RainbowSurfaceBackground: View {
    let colors: [Color]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20)) { timeline in
                    let phase = timeline.date.timeIntervalSinceReferenceDate * 2 * .pi / 18
                    let drift = 0.18 * sin(phase)
                    let tilt = 0.15 * cos(phase)
                    LinearGradient(colors: colors,
                        startPoint: UnitPoint(x: drift - 0.10, y: 0.5 - tilt),
                        endPoint: UnitPoint(x: 1.10 + drift, y: 0.5 + tilt))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct SurfaceAppearanceKey: EnvironmentKey {
    static let defaultValue = SurfaceAppearance.black
}
extension EnvironmentValues {
    var surfaceAppearance: SurfaceAppearance {
        get { self[SurfaceAppearanceKey.self] }
        set { self[SurfaceAppearanceKey.self] = newValue }
    }
}

/// A small opposite-colour halo helps foreground over unblurred desktop content.
/// It is not a measurement of the windows behind SPIKE.
private struct SurfaceInkLegibility: ViewModifier {
    @Environment(\.surfaceAppearance) private var appearance
    func body(content: Content) -> some View {
        let clearGlass = appearance.isGlass && appearance.glass.isClear
        let needsHalo = (appearance.isTransparent && !appearance.isGlass) || clearGlass
        // Glass ink follows the system scheme, so its halo uses the adaptive window colour.
        let halo = appearance.inkOutline
        content.shadow(color: needsHalo ? halo.opacity(0.8) : .clear,
                       radius: needsHalo ? (clearGlass ? 1.2 : 0.8) : 0)
    }
}
extension View {
    func surfaceInkLegibility() -> some View { modifier(SurfaceInkLegibility()) }
}
