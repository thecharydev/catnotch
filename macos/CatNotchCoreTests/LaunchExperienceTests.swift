import Foundation
import Testing
@testable import CatNotchCore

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
    #expect(peeked.pawProgress == 1)

    let glancing = WelcomeCatPose.evaluate(at: 1.325)
    #expect(glancing.lookX != 0)

    let waving = WelcomeCatPose.evaluate(at: 2.0)
    #expect(waving.waveLift > 0.9)

    let done = WelcomeCatPose.evaluate(at: 2.8)
    #expect(done.transitionToHome == 1)
}
