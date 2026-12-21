import Foundation
import LACModels

let fixtureDate = Date(timeIntervalSince1970: 1_700_000_000)
let fixtureUUID = UUID(uuidString: "123E4567-E89B-12D3-A456-426614174000")!

func roundTrip<T: Codable & Equatable>(_ value: T) throws -> T {
    let data = try JSONEncoder().encode(value)
    return try JSONDecoder().decode(T.self, from: data)
}

func resolvedModel(
    _ id: String,
    _ capabilities: Set<ModelCapability>,
    hidden: Bool = false
) -> ResolvedModel {
    var detected = capabilities
    if hidden {
        detected.insert(.hidden)
    }
    return ResolvedModel(
        descriptor: ModelDescriptor(id: id, detectedCapabilities: detected)
    )
}
