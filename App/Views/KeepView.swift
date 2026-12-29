import DictationCore
import SwiftUI
import UniformTypeIdentifiers

/// How long this copy works, and a copy of the user's own things to keep somewhere else.
struct KeepView: View {
    let model: AppModel
    @State private var reminds = RenewalReminder.isOn
    @State private var outcome = RenewalReminder.Outcome.off
    @State private var saves = false
    @State private var picks = false
    @State private var document: BackupFile?
    @State private var found: Backup?
    @State private var result: String?
    @AppStorage("lastBackup") private var lastBackup = 0.0

    var body: some View {
        Form {
            Section {
                if let end = SigningEnd.date {
                    Text("Works until \(SigningEnd.long(end))").foregroundStyle(SigningEnd.isSoon ? .orange : Theme.text)
                        .accessibilityIdentifier("worksUntil")
                    Toggle("Remind me before that", isOn: $reminds).accessibilityIdentifier("remindToRenew")
                        .onChange(of: reminds) { _, on in setReminder(on) }
                    switch outcome {
                    case .off: EmptyView()
                    case .planned(let date): Text("Next reminder: \(SigningEnd.long(date))").foregroundStyle(Theme.secondary)
                    case .notAllowed: Text("Allow notifications for Saywell in the iPad's Settings first.").font(.footnote).foregroundStyle(.red)
                    case .tooLate: Text("It ends too soon for a reminder. Renew it now.").font(.footnote).foregroundStyle(.red)
                    }
                } else {
                    Text("This copy doesn't run out.")
                }
            } header: {
                Text("Renewal")
            } footer: {
                Text("A free Apple ID signs an app for 7 days at a time. Sideloadly renews it by itself while your computer is on and can reach this iPad. Open Saywell once after that, so that the reminder moves along. If it ran out, install it again over this one. Don't delete it first: your macros and words would go with it.")
            }

            Section {
                Button("Save a backup") {
                    do {
                        document = BackupFile(data: try model.makeBackup().file())
                        saves = true
                    } catch {
                        result = "The backup couldn't be made."
                    }
                }
                .fileExporter(isPresented: $saves, document: document, contentType: .json, defaultFilename: fileName) { outcome in
                    switch outcome {
                    case .success:
                        lastBackup = Date.now.timeIntervalSince1970
                        result = nil
                        #if DEBUG
                        try? document?.data.write(to: Self.testCopy)
                        #endif
                    case .failure: result = "The backup couldn't be saved there."
                    }
                }
                Button("Put a backup back") {
                    #if DEBUG
                    if ProcessInfo.processInfo.arguments.contains("-picksLastBackup") { return read(.success(Self.testCopy)) }
                    #endif
                    picks = true
                }
                .fileImporter(isPresented: $picks, allowedContentTypes: [.json], onCompletion: read)
                // Asked on the page itself: a question that pops up while the file window closes can get lost.
                if let backup = found {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Put this backup back? It is from \(SigningEnd.long(backup.madeAt)). What you added since stays. If you changed something since, the one in the backup takes its place.")
                            .foregroundStyle(Theme.text)
                        HStack(spacing: 12) {
                            Button("Put it back") {
                                found = nil
                                Task { result = await model.putBack(backup) }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Cancel") { found = nil }.buttonStyle(.bordered)
                        }
                    }
                    .padding(.vertical, 4)
                }
                if let result { Text(result).foregroundStyle(Theme.secondary).accessibilityIdentifier("backupResult") }
                if lastBackup > 0 {
                    Text("Last saved: \(SigningEnd.long(Date(timeIntervalSince1970: lastBackup)))").foregroundStyle(Theme.secondary)
                        .accessibilityIdentifier("lastBackup")
                }
            } header: {
                Text("Backup")
            } footer: {
                Text("Your macros, tones, dictionary, settings and what Saywell learned, with the messages it learned from. No recordings, copied texts or Gemini key. Keep the file in iCloud Drive or on your computer, not only on this iPad.")
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Renewal and backup")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaPadding(.bottom, 80)
        .task { outcome = await RenewalReminder.plan() }
    }

    #if DEBUG
    /// The simulator's file window often ignores a tap on a file, so the tests can go around it.
    private static let testCopy = URL.temporaryDirectory.appending(path: "backup.json")
    #endif

    private func read(_ picked: Result<URL, any Error>) {
        guard case .success(let url) = picked else {
            result = "That file couldn't be opened."
            return
        }
        let isOpen = url.startAccessingSecurityScopedResource()
        defer { if isOpen { url.stopAccessingSecurityScopedResource() } }
        found = (try? Data(contentsOf: url)).flatMap(Backup.init)
        result = found == nil ? "That file isn't a Saywell backup." : nil
    }

    private var fileName: String { "Saywell backup \(Date.now.formatted(.iso8601.year().month().day()))" }

    private func setReminder(_ on: Bool) {
        guard RenewalReminder.isOn != on else { return }
        RenewalReminder.isOn = on
        Task {
            outcome = await RenewalReminder.plan()
            // The switch shows what is true, and the line under it says why.
            if outcome == .notAllowed {
                RenewalReminder.isOn = false
                reminds = false
            }
        }
    }
}

struct BackupFile: FileDocument {
    static let readableContentTypes = [UTType.json]
    let data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// On the home page during the last two days.
struct RenewalCard: View {
    var body: some View {
        if let end = SigningEnd.date, SigningEnd.isSoon {
            VStack(alignment: .leading, spacing: 2) {
                Text("Works until \(SigningEnd.long(end))").font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text("Turn on your computer, so that Saywell can be renewed.").font(.footnote).foregroundStyle(Theme.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(.orange.opacity(0.5), lineWidth: 1))
            .padding(.top, 14)
        }
    }
}
