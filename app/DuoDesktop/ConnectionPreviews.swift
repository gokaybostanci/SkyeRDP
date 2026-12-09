import CoreImage
import CryptoKit
import Observation
import SwiftUI
import UIKit

/// Last remote frame, stored only on this phone. Never captures passwords or app chrome.
@MainActor @Observable
final class ConnectionPreviews {
    static let shared = ConnectionPreviews()
    private(set) var revision = 0
    private let directory: URL
    @ObservationIgnored private var images: [String: UIImage] = [:]

    init(directory: URL = URL.applicationSupportDirectory.appendingPathComponent("ConnectionPreviews")) {
        self.directory = directory
    }

    private func file(for id: String) -> URL {
        let name = SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined()
        return directory.appendingPathComponent(name).appendingPathExtension("jpg")
    }

    func image(for id: String) -> UIImage? {
        _ = revision
        if let image = images[id] { return image }
        guard let image = UIImage(contentsOfFile: file(for: id).path) else { return nil }
        images[id] = image
        return image
    }

    func save(_ buffer: CVPixelBuffer, for id: String) {
        let source = CIImage(cvPixelBuffer: buffer)
        let scale = min(1, 640 / max(source.extent.width, source.extent.height))
        let small = source.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(small, from: small.extent) else { return }
        save(UIImage(cgImage: cg), for: id)
    }

    func save(_ image: UIImage, for id: String) {
        guard let data = image.jpegData(compressionQuality: 0.75) else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try data.write(to: file(for: id), options: [.atomic, .completeFileProtection])
            images[id] = image
            revision += 1
        } catch { /* A preview must never prevent connecting or disconnecting. */ }
    }

    func remove(_ id: String) {
        try? FileManager.default.removeItem(at: file(for: id))
        images.removeValue(forKey: id)
        revision += 1
    }
}

struct ConnectionCard: View {
    let entry: MacEntry
    let connect: () -> Void
    let edit: () -> Void
    let remove: () -> Void

    var body: some View {
        let preview = ConnectionPreviews.shared.image(for: entry.id)
        ZStack(alignment: .bottomLeading) {
            Button(action: connect) {
                GeometryReader { proxy in
                    ZStack {
                        Color(red: 0.043, green: 0.055, blue: 0.078)
                        if let preview {
                            Image(uiImage: preview).resizable().scaledToFit()
                                .frame(width: proxy.size.width, height: proxy.size.height)
                        } else {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 48, weight: .ultraLight))
                                .foregroundStyle(.red.opacity(0.85))
                                .offset(y: -18)
                        }
                        LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .center, endPoint: .bottom)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Connect to \(entry.name)")
            .accessibilityIdentifier("connection-\(entry.id)")

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.name).font(.headline).lineLimit(1)
                Text(preview == nil ? "Ready to connect" : "Last session")
                    .font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            .foregroundStyle(.white)
            .padding(16)
            .allowsHitTesting(false)
        }
        .aspectRatio(1, contentMode: .fit)
        .overlay(alignment: .topTrailing) {
            Menu {
                Button("Connect", systemImage: "arrow.up.right", action: connect)
                Button("Edit", systemImage: "slider.horizontal.3", action: edit)
                if preview != nil {
                    Button("Clear Preview", systemImage: "photo.badge.minus") {
                        ConnectionPreviews.shared.remove(entry.id)
                    }
                }
                Button("Remove", systemImage: "trash", role: .destructive, action: remove)
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.semibold))
                    .foregroundStyle(.white).frame(width: 44, height: 44)
                    .background(.black.opacity(0.45), in: Circle())
            }
            .accessibilityLabel("Edit \(entry.name)")
            .padding(8)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.12), lineWidth: 1))
    }
}
