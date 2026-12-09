import Foundation
import GlassActCore
import GlassActSession
import UIKit

enum RDPClipboardText {
    static let maximumBytes = 2 * 1024 * 1024
    static func encode(_ text: String) -> Data? {
        guard !text.contains("\0") else { return nil }
        let windows = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n").replacingOccurrences(of: "\n", with: "\r\n")
        guard var data = windows.data(using: .utf16LittleEndian), data.count + 2 <= maximumBytes else { return nil }
        data.append(contentsOf: [0, 0])
        return data
    }
    static func decode(_ data: Data) -> String? {
        guard data.count >= 2, data.count <= maximumBytes, data.count % 2 == 0 else { return nil }
        let bytes = [UInt8](data)
        guard let end = stride(from: 0, to: bytes.count, by: 2).first(where: { bytes[$0] == 0 && bytes[$0 + 1] == 0 }),
              let text = String(data: Data(bytes[..<end]), encoding: .utf16LittleEndian) else { return nil }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
    }
}

/// UIKit stays on the main actor. Remote writes are tagged by change count to prevent echo loops.
@MainActor
final class RDPPhoneClipboard {
    private let board: UIPasteboard
    private var observedCount: Int
    private var receiving = false
    init(board: UIPasteboard = .general) {
        self.board = board
        observedCount = board.changeCount
    }
    func receive(_ text: String) {
        receiving = true
        defer { receiving = false }
        board.setItems([["public.utf8-plain-text": text]], options: [.localOnly: true])
        observedCount = board.changeCount
    }
    func changedText(automatic: Bool) -> String? {
        guard !receiving, board.changeCount != observedCount else { return nil }
        observedCount = board.changeCount
        guard automatic, board.hasStrings, ClipboardSync.mayShare(types: board.types) else { return nil }
        return board.string
    }
}
