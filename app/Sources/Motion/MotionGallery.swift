import SwiftUI

/// A plain dark screen that shows one motion piece per `page` value so CI can
/// photograph it: "prism", "breadcrumb", "glass", "lens" or "reveal".
struct MotionGallery: View {
    let page: String

    @State private var optionA = true
    @State private var optionB = true
    @State private var optionC = false
    @State private var optionD = false
    @State private var shortTrail = ["Settings", "Keyboard", "Layout"]
    @State private var longTrail = ["Home", "Library", "Source", "Modules", "Details"]
    @State private var plateSelection: Int? = 3
    @State private var revealOpen = true

    private struct GalleryPlate: Identifiable {
        let id: Int
        let title: String
    }

    private let plates: [GalleryPlate] = [
        GalleryPlate(id: 1, title: "One"),
        GalleryPlate(id: 2, title: "Two"),
        GalleryPlate(id: 3, title: "Three"),
        GalleryPlate(id: 4, title: "Four"),
        GalleryPlate(id: 5, title: "Five"),
        GalleryPlate(id: 6, title: "Six"),
        GalleryPlate(id: 7, title: "Seven")
    ]

    init(page: String) {
        self.page = page
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            content
        }
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private var content: some View {
        switch page {
        case "prism":
            prism
        case "breadcrumb":
            breadcrumb
        case "glass":
            glass
        case "lens":
            LensLogo()
                .padding(.horizontal, 16)
        default:
            reveal
        }
    }

    private var prism: some View {
        VStack(spacing: 8) {
            Toggle(isOn: $optionA) { rowLabel("Show function keys") }
            Toggle(isOn: $optionB) { rowLabel("Haptic feedback") }
            Toggle(isOn: $optionC) { rowLabel("Auto reconnect") }
            Toggle(isOn: $optionD) { rowLabel("Keep screen awake") }
        }
        .toggleStyle(PrismToggleStyle())
        .padding(.horizontal, 16)
    }

    private func rowLabel(_ text: String) -> some View {
        return Text(verbatim: text)
            .font(.system(size: 17))
            .foregroundColor(.white)
    }

    private var breadcrumb: some View {
        VStack(alignment: .leading, spacing: 24) {
            MorphBreadcrumb(trail: shortTrail) { index in
                shortTrail = Array(shortTrail.prefix(index + 1))
            }
            MorphBreadcrumb(trail: longTrail) { index in
                longTrail = Array(longTrail.prefix(index + 1))
            }
        }
    }

    private var glass: some View {
        GlassStack(items: plates, selection: $plateSelection) { item in
            Text(verbatim: item.title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundColor(.white)
        }
        .padding(.horizontal, 16)
    }

    private var reveal: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Text(verbatim: "Page behind the reveal")
                    .foregroundColor(.white)
                Button {
                    Haptics.tap()
                    revealOpen = true
                } label: {
                    Text(verbatim: "Open menu")
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(Text(verbatim: "Open menu"))
            }
        }
        .circleReveal(isPresented: $revealOpen, origin: .bottomTrailing) {
            ZStack {
                Color(red: 0.04, green: 0.18, blue: 0.10).ignoresSafeArea()
                VStack(spacing: 16) {
                    Text(verbatim: "Menu")
                        .font(.system(size: 34, weight: .bold))
                        .foregroundColor(.white)
                    Text(verbatim: "The circle has grown over the page.")
                        .foregroundColor(Color.white.opacity(0.7))
                    Button {
                        Haptics.tap()
                        revealOpen = false
                    } label: {
                        Text(verbatim: "Close")
                            .foregroundColor(AppColors.accent)
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .accessibilityLabel(Text(verbatim: "Close menu"))
                }
            }
        }
    }
}
