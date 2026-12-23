import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .onboarding))
struct LaunchExperienceUnitTests {

@Test func launchExperiencePrioritizesMoveToApplicationsOverWelcome() {
    let fresh = StoreData()
    let resolved = LaunchExperience.resolve(data: fresh, shouldPromptMove: true)
    #expect(resolved.mode == .moveToApplications)
    #expect(resolved.markExistingUserCompleted == false)
}

@Test func launchExperiencePlaysWelcomeOnceForFreshInstall() {
    var data = StoreData()
    let first = LaunchExperience.resolve(data: data, shouldPromptMove: false)
    #expect(first.mode == .welcome)
    #expect(first.markExistingUserCompleted == false)

    data.hasCompletedWelcome = true
    let second = LaunchExperience.resolve(data: data, shouldPromptMove: false)
    #expect(second.mode == .idle)
    #expect(second.markExistingUserCompleted == false)
}

@Test func launchExperienceSkipsWelcomeForExistingUsersUpgrading() {
    var existingWithSettings = StoreData()
    existingWithSettings.seenVersion = "2.0.11"
    let r1 = LaunchExperience.resolve(data: existingWithSettings, shouldPromptMove: false)
    #expect(r1.mode == .idle)
    #expect(r1.markExistingUserCompleted == true)

    var existingWithTask = StoreData()
    existingWithTask.tasks = [StoreTask(id: "1", label: "Ship", done: false, due: nil)]
    let r2 = LaunchExperience.resolve(data: existingWithTask, shouldPromptMove: false)
    #expect(r2.mode == .idle)
    #expect(r2.markExistingUserCompleted == true)
}

@Test func welcomeCatPoseTimelinePhases() {
    let start = WelcomeCatPose.evaluate(at: 0)
    #expect(start.notchStretch == 0)
    #expect(start.eyeOpen == 0)

    let stretched = WelcomeCatPose.evaluate(at: 0.30)
    #expect(stretched.notchStretch == 1)
    #expect(stretched.eyeOpen == 0)

    let eyesOpened = WelcomeCatPose.evaluate(at: 0.70)
    #expect(eyesOpened.eyeOpen == 1)

    let peeked = WelcomeCatPose.evaluate(at: 1.20)
    #expect(peeked.peekProgress == 1)

    let glancing = WelcomeCatPose.evaluate(at: 1.325)
    #expect(glancing.lookX != 0)

    let waving = WelcomeCatPose.evaluate(at: 2.0)
    #expect(waving.waveLift > 0.9)
}

@Test func welcomeCatPoseClampsNegativeAndPastDurationElapsedTimes() {
    #expect(WelcomeCatPose.evaluate(at: -1.5) == WelcomeCatPose.evaluate(at: 0))
    let pastEnd = WelcomeCatPose.evaluate(at: WelcomeCatPose.totalDuration + 5.0)
    #expect(pastEnd == WelcomeCatPose.evaluate(at: WelcomeCatPose.totalDuration))
    #expect(pastEnd.notchStretch == 1)
    #expect(pastEnd.eyeOpen == 1)
    #expect(pastEnd.peekProgress == 1)
    #expect(pastEnd.waveLift == 0)
}
}
