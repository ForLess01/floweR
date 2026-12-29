import Foundation

/// Only `1.2.3` and `v1.2.3` are releases. Local and debug builds have other versions and never update themselves.
struct ReleaseVersion: Comparable, CustomStringConvertible {
    private let numbers: [Int]

    init?(_ text: String) {
        let parts = (text.hasPrefix("v") ? String(text.dropFirst()) : text).split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil }
        guard parts.count == 3, numbers.count == 3 else { return nil }
        self.numbers = numbers
    }

    var description: String { numbers.map(String.init).joined(separator: ".") }
    static func < (a: Self, b: Self) -> Bool { a.numbers.lexicographicallyPrecedes(b.numbers) }
}

/// A published release on GitHub
struct AppRelease: Equatable {
    static let repository = "https://github.com/ForLess01/floweR"
    static let latestUrl = URL(string: "https://api.github.com/repos/ForLess01/floweR/releases/latest")!

    let version: ReleaseVersion
    let sha256: String

    var pageUrl: URL { URL(string: "\(Self.repository)/releases/tag/v\(version)")! }
    var zipUrl: URL { URL(string: "\(Self.repository)/releases/download/v\(version)/\(folderName).zip")! }
    /// The folder inside of the zip
    var folderName: String { "floweR-v\(version)" }

    init(version: ReleaseVersion, sha256: String) {
        self.version = version
        self.sha256 = sha256
    }

    /// Takes only the version and the checksum from the response. The links are built here, so the response can't change them.
    init(githubJson: Data) throws {
        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let digest: String?
            }
            let tagName: String
            let assets: [Asset]
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let payload = try decoder.decode(Payload.self, from: githubJson)
        guard let version = ReleaseVersion(payload.tagName) else { throw UpdateError("Unexpected release \(payload.tagName)") }
        let digest = payload.assets.first { $0.name == "floweR-v\(version).zip" }?.digest
        guard let digest, digest.hasPrefix("sha256:") else { throw UpdateError("Version \(version) has no download yet") }
        self.init(version: version, sha256: String(digest.dropFirst("sha256:".count)).lowercased())
    }
}

struct UpdateError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
