import XCTest
@testable import AIMeter

/// The feedback row's links: an email to the developer, and the project's
/// new-issue page when there is no mail app, each with the version and the
/// system in its text and nothing else.
final class FeedbackSettingsTests: XCTestCase {
    func testTheEmailGoesToTheDeveloperWithTheVersionAndTheSystem() throws {
        let url = FeedbackSettings.mailURL(version: "4.5.1 (2)", system: "macOS 27.3")
        XCTAssertEqual(url.scheme, "mailto")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.path, "miguel_l06@hotmail.com")
        let items = try XCTUnwrap(components.queryItems)
        XCTAssertEqual(items.map(\.name), ["subject", "body"])
        XCTAssertEqual(items[0].value, "AIMeter feedback")
        XCTAssertEqual(items[1].value, "\n\n\nAIMeter 4.5.1 (2), macOS 27.3")
        // Mail apps read a space as %20, never as "+".
        XCTAssertFalse(url.absoluteString.contains("+"), url.absoluteString)
    }

    func testTheIssueLinkCarriesTheVersionAndTheSystem() throws {
        let url = FeedbackSettings.issueURL(version: "3.2.0 (1)", system: "iOS 27.0")
        XCTAssertEqual(url.host, "github.com")
        XCTAssertEqual(url.path, "/MikeAlvarado/AIMeter/issues/new")
        let items = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(items.map(\.name), ["body"])
        XCTAssertEqual(items[0].value, "AIMeter 3.2.0 (1), iOS 27.0\n\n")
    }

    func testTheRunningVersionAndSystemAreNamed() {
        XCTAssertTrue(FeedbackSettings.runningVersion.contains("("), FeedbackSettings.runningVersion)
        #if os(macOS)
        XCTAssertTrue(FeedbackSettings.runningSystem.hasPrefix("macOS "), FeedbackSettings.runningSystem)
        #else
        XCTAssertTrue(FeedbackSettings.runningSystem.contains("OS "), FeedbackSettings.runningSystem)
        #endif
    }
}
