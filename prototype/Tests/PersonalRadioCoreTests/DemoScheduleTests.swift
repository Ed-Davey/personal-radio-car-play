import Foundation
import Testing
@testable import PersonalRadioCore

struct DemoScheduleTests {
    @Test func normalBoundaryQueuesNewsBeforeRoadworksOnlyOnce() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .standard,
                                        newsEnabled: true, worksEnabled: true)

        #expect(first.time == time(60))
        #expect(first.decisions == [.newsReady, .roadworksReady])
        #expect(first.decisions.map(\.message) == [
            "Fresh bulletin queued at song boundary",
            "Fresh roadworks report queued"
        ])

        let second = schedule.afterTrack(1, at: first.time, scenario: .standard,
                                         newsEnabled: true, worksEnabled: true)
        #expect(second.time == time(300))
        #expect(second.decisions.isEmpty)
    }

    @Test func lateNewsWaitsWithoutBlockingRoadworksAndBecomesReadyAtTwoMinutes() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .lateNews,
                                        newsEnabled: true, worksEnabled: true)

        #expect(first.decisions == [.newsWaiting, .roadworksReady])
        #expect(first.decisions.first?.message == "Bulletin still loading. Music continues.")
        let stillWaiting = schedule.afterTrack(0, at: time(119.999), scenario: .lateNews,
                                               newsEnabled: true, worksEnabled: true)
        #expect(stillWaiting.decisions.isEmpty)
        let available = schedule.afterTrack(0, at: time(120), scenario: .lateNews,
                                            newsEnabled: true, worksEnabled: true)
        #expect(available.decisions == [.newsReady])
        let next = schedule.afterTrack(1, at: available.time, scenario: .lateNews,
                                       newsEnabled: true, worksEnabled: true)
        #expect(next.decisions.isEmpty)
    }

    @Test func expiredScenarioMovesClockPastBothDeadlines() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .expired,
                                        newsEnabled: true, worksEnabled: true)

        #expect(first.time == time(16 * 60))
        #expect(first.decisions == [.newsExpired, .roadworksExpired])
        #expect(first.decisions.map(\.message) == ["Hourly bulletin expired", "Travel report expired"])
        let second = schedule.afterTrack(1, at: first.time, scenario: .expired,
                                         newsEnabled: true, worksEnabled: true)
        #expect(second.decisions.isEmpty)
    }

    @Test func newsIsFreshJustBeforeFifteenMinutesAndExpiresAtTheDeadline() {
        var before = DemoSchedule()
        let freshTime = time(899.999)
        let fresh = before.afterTrack(0, at: freshTime, scenario: .standard,
                                      newsEnabled: true, worksEnabled: false)
        #expect(fresh.time == freshTime)
        #expect(fresh.decisions == [.newsReady])

        var exactly = DemoSchedule()
        let expired = exactly.afterTrack(0, at: time(900), scenario: .standard,
                                         newsEnabled: true, worksEnabled: false)
        #expect(expired.decisions == [.newsExpired])
    }

    @Test func roadworksExpireFiveMinutesAfterTheUpdate() {
        var before = DemoSchedule()
        let fresh = before.afterTrack(0, at: time(329.999), scenario: .standard,
                                      newsEnabled: false, worksEnabled: true)
        #expect(fresh.decisions == [.roadworksReady])

        var exactly = DemoSchedule()
        let expired = exactly.afterTrack(0, at: time(330), scenario: .standard,
                                         newsEnabled: false, worksEnabled: true)
        #expect(expired.decisions == [.roadworksExpired])
    }

    @Test func reopenedRoadSuppressesTheClosureWithoutSuppressingNews() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .reopened,
                                        newsEnabled: true, worksEnabled: true)

        #expect(first.decisions == [.newsReady, .roadReopened])
        #expect(first.decisions.last?.message == "Road reopened. Previous closure suppressed.")
        let second = schedule.afterTrack(1, at: first.time, scenario: .reopened,
                                         newsEnabled: true, worksEnabled: true)
        #expect(second.decisions.isEmpty)
    }

    @Test func disabledSourcesRemainEligibleWhenEnabledBeforeExpiry() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .standard,
                                        newsEnabled: false, worksEnabled: false)
        let second = schedule.afterTrack(1, at: first.time, scenario: .standard,
                                         newsEnabled: true, worksEnabled: true)

        #expect(first.decisions.isEmpty)
        #expect(second.decisions == [.newsReady, .roadworksReady])
    }

    @Test func newSessionCanQueueReportsAgain() {
        var schedule = DemoSchedule()
        let first = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .standard,
                                        newsEnabled: true, worksEnabled: true)
        #expect(first.decisions == [.newsReady, .roadworksReady])
        schedule = DemoSchedule()

        let restarted = schedule.afterTrack(0, at: DemoSchedule.startTime, scenario: .standard,
                                            newsEnabled: true, worksEnabled: true)
        #expect(restarted.time == first.time)
        #expect(restarted.decisions == first.decisions)
    }

    @Test func unavailableOrIncompleteNewsNeverBlocksMusicAndRecovers() {
        let hour = DemoSchedule.bulletinHour
        let provider = MutableNewsProvider()
        var schedule = DemoSchedule(newsProvider: provider, boundaryClock: { _, time, _ in time })
        let first = schedule.afterTrack(0, at: time(60), scenario: .standard,
                                        newsEnabled: true, worksEnabled: false)
        #expect(first.decisions == [.newsUnavailable])
        #expect(first.newsEdition == nil)
        provider.value = .available([edition(hour: hour, complete: false)])
        let partial = schedule.afterTrack(1, at: time(90), scenario: .standard,
                                          newsEnabled: true, worksEnabled: false)
        #expect(partial.decisions == [.newsWaiting])
        #expect(partial.newsEdition == nil)
        let ready = edition(hour: hour, complete: true)
        provider.value = .available([ready, ready])
        let restored = schedule.afterTrack(2, at: time(120), scenario: .standard,
                                           newsEnabled: true, worksEnabled: false)
        #expect(restored.decisions == [.newsReady])
        #expect(restored.newsEdition == ready)
        #expect(schedule.afterTrack(3, at: time(180), scenario: .standard,
                                    newsEnabled: true, worksEnabled: false).newsEdition == nil)
    }

    @Test func repeatedLocalAutumnHourUsesDistinctUTCSlots() {
        let iso = ISO8601DateFormatter()
        let firstHour = iso.date(from: "2026-10-25T00:00:00Z")!
        let secondHour = firstHour.addingTimeInterval(3600)
        let firstEdition = edition(hour: firstHour, complete: true)
        let secondEdition = edition(hour: secondHour, complete: true)
        #expect(firstEdition.slotLabel == secondEdition.slotLabel)
        let provider = MutableNewsProvider()
        provider.value = .available([firstEdition, secondEdition])
        var schedule = DemoSchedule(newsProvider: provider, boundaryClock: { _, time, _ in time })
        let first = schedule.afterTrack(0, at: firstHour.addingTimeInterval(60), scenario: .standard,
                                        newsEnabled: true, worksEnabled: false)
        #expect(first.newsEdition == firstEdition)
        let repeatFirst = schedule.afterTrack(1, at: firstHour.addingTimeInterval(120), scenario: .standard,
                                              newsEnabled: true, worksEnabled: false)
        #expect(repeatFirst.newsEdition == nil)
        let second = schedule.afterTrack(2, at: secondHour.addingTimeInterval(60), scenario: .standard,
                                         newsEnabled: true, worksEnabled: false)
        #expect(second.newsEdition == secondEdition)
        #expect(firstEdition.slotStart != secondEdition.slotStart)
    }

    @Test func missingCurrentSlotDoesNotReplayAnEarlierEdition() {
        let provider = MutableNewsProvider()
        provider.value = .available([edition(hour: DemoSchedule.bulletinHour, complete: true)])
        var schedule = DemoSchedule(newsProvider: provider, boundaryClock: { _, time, _ in time })
        let nextHour = schedule.afterTrack(0, at: time(3660), scenario: .standard,
                                           newsEnabled: true, worksEnabled: false)
        #expect(nextHour.decisions == [.newsWaiting])
        #expect(nextHour.newsEdition == nil)
    }

    private func edition(hour: Date, complete: Bool) -> NewsEdition {
        NewsEdition(id: "fixture-\(hour.timeIntervalSince1970)", slotStart: hour,
                    availableAt: hour.addingTimeInterval(30),
                    expiresAt: hour.addingTimeInterval(900), sourceName: "Fixture news",
                    isComplete: complete, audio: .fixture("news"))
    }

    @Test func queuedTravelRevalidatesAfterNewsAndSuppressesExpiredOrStoppedReports() throws {
        let provider = MutableTravelProvider()
        let start = travel(version: 1, state: .started, at: time(30), expiry: time(330))
        provider.value = .available([start])
        var schedule = DemoSchedule(roadworksProvider: provider, boundaryClock: { _, now, _ in now })
        let boundary = schedule.afterTrack(0, at: time(60), scenario: .standard,
                                           newsEnabled: true, worksEnabled: true)
        #expect(boundary.decisions == [.newsReady, .roadworksReady])
        let queued = try #require(boundary.roadworksEvent)
        #expect(schedule.canStartTravel(queued, at: time(100), scenario: .standard))
        // 4:40 intact bulletin: travel was fresh at 10:01, not at 10:05:40.
        #expect(!schedule.canStartTravel(queued, at: time(340), scenario: .standard))
        let stopped = travel(version: 2, state: .stopped, at: time(120), expiry: time(420))
        provider.value = .available([stopped, start, start])
        #expect(!schedule.canStartTravel(queued, at: time(150), scenario: .standard))
        provider.value = .unavailable
        #expect(!schedule.canStartTravel(queued, at: time(160), scenario: .standard))
    }

    @Test func travelDeduplicatesOrdersVersionsAndRespectsInsertionInterval() throws {
        let provider = MutableTravelProvider()
        let start = travel(version: 1, state: .started, at: time(30), expiry: time(900))
        provider.value = .available([start, start])
        var schedule = DemoSchedule(roadworksProvider: provider, boundaryClock: { _, now, _ in now })
        let boundary = schedule.afterTrack(0, at: time(60), scenario: .standard,
                                           newsEnabled: false, worksEnabled: true)
        #expect(boundary.roadworksEvent == start)
        schedule.recordTravelStart(at: time(100))
        let change = travel(version: 2, state: .changed, at: time(110), expiry: time(900))
        provider.value = .available([change, start, change])
        let tooEarly = schedule.afterTrack(1, at: time(399), scenario: .standard,
                                           newsEnabled: false, worksEnabled: true)
        #expect(tooEarly.roadworksEvent == nil)
        let ready = schedule.afterTrack(2, at: time(400), scenario: .standard,
                                        newsEnabled: false, worksEnabled: true)
        #expect(ready.roadworksEvent == change)
        let stop = travel(version: 3, state: .cancelled, at: time(405), expiry: time(900))
        provider.value = .available([stop, start, change])
        #expect(!schedule.canStartTravel(change, at: time(406), scenario: .standard))
        let cancellation = schedule.afterTrack(3, at: time(420), scenario: .standard,
                                               newsEnabled: false, worksEnabled: true)
        #expect(cancellation.decisions == [.roadworksCancelled])
        #expect(cancellation.decisions.first?.message == "Travel report cancelled. Previous report suppressed.")
        #expect(cancellation.roadworksEvent == nil)
        provider.value = .unavailable
        #expect(schedule.afterTrack(4, at: time(440), scenario: .standard,
                                    newsEnabled: false, worksEnabled: true).decisions == [.roadworksUnavailable])
        provider.value = .available([])
        #expect(schedule.afterTrack(5, at: time(450), scenario: .standard,
                                    newsEnabled: false, worksEnabled: true).decisions.isEmpty)
    }

    @Test func unrelatedSuppressedPermitsDoNotHideFreshReports() {
        let provider = MutableTravelProvider()
        let fresh = travel(id: "fresh", version: 1, state: .started, at: time(30), expiry: time(100))
        let other = travel(id: "other", version: 1, state: .started, at: time(20), expiry: time(900))
        let expired = travel(id: "expired", version: 1, state: .started, at: time(40), expiry: time(60))
        let stopped = travel(id: "stopped", version: 2, state: .stopped, at: time(45), expiry: time(900))
        let cancelled = travel(id: "cancelled", version: 2, state: .cancelled, at: time(50), expiry: time(900))
        provider.value = .available([fresh, cancelled, expired, other, stopped, cancelled])
        var schedule = DemoSchedule(roadworksProvider: provider, boundaryClock: { _, now, _ in now })
        let first = schedule.afterTrack(0, at: time(60), scenario: .standard,
                                        newsEnabled: false, worksEnabled: true)
        #expect(first.decisions == [.roadworksCancelled, .roadReopened, .roadworksExpired, .roadworksReady])
        #expect(first.roadworksEvent == fresh)
        schedule.recordTravelStart(at: time(60))
        let tooEarly = schedule.afterTrack(1, at: time(359), scenario: .standard,
                                           newsEnabled: false, worksEnabled: true)
        #expect(tooEarly.decisions.isEmpty)
        #expect(tooEarly.roadworksEvent == nil)
        let next = schedule.afterTrack(2, at: time(360), scenario: .standard,
                                       newsEnabled: false, worksEnabled: true)
        #expect(next.decisions == [.roadworksReady])
        #expect(next.roadworksEvent == other)
    }

    @Test func equalVersionCancellationSuppressesClaimOfReopeningInEitherOrder() {
        let provider = MutableTravelProvider()
        let stop = travel(version: 2, state: .stopped, at: time(40), expiry: time(900))
        let cancel = travel(version: 2, state: .cancelled, at: time(40), expiry: time(900))
        for events in [[stop, cancel], [cancel, stop]] {
            provider.value = .available(events)
            var schedule = DemoSchedule(roadworksProvider: provider, boundaryClock: { _, now, _ in now })
            let decision = schedule.afterTrack(0, at: time(60), scenario: .standard,
                                               newsEnabled: false, worksEnabled: true)
            #expect(decision.decisions == [.roadworksCancelled])
            #expect(decision.roadworksEvent == nil)
        }
    }

    private func travel(id: String = "mock-permit", version: Int, state: RoadworksState,
                        at time: Date, expiry: Date) -> RoadworksEvent {
        RoadworksEvent(key: RoadworksKey(id: id, version: version), state: state,
                       actualAt: time, reportedAt: time, receivedAt: time, expiresAt: expiry,
                       sourceName: "Fixture works", audio: .fixture("travel"))
    }

    private func time(_ secondsAfterHour: TimeInterval) -> Date {
        DemoSchedule.bulletinHour.addingTimeInterval(secondsAfterHour)
    }
}

private final class MutableNewsProvider: HourlyNewsProvider {
    var value: NewsFeedSnapshot = .unavailable
    func snapshot(at time: Date) -> NewsFeedSnapshot { value }
}

private final class MutableTravelProvider: RoadworksProvider {
    var value: RoadworksSnapshot = .unavailable
    func snapshot(at time: Date) -> RoadworksSnapshot { value }
}
