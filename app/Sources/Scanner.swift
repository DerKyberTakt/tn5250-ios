import Mobile
import SwiftUI
import UIKit
import Vision
import VisionKit

/// What the terminal does after it typed a scanned code.
enum ScanAfter: String, Codable, CaseIterable, Identifiable {
    case enter, fieldExit, tab, nothing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .enter: return "Enter"
        case .fieldExit: return "Field Exit"
        case .tab: return "Tab"
        case .nothing: return "Nothing"
        }
    }

    /// The key action of the Go core, nil for nothing.
    var action: String? {
        switch self {
        case .enter: return "enter"
        case .fieldExit: return "fieldExit"
        case .tab: return "tab"
        case .nothing: return nil
        }
    }
}

/// The scanner settings as form rows: used for a connection and for the defaults.
struct ScanFields: View {
    @Binding var style: StyleSettings

    var body: some View {
        Picker("After a scan, press", selection: $style.scanAfter) {
            ForEach(ScanAfter.allCases) { item in
                Text(item.title).tag(item)
            }
        }
        Toggle("Rapid scan (the camera stays open)", isOn: $style.scanContinuous)
        Toggle("UPC-A as 12 digits", isOn: $style.scanUPC12)
    }
}

/// The camera, looking for barcodes. Each code is reported once when it comes into view.
struct BarcodeCamera: UIViewControllerRepresentable {
    var onScan: (String, String) -> Void // payload, symbology name

    func makeCoordinator() -> Coordinator {
        return Coordinator(onScan: onScan)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode()], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        try? scanner.startScanning()
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
        context.coordinator.onScan = onScan
    }

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        var onScan: (String, String) -> Void
        private var lastPayload = ""
        private var lastTime = Date.distantPast

        init(onScan: @escaping (String, String) -> Void) {
            self.onScan = onScan
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            for item in addedItems {
                guard case .barcode(let code) = item, let payload = code.payloadStringValue, !payload.isEmpty else {
                    continue
                }
                // The same code flickering in and out of view within a moment is one scan.
                let now = Date()
                if payload == lastPayload && now.timeIntervalSince(lastTime) < 1.5 { continue }
                lastPayload = payload
                lastTime = now
                onScan(payload, code.observation.symbology.rawValue)
            }
        }
    }
}

