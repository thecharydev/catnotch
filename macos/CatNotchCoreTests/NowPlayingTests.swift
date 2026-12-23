import Foundation
import Testing
@testable import CatNotchCore

private func line(_ payload: String, diff: Bool = false) -> String {
    #"{"type":"data","diff":\#(diff),"payload":\#(payload)}"#
}

private let track = #"{"bundleIdentifier":"com.spotify.client","title":"Song","artist":"Band","album":"LP","playing":true,"elapsedTimeMicros":10000000,"durationMicros":200000000,"timestampEpochMicros":1762000000000000}"#

@Suite(.tags(.unit, .media))
struct NowPlayingUnitTests {

@Test func streamReadsATrack() {
    var s = NowPlayingStream()
    let data = s.feed(line(track))
    #expect(data)
    let n = s.current
    #expect(n?.title == "Song" && n?.artist == "Band" && n?.album == "LP")
    #expect(n?.sourceAppId == "com.spotify.client")
    #expect(n?.isPlaying == true)
    #expect(n?.elapsed == 10 && n?.duration == 200)
}

@Test func diffMergesAndNullRemoves() {
    var s = NowPlayingStream()
    s.feed(line(track))
    s.feed(line(#"{"playing":false}"#, diff: true))
    #expect(s.current?.isPlaying == false)
    #expect(s.current?.title == "Song") // kept from the full line
    s.feed(line(#"{"artist":null}"#, diff: true))
    #expect(s.current?.artist == "")
    s.feed(line(#"{"title":null}"#, diff: true))
    #expect(s.current == nil) // no title, nothing playing
}

@Test func fullLineReplacesEverything() {
    var s = NowPlayingStream()
    s.feed(line(track))
    s.feed(line(#"{"bundleIdentifier":"com.apple.Safari","title":"Tab"}"#))
    #expect(s.current?.artist == "")
    #expect(s.current?.sourceAppId == "com.apple.Safari")
}

@Test func junkAndOtherLinesAreIgnored() {
    var s = NowPlayingStream()
    let junk = s.feed("not json"), other = s.feed(#"{"type":"error"}"#)
    #expect(!junk && !other)
    #expect(s.current == nil)
}

@Test func artworkDecodesFromBase64() {
    var s = NowPlayingStream()
    s.feed(line(#"{"bundleIdentifier":"a","title":"t","artworkData":"AQID"}"#))
    #expect(s.current?.artwork == Data([1, 2, 3]))
}

@Test func resetForgetsTheTrack() {
    var s = NowPlayingStream()
    s.feed(line(track))
    s.reset()
    #expect(s.current == nil)
    s.feed(line(#"{"playing":true}"#, diff: true))
    #expect(s.current == nil) // nothing left to merge into
}

@Test func positionMovesOnWhilePlayingOnly() {
    var s = NowPlayingStream()
    s.feed(line(track))
    let at = Date(timeIntervalSince1970: 1_762_000_000)
    #expect(s.current?.position(at: at.addingTimeInterval(5)) == 15)
    #expect(s.current?.position(at: at.addingTimeInterval(-5)) == 10) // a clock behind the timestamp never rewinds
    #expect(s.current?.position(at: at.addingTimeInterval(500)) == 200) // stops at the end
    s.feed(line(#"{"playing":false}"#, diff: true))
    #expect(s.current?.position(at: at.addingTimeInterval(5)) == 10)
}

@Test func transportKeysAreMediaRemotes() {
    #expect([Transport.play, .pause, .playPause, .next, .previous].map(\.rawValue) == [0, 1, 2, 4, 5])
}

@Test func dominantColorPrefersColourOverGrey() {
    // Two red pixels and six grey: the red should win.
    let red: [UInt8] = [220, 20, 20, 255], grey: [UInt8] = [128, 128, 128, 255]
    let c = DominantColor.of(rgba: Array([red, red, grey, grey, grey, grey, grey, grey].joined()))
    #expect(c != nil && c!.red > c!.green + 0.3)
}

@Test func dominantColorOfGreyAndEmpty() {
    let c = DominantColor.of(rgba: [100, 100, 100, 255])
    #expect(c != nil && abs(c!.red - 100.0 / 255) < 0.001)
    #expect(DominantColor.of(rgba: []) == nil)
}

@Test func trackTimeText() {
    #expect(TrackTime.text(0) == "00:00")
    #expect(TrackTime.text(59.9) == "00:59") // rounds down
    #expect(TrackTime.text(125) == "02:05")
    #expect(TrackTime.text(3600) == "1:00:00")
    #expect(TrackTime.text(3725) == "1:02:05")
    #expect(TrackTime.text(-4) == "00:00")
}

@Test func autoplayGapKeepsTrackVisible() {
    var stream = NowPlayingStream()
    var tracker = NowPlayingTracker()
    let t0 = Date(timeIntervalSince1970: 1_762_000_000)

    stream.feed(line(track))
    tracker.update(with: stream.current, at: t0)
    #expect(tracker.current(at: t0)?.title == "Song")

    // Between autoplay songs, MediaRemote briefly reports no track (title: null).
    stream.feed(line(#"{"title":null}"#, diff: true))
    tracker.update(with: stream.current, at: t0.addingTimeInterval(0.2))
    #expect(tracker.current(at: t0.addingTimeInterval(0.2))?.title == "Song")
    #expect(tracker.current(at: t0.addingTimeInterval(1.0))?.title == "Song")

    // Next autoplay song arrives within the grace period.
    stream.feed(line(#"{"bundleIdentifier":"com.spotify.client","title":"Next Song","artist":"Band","playing":true}"#))
    tracker.update(with: stream.current, at: t0.addingTimeInterval(1.1))
    #expect(tracker.current(at: t0.addingTimeInterval(1.1))?.title == "Next Song")
    #expect(tracker.nextDeadline == nil)
}

@Test func trackHidesAfterGraceWhenStopped() {
    var tracker = NowPlayingTracker()
    var stream = NowPlayingStream()
    let t0 = Date(timeIntervalSince1970: 1_762_000_000)

    stream.feed(line(track))
    tracker.update(with: stream.current, at: t0)

    // Player stops or quits: no track arrives before the grace period ends.
    let stopAt = t0.addingTimeInterval(1)
    tracker.update(with: nil, at: stopAt)
    #expect(tracker.current(at: stopAt.addingTimeInterval(NowPlayingTracker.hideGrace - 0.1))?.title == "Song")
    #expect(tracker.nextDeadline == stopAt.addingTimeInterval(NowPlayingTracker.hideGrace))
    let expiredEarly = tracker.tick(at: stopAt.addingTimeInterval(NowPlayingTracker.hideGrace - 0.1))
    #expect(!expiredEarly)

    // Repeated nil updates do not extend the grace period.
    tracker.update(with: nil, at: stopAt.addingTimeInterval(1.0))
    #expect(tracker.nextDeadline == stopAt.addingTimeInterval(NowPlayingTracker.hideGrace))

    // Once grace elapses, the track is dropped.
    let expiredAt = stopAt.addingTimeInterval(NowPlayingTracker.hideGrace)
    #expect(tracker.current(at: expiredAt) == nil)
    let expiredOnTime = tracker.tick(at: expiredAt)
    #expect(expiredOnTime)
    #expect(tracker.nextDeadline == nil)
}

@Test func pausedTrackExpiresAfterThirtyMinutesButHidesOnQuit() {
    var stream = NowPlayingStream()
    var tracker = NowPlayingTracker()
    let t0 = Date(timeIntervalSince1970: 1_762_000_000)

    stream.feed(line(track))
    stream.feed(line(#"{"playing":false}"#, diff: true))
    tracker.update(with: stream.current, at: t0)
    #expect(tracker.current(at: t0.addingTimeInterval(NowPlayingTracker.pauseTimeout - 1))?.title == "Song")
    #expect(tracker.current(at: t0.addingTimeInterval(NowPlayingTracker.pauseTimeout)) == nil)

    // Quitting while paused uses the short hide grace, not the 30-minute pause timeout.
    let quitAt = t0.addingTimeInterval(10)
    tracker.update(with: nil, at: quitAt)
    #expect(tracker.nextDeadline == quitAt.addingTimeInterval(NowPlayingTracker.hideGrace))
    let expiredOnQuit = tracker.tick(at: quitAt.addingTimeInterval(NowPlayingTracker.hideGrace))
    #expect(expiredOnQuit)
    #expect(tracker.current(at: quitAt.addingTimeInterval(NowPlayingTracker.hideGrace)) == nil)
}

@Test func fractionIsHowFarThrough() {
    var s = NowPlayingStream()
    s.feed(line(track)) // 10 s of 200 s at the timestamp
    let at = Date(timeIntervalSince1970: 1_762_000_000)
    #expect(s.current?.fraction(at: at) == 0.05)
    #expect(s.current?.fraction(at: at.addingTimeInterval(90)) == 0.5)
    s.feed(line(#"{"durationMicros":null}"#, diff: true))
    #expect(s.current?.fraction(at: at) == 0) // unknown length
}

@Test func rapidAdapterExitsStopOnTheThirdExit() {
    var policy = NowPlayingRestartPolicy()
    let restart1 = policy.shouldRestart(after: .seconds(1))
    #expect(restart1)
    let restart2 = policy.shouldRestart(after: .seconds(1))
    #expect(restart2)
    let restart3 = policy.shouldRestart(after: .seconds(1))
    #expect(!restart3)
    let restart4 = policy.shouldRestart(after: .seconds(1))
    #expect(!restart4)
}

@Test func healthyAdapterRunsDoNotExhaustRestarts() {
    var policy = NowPlayingRestartPolicy()
    for _ in 0..<10 {
        let restart = policy.shouldRestart(after: .seconds(86_400))
        #expect(restart)
    }
}

@Test func healthyAdapterRunResetsPriorFailures() {
    var policy = NowPlayingRestartPolicy()
    let firstFailure = policy.shouldRestart(after: .seconds(1))
    #expect(firstFailure)
    let secondFailure = policy.shouldRestart(after: .seconds(1))
    #expect(secondFailure)
    let healthyRun = policy.shouldRestart(after: .seconds(60))
    #expect(healthyRun)
    let nextFailure = policy.shouldRestart(after: .seconds(1))
    #expect(nextFailure)
    let thirdFailure = policy.shouldRestart(after: .seconds(1))
    #expect(!thirdFailure)
}

@Test func adapterRunBelowHealthyThresholdDoesNotResetFailures() {
    var policy = NowPlayingRestartPolicy()
    let firstFailure = policy.shouldRestart(after: .zero)
    #expect(firstFailure)
    let secondFailure = policy.shouldRestart(after: .seconds(59) + .milliseconds(999))
    #expect(secondFailure)
    let thirdFailure = policy.shouldRestart(after: .seconds(59) + .milliseconds(999))
    #expect(!thirdFailure)
}

@Test func invalidArtworkDataAndNegativeTimingsAreHandledSafely() {
    var s = NowPlayingStream()
    s.feed(line(#"{"bundleIdentifier":"a","title":"t","artworkData":"%%%not-base64%%%","elapsedTimeMicros":-5000000,"durationMicros":-1000000}"#))
    #expect(s.current?.artwork == nil)
    #expect(s.current?.elapsed == -5)
    #expect(s.current?.duration == -1)
    let at = Date(timeIntervalSince1970: 1_762_000_000)
    #expect(s.current?.fraction(at: at) == 0)
    #expect(TrackTime.text(s.current?.elapsed ?? 0) == "00:00")
}
}
