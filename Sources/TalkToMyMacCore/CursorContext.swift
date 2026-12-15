import Foundation

/// The text on either side of the cursor in the box a dictation is about to be pasted into.
/// Selected text is in neither side, since the paste replaces it.
public struct CursorContext: Equatable, Sendable {
    /// How many characters are kept on each side.
    public static let reach = 200

    public let before: String
    public let after: String

    public init(before: String, after: String) {
        self.before = String(Self.visible(before).suffix(Self.reach))
        self.after = String(Self.visible(after).prefix(Self.reach))
    }

    /// Splits `text` around `selection`, which counts UTF-16 units as the Accessibility API does.
    /// Nil if the selection isn't within the text.
    public init?(text: String, selection: NSRange) {
        let source = text as NSString
        guard selection.location >= 0, selection.length >= 0, selection.location <= source.length,
              selection.length <= source.length - selection.location else { return nil }
        self.init(before: source.substring(to: selection.location),
                  after: source.substring(from: selection.location + selection.length))
    }

    /// Web editors fill otherwise empty lines with zero-width characters.
    private static func visible(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.unicodeScalars.filter { $0 != "\u{200B}" && $0 != "\u{FEFF}" })
        return String(scalars)
    }
}
