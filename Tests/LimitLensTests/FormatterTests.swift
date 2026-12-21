import Foundation
import Testing
@testable import LimitLens

@Suite("Formatters")
struct FormatterTests {
    @Test("Fresh update timestamps read as just now")
    func freshUpdateTimestampsReadAsJustNow() {
        let now = Date(timeIntervalSince1970: 1_770_000_000)

        #expect(LimitFormatters.updatedText(now, relativeTo: now) == "Updated just now")
        #expect(LimitFormatters.updatedText(now.addingTimeInterval(-4), relativeTo: now) == "Updated just now")
    }

    @Test("Only the stale provider announces its own age", arguments: ProviderKind.allCases)
    func staleAge(provider: ProviderKind) {
        let now = Date(timeIntervalSince1970: 1_770_000_000)
        var retained = ProviderSnapshot.loading(provider)
        retained.state = .stale("Offline")
        var fresh = ProviderSnapshot.loading(provider == .codex ? .claude : .codex)
        fresh.state = .ready
        fresh.updatedAt = now
        #expect(LimitFormatters.staleReading(fresh, at: now) == nil)
        #expect(LimitFormatters.staleReading(retained, at: now) == "Stale · Age unknown")
        retained.updatedAt = now
        #expect(LimitFormatters.staleReading(retained, at: now) == "Stale · Under a minute old")
        let later = now.addingTimeInterval(720)
        #expect(LimitFormatters.staleReading(retained, at: later) == "Stale · 12 minutes old")
        retained.state = .ready
        #expect(LimitFormatters.staleReading(retained, at: later) == nil)
    }

    @Test("Refresh interval copy follows poller default")
    func refreshIntervalCopyFollowsPollerDefault() {
        #expect(LimitFormatters.coarseDuration(UsagePoller.defaultNormalInterval) == "1 minute")
    }
}
