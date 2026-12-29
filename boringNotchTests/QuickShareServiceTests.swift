//
//  QuickShareServiceTests.swift
//  boringNotchTests
//

import AppKit
import XCTest
@testable import boringNotch

@MainActor
final class QuickShareServiceTests: XCTestCase {
    /// Each call returns the next answer; the last one repeats.
    private final class FakeSystem {
        var answers: [[String]]
        var calls = 0
        init(_ answers: [[String]]) { self.answers = answers }

        func discover() -> [NSSharingService] {
            let titles = answers[min(calls, answers.count - 1)]
            calls += 1
            return titles.map { NSSharingService(title: $0, image: NSImage(), alternateImage: nil) {} }
        }
    }

    private func makeService(_ system: FakeSystem) -> QuickShareService {
        QuickShareService(discover: { _ in system.discover() }, startsDiscovery: false)
    }

    func testFailedDiscoveryKeepsTheChosenServiceAndAsksAgain() async {
        let system = FakeSystem([[], ["AirDrop"]])
        let service = makeService(system)

        await service.discoverAvailableProviders()
        XCTAssertEqual(service.provider(for: "AirDrop").id, "AirDrop")

        await service.discoverIfMissing("AirDrop")
        XCTAssertEqual(system.calls, 2)
        XCTAssertEqual(service.availableProviders.map(\.id), ["AirDrop", QuickShareProvider.systemShareMenuId])
    }

    func testServiceTheSystemDoesNotOfferFallsBackToTheShareMenu() async {
        let service = makeService(FakeSystem([["Mail"]]))
        await service.discoverAvailableProviders()
        XCTAssertEqual(service.provider(for: "AirDrop"), .systemShareMenu)
    }

    func testLaterEmptyAnswerKeepsTheKnownList() async {
        let service = makeService(FakeSystem([["Mail"], []]))
        await service.discoverAvailableProviders()
        await service.discoverIfMissing("AirDrop")
        XCTAssertEqual(service.provider(for: "Mail").id, "Mail")
    }

    func testRetriesStopAtTheFirstAnswer() async {
        let system = FakeSystem([[], [], ["AirDrop"]])
        let service = makeService(system)
        await service.discoverWithRetries(delays: [.zero, .zero, .zero])
        XCTAssertEqual(system.calls, 3)
        XCTAssertEqual(service.provider(for: "AirDrop").id, "AirDrop")
    }
}
