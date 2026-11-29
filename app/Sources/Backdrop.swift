import CoreImage
import PhotosUI
import SwiftUI
import UIKit

/// The photo behind the home screen. The user picks it in Settings: iOS does not let an app
/// see the wallpaper of the device. Only a small, blurred copy is kept, in the app's own
/// folder; the photo itself is not. Without a photo a sky of plain colour stands there.
final class Backdrop: ObservableObject {
    static let shared = Backdrop()

    @Published private(set) var image: UIImage?

    /// A run for pictures neither reads nor writes the real file.
    private let ephemeral: Bool

    private static var file: URL? {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return folder?.appendingPathComponent("home-backdrop.jpg")
    }

    private init() {
        let env = ProcessInfo.processInfo.environment
        ephemeral = env.keys.contains { $0.hasPrefix("TN5250_") }
        if ephemeral {
            // TN5250_UITEST_BACKDROP puts a sample behind the home screen (pictures in CI).
            if env["TN5250_UITEST_BACKDROP"] != nil {
                image = Backdrop.prepared(Backdrop.sample())
            }
            return
        }
        if let url = Backdrop.file, let data = try? Data(contentsOf: url) {
            image = UIImage(data: data)
        }
    }

    /// Takes a picked photo: done(false) when it is not a picture.
    func set(_ data: Data, done: @escaping (Bool) -> Void) {
        let keep = !ephemeral
        DispatchQueue.global(qos: .userInitiated).async {
            guard let photo = UIImage(data: data) else {
                DispatchQueue.main.async { done(false) }
                return
            }
            let blurred = Backdrop.prepared(photo)
            if keep, let url = Backdrop.file, let jpeg = blurred.jpegData(compressionQuality: 0.82) {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? jpeg.write(to: url, options: .atomic)
            }
            DispatchQueue.main.async {
                self.image = blurred
                done(true)
            }
        }
    }

    func clear() {
        image = nil
        if !ephemeral, let url = Backdrop.file {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// A photo made small (420 points on its long side) and blurred: all the home screen needs.
    static func prepared(_ photo: UIImage) -> UIImage {
        let long = max(photo.size.width, photo.size.height, 1)
        let factor = long > 420 ? 420 / long : 1
        let size = CGSize(width: max(1, (photo.size.width * factor).rounded()),
                          height: max(1, (photo.size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            photo.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let input = CIImage(image: small) else { return small }
        let blurred = input.clampedToExtent().applyingGaussianBlur(sigma: 16).cropped(to: input.extent)
        guard let cg = CIContext().createCGImage(blurred, from: input.extent) else { return small }
        return UIImage(cgImage: cg)
    }

    /// A made-up photo for the pictures of a test run: bands of colour.
    private static func sample() -> UIImage {
        let size = CGSize(width: 300, height: 420)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let ctx = context.cgContext
            let colors: [UIColor] = [
                UIColor(red: 0.05, green: 0.12, blue: 0.30, alpha: 1),
                UIColor(red: 0.45, green: 0.15, blue: 0.50, alpha: 1),
                UIColor(red: 0.95, green: 0.45, blue: 0.25, alpha: 1),
                UIColor(red: 0.98, green: 0.80, blue: 0.40, alpha: 1),
            ]
            for (index, color) in colors.enumerated() {
                ctx.setFillColor(color.cgColor)
                ctx.fill(CGRect(x: 0, y: CGFloat(index) * 105, width: 300, height: 105))
            }
            ctx.setFillColor(UIColor(red: 0.10, green: 0.45, blue: 0.40, alpha: 1).cgColor)
            ctx.fillEllipse(in: CGRect(x: 150, y: 40, width: 220, height: 220))
        }
    }
}

/// What stands behind the home screen without a photo: the sky from above the clouds down
/// to the ground, out of focus. Nothing but colour, so nothing competes with what stands
/// in front of it.
struct SkyBackdrop: View {
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(stops: [
                    Gradient.Stop(color: Color(red: 0.06, green: 0.10, blue: 0.21), location: 0.0),
                    Gradient.Stop(color: Color(red: 0.17, green: 0.27, blue: 0.46), location: 0.28),
                    Gradient.Stop(color: Color(red: 0.45, green: 0.56, blue: 0.70), location: 0.50),
                    Gradient.Stop(color: Color(red: 0.58, green: 0.62, blue: 0.68), location: 0.58),
                    Gradient.Stop(color: Color(red: 0.27, green: 0.32, blue: 0.40), location: 0.74),
                    Gradient.Stop(color: Color(red: 0.07, green: 0.09, blue: 0.12), location: 1.0),
                ], startPoint: .top, endPoint: .bottom)
                // Haze where the clouds end, a little off the middle.
                RadialGradient(colors: [Color.white.opacity(0.20), Color.white.opacity(0.0)],
                               center: UnitPoint(x: 0.72, y: 0.54), startRadius: 4,
                               endRadius: max(geo.size.width, geo.size.height) * 0.55)
                RadialGradient(colors: [Color(red: 0.95, green: 0.72, blue: 0.50).opacity(0.14), Color.white.opacity(0.0)],
                               center: UnitPoint(x: 0.18, y: 0.60), startRadius: 4,
                               endRadius: max(geo.size.width, geo.size.height) * 0.40)
            }
        }
    }
}

/// What stands behind the home screen: the blurred photo, or the sky, under a dark veil so
/// the text in front stays readable.
struct BackdropView: View {
    @ObservedObject private var backdrop = Backdrop.shared

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let image = backdrop.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    Color.black.opacity(0.42)
                } else {
                    SkyBackdrop()
                    Color.black.opacity(0.30)
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// The rows of Settings that pick and remove the photo behind the home screen.
struct BackdropFields: View {
    @ObservedObject private var backdrop = Backdrop.shared
    @State private var picked: PhotosPickerItem?
    @State private var working = false
    @State private var failed = false

    var body: some View {
        PhotosPicker(selection: $picked, matching: .images) {
            HStack {
                Label(backdrop.image == nil ? "Choose a photo" : "Choose another photo", systemImage: "photo")
                Spacer()
                if working { ProgressView() }
            }
        }
        .onChange(of: picked) { item in
            guard let item = item else { return }
            working = true
            _ = item.loadTransferable(type: Data.self) { result in
                DispatchQueue.main.async {
                    picked = nil
                    guard case .success(let loaded) = result, let data = loaded else {
                        working = false
                        failed = true
                        return
                    }
                    backdrop.set(data) { ok in
                        working = false
                        failed = !ok
                    }
                }
            }
        }
        .alert("That photo could not be used", isPresented: $failed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Pick another one. A photo that is only in iCloud has to be loaded onto this device first.")
        }
        if backdrop.image != nil {
            Button("Remove the photo", role: .destructive) {
                backdrop.clear()
            }
        }
    }
}
