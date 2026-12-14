import Foundation

/// What the app asks of the `ttm-transcriber` helper, one JSON message per line on its
/// standard input. The helper answers each in turn with `TranscriberEvent`s.
public enum TranscriberRequest: Codable, Equatable, Sendable {
    /// Answered by any number of `downloadProgress` and then `downloaded`.
    case download(modelID: String, directory: String)
    /// Answered by `loaded`. Never downloads anything.
    case load(modelID: String, directory: String)
    /// Answered by `transcribed`. The samples are raw 16 kHz mono 32-bit floats, so every model
    /// is given exactly the same audio. A nil language lets the model detect it.
    case transcribe(id: String, samplesPath: String, language: String?)
}

/// What the helper reports, one JSON message per line on its standard output.
public enum TranscriberEvent: Codable, Equatable, Sendable {
    case downloadProgress(Double)
    case downloaded
    case loaded(seconds: Double)
    /// `seconds` is the model's own time, without reading the file. Empty text means it heard nothing.
    case transcribed(id: String, text: String, seconds: Double)
    /// The last request failed.
    case failed(message: String)
}

/// Turns messages into single lines and back.
public protocol LineCodable: Codable {}
extension TranscriberRequest: LineCodable {}
extension TranscriberEvent: LineCodable {}

public extension LineCodable {
    init(line: String) throws {
        self = try JSONDecoder().decode(Self.self, from: Data(line.utf8))
    }

    /// JSON already escapes ASCII line breaks. The Unicode ones are legal in JSON strings but
    /// would be read as the end of the line, so they're escaped here.
    func line() throws -> String {
        let json = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        return json
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
            .replacingOccurrences(of: "\u{85}", with: "\\u0085")
    }
}
