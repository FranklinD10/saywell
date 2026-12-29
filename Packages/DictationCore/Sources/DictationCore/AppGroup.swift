import Foundation

/// Finds the folder the app and the keyboard share.
///
/// Tools that put an app on a device with a free Apple ID sign it again and usually give its
/// group a new name, so the name can't be fixed when the app is built. Two places say what it
/// became: the signing profile inside the app, and for AltStore a list in the Info.plist.
public enum AppGroup {
    public static func pick(
        base: String, listed: [String], granted: [String], isUsable: (String) -> Bool
    ) -> String {
        // The app and the keyboard each work this out alone and must agree, so the order is fixed.
        let name = base.hasPrefix("group.") ? String(base.dropFirst("group.".count)) : base
        let ours = granted.filter { $0.contains(name) }.sorted()
        let others = granted.filter { !$0.contains(name) }.sorted()
        let candidates = listed.filter { $0.hasPrefix(base + ".") }.sorted() + ours + others + [base]
        return candidates.first(where: isUsable) ?? candidates[0]
    }

    /// The groups a signing profile grants.
    public static func granted(byProfile data: Data) -> [String] {
        let entitlements = profile(data)?["Entitlements"] as? [String: Any]
        return entitlements?["com.apple.security.application-groups"] as? [String] ?? []
    }

    /// A profile is signed data with a property list inside.
    static func profile(_ data: Data) -> [String: Any]? {
        guard let start = data.range(of: Data("<?xml".utf8)),
            let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
        else { return nil }
        return try? PropertyListSerialization.propertyList(from: Data(data[start.lowerBound..<end.upperBound]), format: nil) as? [String: Any]
    }
}
