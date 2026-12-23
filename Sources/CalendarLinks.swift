import Foundation
import Security

/// Where calendar links are kept. They work like passwords, so they never go in the settings file.
protocol CalendarLinkStore {
    func load() throws -> [UUID: URL]
    func save(_ links: [UUID: URL]) throws
}

/// All links share one Keychain item. macOS may ask before a rebuilt copy of the app can read an
/// item, so one item means one question however many calendars there are.
final class KeychainLinkStore: CalendarLinkStore {
    struct Failure: Error, Equatable { let status: OSStatus }

    private let item: [CFString: Any]

    init(service: String = "local.neoisland.NeoIsland.calendars") {
        item = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "links"]
    }

    /// May wait for the user to answer macOS, so don't call it on the main thread.
    func load() throws -> [UUID: URL] {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let data = result as? Data else { throw Failure(status: status) }
        let saved = try JSONDecoder().decode([String: URL].self, from: data)
        return Dictionary(uniqueKeysWithValues: saved.compactMap { id, link in UUID(uuidString: id).map { ($0, link) } })
    }

    /// Only call this after `load` has worked. Writing over an item that this copy of the app can't
    /// read succeeds, but leaves it readable by nobody without asking.
    func save(_ links: [UUID: URL]) throws {
        if links.isEmpty {
            let status = SecItemDelete(item as CFDictionary)
            if status == errSecSuccess || status == errSecItemNotFound { return }
            // A rebuilt app may not be allowed to delete the item, but it can still empty it.
        }
        let data = try JSONEncoder().encode(Dictionary(uniqueKeysWithValues: links.map { ($0.key.uuidString, $0.value) }))
        var status = SecItemUpdate(item as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            var new = item
            new[kSecAttrLabel] = "NeoIsland calendar links"
            new[kSecValueData] = data
            status = SecItemAdd(new as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
