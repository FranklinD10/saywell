import SwiftUI

/// The licences of the open-source code in Saywell, which ask to be shown with it.
struct LicencesView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Saywell uses code from these open-source projects. Their licences ask for these words to stay with it.")
                    .foregroundStyle(Theme.secondary)
                Text("Dictate").font(.headline).foregroundStyle(Theme.text)
                Text(verbatim: Self.text("LICENSE", nil))
                Text(verbatim: Self.text("THIRD_PARTY_NOTICES", "md").replacingOccurrences(of: "```\n", with: ""))
            }
            .font(.footnote)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .background(Theme.background)
        .safeAreaPadding(.bottom, 80)
        .navigationTitle("Licences")
        .navigationBarTitleDisplayMode(.inline)
    }

    private static func text(_ name: String, _ ending: String?) -> String {
        Bundle.main.url(forResource: name, withExtension: ending).flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