/// The scan sheet of a session: the camera, the Rapid scan switch, what was scanned, Done.
struct ScannerSheet: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @ObservedObject var model: TerminalModel
    @Environment(\.dismiss) private var dismiss
    @State private var count = 0
    @State private var last = ""
    @State private var toast = 0 // counts scans; the toast shows while it changes

    private var cameraReady: Bool {
        return DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    /// Rapid scan of this connection; a change is kept with the connection.
    private var rapid: Binding<Bool> {
        return Binding(get: { model.profile.style.scanContinuous }, set: { on in
            model.profile.style.scanContinuous = on
            if store.connections.contains(where: { $0.id == model.profile.id }) {
                store.upsert(model.profile)
            }
        })
    }

    var body: some View {
        NavigationStack {
            Group {
                if cameraReady {
                    ZStack(alignment: .bottom) {
                        BarcodeCamera(onScan: scanned)
                            .ignoresSafeArea(edges: .bottom)
                        status
                    }
                    .overlay(alignment: .top) {
                        ScanToast(trigger: toast, text: last)
                    }
                } else {
                    unavailable
                }
            }
            .navigationTitle("Scan a barcode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Toggle("Rapid scan", isOn: rapid)
                        .toggleStyle(.button)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var status: some View {
        VStack(spacing: 4) {
            if last.isEmpty {
                Text(model.profile.style.scanContinuous ? "Rapid scan: point the camera at one barcode after the other" : "Point the camera at a barcode")
                    .font(.headline)
                    .multilineTextAlignment(.center)
            } else {
                Text(verbatim: last)
                    .font(.system(size: 20, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                Text(verbatim: count == 1 ? "1 code sent to the screen" : "\(count) codes sent to the screen")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(.ultraThinMaterial)
    }

    private var unavailable: some View {
        VStack(spacing: 12) {
            Image(systemName: "camera.fill")
                .font(.system(size: 40))
                .foregroundColor(.secondary)
            Text("The camera scanner is not available")
                .font(.headline)
            Text("It needs a device with a camera, and the permission to use it: Settings > TN5250 > Camera.")
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(30)
    }

    private func scanned(_ payload: String, _ symbology: String) {
        let style = model.profile.style
        let text = MobileNormalizeScan(symbology, payload, style.scanUPC12)
        if text.isEmpty { return }
        model.type(text)
        if let action = style.scanAfter.action {
            model.press(action)
        }
        Haptics.success()
        last = text
        count += 1
        toast += 1
        if !style.scanContinuous {
            dismiss()
        }
    }
}

/// "Scanned" for a moment at the top of the camera, each time trigger changes.
struct ScanToast: View {
    let trigger: Int
    let text: String
    @State private var shown = false
    @State private var latest = 0

    var body: some View {
        Group {
            if shown {
                Label {
                    Text(verbatim: "Scanned " + text)
                        .lineLimit(1)
                } icon: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(AppColors.accent)
                .foregroundColor(.black)
                .clipShape(Capsule())
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .onChange(of: trigger) { value in
            latest = value
            withAnimation(.easeOut(duration: 0.15)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                // Only the last scan hides the toast.
                if value == latest {
                    withAnimation(.easeIn(duration: 0.25)) { shown = false }
                }
            }
        }
    }
}

/// Quick scan from the home screen: the camera collects codes into a list, with or without
/// a session. The list can be copied, shared, or typed into the session in front.
struct QuickScanSheet: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var sessions: SessionManager
    @Environment(\.dismiss) private var dismiss
    @State private var confirmClear = false

    private var cameraReady: Bool {
        return DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    }

    /// The session the list can be sent to: the one in front, when it is connected.
    private var target: TerminalModel? {
        guard let model = sessions.active, model.status.connected else { return nil }
        return model
    }

    private var joined: String {
        return sessions.scanBatch.joined(separator: "\n")
    }

    var body: some View {
        let newestFirst = Array(sessions.scanBatch.enumerated().reversed())
        NavigationStack {
            VStack(spacing: 0) {
                if cameraReady {
                    BarcodeCamera(onScan: scanned)
                        .frame(maxHeight: 300)
                } else {
                    Text("The camera scanner is not available on this device, or the app has no permission to use the camera (Settings > TN5250 > Camera).")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
                List {
                    Section {
                        ForEach(newestFirst, id: \.offset) { item in
                            HStack(spacing: 12) {
                                Text(verbatim: "\(item.offset + 1)")
                                    .foregroundColor(.secondary)
                                    .frame(width: 40, alignment: .trailing)
                                Text(verbatim: item.element)
                                    .font(.system(.body, design: .monospaced))
                            }
                        }
                    } header: {
                        Text(verbatim: sessions.scanBatch.isEmpty ? "No codes yet" : "\(sessions.scanBatch.count) scanned, newest first")
                    }
                }
                actions
            }
            .navigationTitle("Quick scan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog("Clear the list?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear \(sessions.scanBatch.count) codes", role: .destructive) { sessions.scanBatch = [] }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if let model = target {
                Button {
                    send(to: model)
                } label: {
                    Text(verbatim: "Type the list into " + model.letter + "  " + model.title)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sessions.scanBatch.isEmpty)
            }
            HStack(spacing: 10) {
                Button("Copy all") { UIPasteboard.general.string = joined }
                    .buttonStyle(.bordered)
                ShareLink(item: joined) {
                    Text("Share")
                }
                .buttonStyle(.bordered)
                Button("Clear", role: .destructive) { confirmClear = true }
                    .buttonStyle(.bordered)
            }
            .disabled(sessions.scanBatch.isEmpty)
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(AppColors.bar)
    }

    private func scanned(_ payload: String, _ symbology: String) {
        let text = MobileNormalizeScan(symbology, payload, store.defaults.style.scanUPC12)
        if text.isEmpty { return }
        sessions.scanBatch.append(text)
        Haptics.success()
    }

    /// Types every code into the session, each followed by the key its connection asks for
    /// after a scan. Keys typed while the host is busy wait their turn (type-ahead).
    private func send(to model: TerminalModel) {
        let after = model.profile.style.scanAfter.action
        for code in sessions.scanBatch {
            model.type(code)
            if let action = after {
                model.press(action)
            }
        }
        sessions.select(model)
        dismiss()
    }
}
