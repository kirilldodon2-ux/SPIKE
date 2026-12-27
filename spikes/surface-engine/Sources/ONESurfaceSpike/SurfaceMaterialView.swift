import SwiftUI

/// One passive native background, sharing the foreground's existing silhouette.
struct SurfaceMaterialView: View {
    let appearance: SurfaceAppearance
    let shape: UnevenRoundedRectangle
    let attachedToScreenTop: Bool

    static var glassAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    var body: some View {
        Group {
            if appearance.isGlass, #available(macOS 26.0, *) {
                GeometryReader { geometry in
                    // Put the native top rim outside the visible screen, not across it.
                    // Extending upward keeps the bottom edge and its radii in place.
                    let extensionHeight: CGFloat = attachedToScreenTop ? 12 : 0
                    let settings = appearance.glass
                    Color.clear
                        .frame(width: geometry.size.width,
                               height: geometry.size.height + extensionHeight)
                        .glassEffect(glass(settings), in: shape)
                        // Window-coloured veil: darker in Dark Mode, lighter in Light Mode. Only the
                        // user's Depth adds it. Clear glass stays plain glass with nothing under the
                        // content: no patches, sheet or built-in veil (owner's decision, 2026-12-27).
                        .overlay {
                            if settings.depth > 0 {
                                shape.fill(Color(nsColor: .windowBackgroundColor).opacity(settings.depth))
                            }
                        }
                        .offset(y: -extensionHeight)
                }
            } else {
                appearance.background
            }
        }
        // Controls follow the active look; the glass itself follows SurfacePanel's active appearance.
        .environment(\.controlActiveState, .key)
        // The background is the surface's collision plate. Marking it non-hit-testable let the
        // window server pass clicks in empty gaps through to the window underneath, for every
        // material. It sits behind all controls, so it only absorbs clicks nothing else takes.
        .accessibilityHidden(true)
    }

    @available(macOS 26.0, *)
    private func glass(_ settings: SurfaceGlassSettings) -> Glass {
        let base: Glass = settings.isClear ? .clear : .regular
        return settings.tint > 0 ? base.tint(appearance.tintColor.opacity(settings.tint)) : base
    }
}
