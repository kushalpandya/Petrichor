import Foundation

// Secrets packed by Scripts/pack-integration-keys.py: a version byte, a random 32-byte key, then a JSON object
// XORed with that key. Values are unscrambled only on request.
enum IntegrationKeys {
    enum Name: String {
        case lastFMAPIKey = "LASTFM_API_KEY"
        case lastFMSharedSecret = "LASTFM_SHARED_SECRET"
        case tmdbReadToken = "TMDB_READ_ACCESS_TOKEN"
        case reportAppKey = "REPORT_APP_KEY"
    }

    private static let version: UInt8 = 1
    private static let keyLength = 32

    private static let packed: Data? = Bundle.main
        .url(forResource: "IntegrationKeys", withExtension: "bin")
        .flatMap { try? Data(contentsOf: $0) }

    static func value(_ name: Name) -> String? {
        guard let packed, packed.count > 1 + keyLength, packed.first == version else { return nil }
        let key = Array(packed.dropFirst().prefix(keyLength))
        let body = Data(packed.dropFirst(1 + keyLength).enumerated().map { $0.element ^ key[$0.offset % keyLength] })
        guard let values = try? JSONDecoder().decode([String: String].self, from: body),
              let value = values[name.rawValue], !value.isEmpty
        else { return nil }
        return value
    }
}
