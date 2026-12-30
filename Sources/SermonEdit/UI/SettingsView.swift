import SwiftUI

/// SermonEdit ▸ Settings… (⌘,)
struct SettingsView: View {
    var body: some View {
        UpdatesSettings()
            .frame(width: 520)
            .background(Theme.window)
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }
}

struct UpdatesSettings: View {
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                EmblemView().frame(height: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Wordmark(size: 30, color: Theme.text)
                    Text("Version \(UpdateChecker.currentVersion)")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textDim)
                }
                Spacer()
            }
            .padding(20)
            Rectangle().fill(Theme.hairline).frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                Text("UPDATES")
                    .font(Theme.sectionTitle)
                    .tracking(1.6)
                    .foregroundStyle(Theme.textDim)

                status

                HStack {
                    Toggle("Check for updates automatically", isOn: Binding(
                        get: { updates.checksAutomatically },
                        set: { updates.checksAutomatically = $0 }))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button("Check Now") { Task { await updates.check() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(updates.state == .checking)
                }
                if let last = updates.lastChecked {
                    Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textFaint)
                }
            }
            .padding(20)
        }
        .task { if updates.state == .idle { await updates.check() } }
    }

    @ViewBuilder private var status: some View {
        switch updates.state {
        case .idle, .checking:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Checking for updates…").font(.system(size: 13)).foregroundStyle(Theme.textDim)
            }
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
        case .upToDate(let release):
            card(icon: "checkmark.circle.fill", iconColor: Theme.trim,
                 title: "SermonEdit is up to date",
                 detail: "The latest version is \(release.version).") {
                Button("Release Notes") { updates.openReleasePage(release) }
                    .buttonStyle(SecondaryButtonStyle())
            }
        case .available(let release):
            VStack(alignment: .leading, spacing: 12) {
                card(icon: "arrow.down.circle.fill", iconColor: Theme.accent,
                     title: "Version \(release.version) is available",
                     detail: release.dmgName.map { "Downloads \($0) to your Downloads folder. Open it and drag SermonEdit to Applications to replace this version. Your projects and Looks are kept." }
                        ?? "Opens the release page on GitHub.") {
                    Button {
                        updates.download(release)
                    } label: {
                        Label(release.dmgURL == nil ? "Open Release" : "Download Update", systemImage: "arrow.down.to.line")
                    }
                    .buttonStyle(PrimaryButtonStyle())
                }
                if !release.notes.isEmpty {
                    ScrollView {
                        Text(Self.notes(release.notes))
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.text)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                            .padding(12)
                    }
                    .frame(height: 180)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Theme.well))
                }
            }
        case .failed(let message):
            card(icon: "exclamationmark.triangle.fill", iconColor: Theme.danger,
                 title: "Couldn’t check for updates", detail: message) {
                Button("Open Releases") { updates.openReleasePage() }
                    .buttonStyle(SecondaryButtonStyle())
            }
        }
    }

    private func card<Actions: View>(icon: String, iconColor: Color, title: String, detail: String,
                                     @ViewBuilder actions: () -> Actions) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                Text(detail).font(.system(size: 12)).foregroundStyle(Theme.textDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            actions()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(Theme.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.hairline))
    }

    /// Release notes are Markdown: headings become bold lines, "- " becomes a bullet,
    /// and bold, italics and links are kept.
    static func notes(_ markdown: String) -> AttributedString {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { raw -> String in
                let line = raw.trimmingCharacters(in: .whitespaces)
                if line.hasPrefix("#") {
                    let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                    return title.isEmpty ? "" : "**\(title)**"
                }
                if line.hasPrefix("- ") || line.hasPrefix("* ") { return "•  " + line.dropFirst(2) }
                return line
            }
        let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
