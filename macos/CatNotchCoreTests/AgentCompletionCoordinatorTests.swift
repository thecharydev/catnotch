import Foundation
import Testing
@testable import CatNotchCore

@Suite(.tags(.unit, .subagents)) struct AgentCompletionCoordinatorTests {
    private final class Clock: @unchecked Sendable {
        var now = Date(timeIntervalSince1970: 1_700_000_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    @Test func parentOnlySessionShowsSessionFinishedWithSuccessAccentAndSound() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let decision = coordinator.handle(
            AgentCompletionEvent(
                app: .claude,
                providerLabel: "Claude",
                sessionId: "p1",
                taskName: "Refactor auth",
                projectName: "catNotch"
            ),
            mode: .smart,
            currentBanner: nil
        )
        #expect(decision?.playSound == true)
        #expect(decision?.banner?.kind == .parent)
        #expect(decision?.banner?.accent == .success)
        #expect(decision?.banner?.title == "Session finished")
        #expect(decision?.banner?.subtitle == "Refactor auth • catNotch")
        #expect(decision?.banner?.autoDismissAfter == 2.0)
        #expect(decision?.banner?.providerLabel == "Claude")
    }

    @Test func singleSubagentInSmartModeShowsMutedNoSoundAndShortDismiss() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let decision = coordinator.handle(
            AgentCompletionEvent(
                app: .claude,
                providerLabel: "Claude",
                sessionId: "p1",
                parentSessionId: "p1",
                agentId: "a1",
                taskName: "Explore",
                projectName: "catNotch",
                isSubagent: true
            ),
            mode: .smart,
            currentBanner: nil
        )
        #expect(decision?.playSound == false)
        #expect(decision?.banner?.kind == .subagent(count: 1))
        #expect(decision?.banner?.accent == .muted)
        #expect(decision?.banner?.title == "Sub-agent finished")
        #expect(decision?.banner?.subtitle == "Explore • catNotch")
        #expect(decision?.banner?.autoDismissAfter == 1.5)
    }

    @Test func multipleSubagentsCoalesceInPlaceWithinThreeSeconds() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        var current: AgentCompletionBanner?

        for i in 1...4 {
            clock.advance(0.6)
            let decision = coordinator.handle(
                AgentCompletionEvent(
                    app: .claude,
                    providerLabel: "Claude",
                    sessionId: "p1",
                    parentSessionId: "p1",
                    agentId: "a\(i)",
                    taskName: "Worker \(i)",
                    projectName: "catNotch",
                    isSubagent: true
                ),
                mode: .smart,
                currentBanner: current
            )
            #expect(decision?.playSound == false)
            current = decision?.banner
            #expect(current?.id == "subagent-group:claude:p1")
        }

        #expect(current?.kind == .subagent(count: 4))
        #expect(current?.title == "4 sub-agents finished")
        #expect(current?.subtitle == "catNotch")
        #expect(current?.autoDismissAfter == 1.5)
    }

    @Test func subagentOutsideThreeSecondWindowStartsFreshGroup() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let first = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "s1", parentSessionId: "p1", taskName: "Lint", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        #expect(first?.banner?.title == "Sub-agent finished")

        clock.advance(3.5)
        let second = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "s2", parentSessionId: "p1", taskName: "Test", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        #expect(second?.banner?.kind == .subagent(count: 1))
        #expect(second?.banner?.title == "Sub-agent finished")
    }

    @Test func nestedSubagentsResolveRecursivelyToRootParent() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        coordinator.recordParent(childId: "sub1", parentId: "root", app: .antigravity)
        coordinator.recordParent(childId: "sub2", parentId: "sub1", app: .antigravity)
        coordinator.recordParent(childId: "sub3", parentId: "sub2", app: .antigravity)

        let d1 = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "sub3", parentSessionId: "sub2", taskName: "Deep", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        clock.advance(0.5)
        let d2 = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "sub1", parentSessionId: "root", taskName: "Mid", isSubagent: true),
            mode: .smart,
            currentBanner: d1?.banner
        )
        #expect(d1?.banner?.rootSessionId == "root")
        #expect(d2?.banner?.rootSessionId == "root")
        #expect(d2?.banner?.title == "2 sub-agents finished")
    }

    @Test func parentCompletionSupersedesGroupedSubagentsAndClearsWindow() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let sub = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a1", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        clock.advance(0.4)
        let parent = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", projectName: "catNotch"),
            mode: .smart,
            currentBanner: sub?.banner
        )
        #expect(parent?.banner?.kind == .parent)
        #expect(parent?.banner?.title == "Session finished")
        #expect(parent?.playSound == true)

        // A late sub-agent completion while the parent banner is still showing does not clobber it.
        clock.advance(0.2)
        let lateSub = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a2", isSubagent: true),
            mode: .smart,
            currentBanner: parent?.banner
        )
        #expect(lateSub == nil)

        // After the parent banner is gone, a new sub-agent starts at 1 (not 2).
        clock.advance(0.5)
        let nextSub = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a3", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        #expect(nextSub?.banner?.kind == .subagent(count: 1))
    }

    @Test func independentSessionsNeverCoalesceTogether() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let s1 = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "c1", parentSessionId: "parentA", isSubagent: true),
            mode: .smart,
            currentBanner: nil
        )
        clock.advance(0.3)
        let s2 = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "c2", parentSessionId: "parentB", isSubagent: true),
            mode: .smart,
            currentBanner: s1?.banner
        )
        #expect(s1?.banner?.rootSessionId == "parentA")
        #expect(s2?.banner?.rootSessionId == "parentB")
        #expect(s2?.banner?.kind == .subagent(count: 1))
        #expect(s2?.banner?.title == "Sub-agent finished")
    }

    @Test func allModeShowsIndividualBannersWithSoundForParentAndSubagents() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let s1 = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a1", taskName: "Explore", isSubagent: true),
            mode: .all,
            currentBanner: nil
        )
        clock.advance(0.2)
        let s2 = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a2", taskName: "Review", isSubagent: true),
            mode: .all,
            currentBanner: s1?.banner
        )
        #expect(s1?.playSound == true && s2?.playSound == true)
        #expect(s1?.banner?.title == "Sub-agent finished" && s2?.banner?.title == "Sub-agent finished")
        #expect(s1?.banner?.id != s2?.banner?.id)
        #expect(s1?.banner?.accent == .muted)
    }

    @Test func mainOnlySuppressesSubagentsButPreservesParentsAndUnknowns() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let sub = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1", parentSessionId: "p1", agentId: "a1", isSubagent: true),
            mode: .mainOnly,
            currentBanner: nil
        )
        #expect(sub == nil)

        let parent = coordinator.handle(
            AgentCompletionEvent(app: .claude, providerLabel: "Claude", sessionId: "p1"),
            mode: .mainOnly,
            currentBanner: nil
        )
        #expect(parent?.banner?.kind == .parent)
        #expect(parent?.playSound == true)
    }

    @Test func duplicateEventsAreDeduplicatedWithinWindow() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let first = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "ag1", dedupKey: "ag1"),
            mode: .smart,
            currentBanner: nil
        )
        clock.advance(5)
        let dup = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "ag1", dedupKey: "ag1"),
            mode: .smart,
            currentBanner: first?.banner
        )
        #expect(first != nil)
        #expect(dup == nil)
    }

    @Test func rapidBurstOfTenSubagentsCoalescesIntoSingleBannerWithoutQueueing() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        var current: AgentCompletionBanner?

        for i in 1...10 {
            clock.advance(0.1)
            let decision = coordinator.handle(
                AgentCompletionEvent(
                    app: .claude,
                    providerLabel: "Claude CLI",
                    sessionId: "main-1",
                    parentSessionId: "main-1",
                    agentId: "worker-\(i)",
                    taskName: "Task \(i)",
                    projectName: "catNotch",
                    isSubagent: true
                ),
                mode: .smart,
                currentBanner: current
            )
            current = decision?.banner
            #expect(decision?.playSound == false)
            #expect(current?.id == "subagent-group:claude:main-1")
        }

        #expect(current?.title == "10 sub-agents finished")
        #expect(current?.kind == .subagent(count: 10))
    }

    @Test func cyclicParentMetadataTerminatesSafely() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        coordinator.recordParent(childId: "a", parentId: "b", app: .codex)
        coordinator.recordParent(childId: "b", parentId: "a", app: .codex)

        let root = coordinator.rootParent(of: "a", app: .codex)
        #expect(root == "a" || root == "b")
    }

    @Test func noteTurnStartedAllowsNextTurnCompletionWithinFallbackWindow() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let first = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "t1"),
            mode: .smart,
            currentBanner: nil
        )
        #expect(first != nil)

        clock.advance(0.5)
        let dup = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "t1"),
            mode: .smart,
            currentBanner: first?.banner
        )
        #expect(dup == nil)

        coordinator.noteTurnStarted(app: .codex, sessionId: "t1")
        clock.advance(0.5)
        let nextTurn = coordinator.handle(
            AgentCompletionEvent(app: .codex, providerLabel: "Codex", sessionId: "t1"),
            mode: .smart,
            currentBanner: first?.banner
        )
        #expect(nextTurn != nil)
    }

    @Test func noteTurnStartedAllowsConsecutiveExplicitDedupKeyCompletions() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let first = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "ag1", dedupKey: "ag1"),
            mode: .smart,
            currentBanner: nil
        )
        #expect(first != nil)

        // Same turn from second source (e.g. DB poll) is still deduplicated.
        clock.advance(2)
        let dup = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "ag1", dedupKey: "ag1"),
            mode: .smart,
            currentBanner: first?.banner
        )
        #expect(dup == nil)

        // New turn starts -> next completion within 30s is allowed.
        coordinator.noteTurnStarted(app: .antigravity, sessionId: "ag1")
        clock.advance(3)
        let secondTurn = coordinator.handle(
            AgentCompletionEvent(app: .antigravity, providerLabel: "Antigravity", sessionId: "ag1", dedupKey: "ag1"),
            mode: .smart,
            currentBanner: nil
        )
        #expect(secondTurn != nil)
    }

    @Test func missingProviderMetadataPreservesParentCompletionBehavior() {
        let clock = Clock()
        let coordinator = AgentCompletionCoordinator(now: { clock.now })
        let decision = coordinator.handle(
            AgentCompletionEvent(
                app: .claude,
                providerLabel: "Claude",
                sessionId: "unknown-1",
                parentSessionId: nil,
                agentId: nil,
                taskName: nil,
                projectName: nil,
                isSubagent: false
            ),
            mode: .smart,
            currentBanner: nil
        )
        #expect(decision?.banner?.kind == .parent)
        #expect(decision?.banner?.title == "Session finished")
        #expect(decision?.banner?.subtitle == nil)
        #expect(decision?.playSound == true)
    }
}
