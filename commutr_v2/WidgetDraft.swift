import Foundation
import Security

struct WidgetDraft: Codable, Equatable {
    static let kind = "LogFillUp"
    private static let accessGroupSuffix = "com.austinwebre.commutr.widget-draft"
    private static let accessGroup: String? = {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "widgetDraft.accessGroupProbe",
            kSecAttrAccount as String: "probe"
        ]
        var probe = base
        probe[kSecReturnAttributes as String] = true
        var result: CFTypeRef?
        var status = SecItemCopyMatching(probe as CFDictionary, &result)
        if status == errSecItemNotFound {
            var add = probe
            add[kSecValueData as String] = Data()
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(add as CFDictionary, &result)
        }
        SecItemDelete(base as CFDictionary)
        guard status == errSecSuccess,
              let attributes = result as? [String: Any],
              let group = attributes[kSecAttrAccessGroup as String] as? String,
              let dot = group.firstIndex(of: ".") else { return nil }
        return "\(group[...dot])\(accessGroupSuffix)"
    }()

    private static var query: [String: Any] {
        var base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "widgetDraft.v1",
            kSecAttrAccount as String: "latest"
        ]
        if let accessGroup { base[kSecAttrAccessGroup as String] = accessGroup }
        return base
    }

    let vehicleKey: String
    let name: String
    let distance: Decimal?
    let unit: String

    var detail: String {
        guard let distance else { return name }
        return "\(name) · \(distance.formatted()) \(unit)"
    }

    static func load() -> Self? {
        var request = query
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func publish(_ value: Self?) -> Bool {
        guard let value else { return SecItemDelete(query as CFDictionary) == errSecSuccess }
        guard load() != value, let data = try? JSONEncoder().encode(value) else { return false }
        let changes = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, changes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func url(for draft: Self?) -> URL? {
        var parts = URLComponents()
        parts.scheme = "dailycommutr"
        parts.host = "log-fill-up"
        if let draft { parts.queryItems = [URLQueryItem(name: "vehicle", value: draft.vehicleKey)] }
        return parts.url
    }
}
