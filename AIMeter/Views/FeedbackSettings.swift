import SwiftUI
#if os(iOS)
import UIKit
#endif

/// "Send feedback": an email to the developer, with the version and the
/// system already under it, opened in the user's own mail app; nothing is
/// sent until they send it. Most people who use AIMeter have no GitHub
/// account (Mike, 2026-12-25), so mail leads; a device with no mail app
/// gets the new-issue page instead, as the row opened until 4.5.2.
struct FeedbackSettings: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Card {
            Button {
                openURL(Self.mailURL()) { accepted in
                    if !accepted { openURL(Self.issueURL()) }
                }
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "envelope")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 28, height: 28)
                        .background(Theme.accentWash, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    Text("Send feedback")
                        .font(.body.weight(.medium))
                        .foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.inkSecondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        SectionFootnote(text: String(localized: "Opens an email to \(Self.address) with your AIMeter version and system already filled in. Nothing is sent until you send it.", comment: "Settings: the footnote under the Send feedback row. The placeholder is the developer's email address."))
    }

    /// Where feedback goes: the same address the website's support page
    /// and App Store Connect give.
    static let address = "miguel_l06@hotmail.com"

    /// The email: a subject that says what it is, and under room to write,
    /// what every report needs and nobody thinks to say.
    static func mailURL(version: String = runningVersion, system: String = runningSystem) -> URL {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        components.queryItems = [
            URLQueryItem(name: "subject", value: "AIMeter feedback"),
            URLQueryItem(name: "body", value: "\n\n\nAIMeter \(version), \(system)"),
        ]
        return components.url ?? URL(string: "mailto:\(address)")!
    }

    static let newIssueURL = URL(string: "https://github.com/MikeAlvarado/AIMeter/issues/new")!

    /// The fallback with no mail app: a new issue whose text carries the
    /// same, left for the user to write under.
    static func issueURL(version: String = runningVersion, system: String = runningSystem) -> URL {
        var components = URLComponents(url: newIssueURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [URLQueryItem(name: "body", value: "AIMeter \(version), \(system)\n\n")]
        return components.url ?? newIssueURL
    }

    /// "3.2.0 (1)".
    static var runningVersion: String {
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// "iOS 27.0" / "iPadOS 27.0" / "macOS 27.0".
    static var runningSystem: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        let number = v.patchVersion > 0 ? "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)" : "\(v.majorVersion).\(v.minorVersion)"
        #if os(iOS)
        return "\(UIDevice.current.systemName) \(number)"
        #else
        return "macOS \(number)"
        #endif
    }
}
