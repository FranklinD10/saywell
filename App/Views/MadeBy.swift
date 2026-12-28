import SwiftUI

/// Whose app this is, at the end of the home page and of Settings.
struct MadeBy: View {
    var showsCredits = false

    var body: some View {
        VStack(spacing: 4) {
            BarsMark(height: 44).padding(.bottom, 4)
            Text("Created by Franklin").font(Theme.display(17, weight: .semibold)).foregroundStyle(Theme.text)
            Text("Saywell \(Self.version) by FrApps").font(.caption).foregroundStyle(Theme.secondary)
            if showsCredits {
                Text("Built on Dictate by Satvik Sinha, MIT licence").font(.caption2).foregroundStyle(Theme.secondary)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private static let version =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}
