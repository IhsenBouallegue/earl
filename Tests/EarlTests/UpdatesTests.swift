import Testing
@testable import Earl
@testable import EarlCore
@testable import EarlAudio
@testable import EarlStages
@testable import EarlWhisper
@testable import EarlFluid
@testable import EarlLLM

struct UpdatesTests {
    @Test func installsOnlyWhenNothingIsGoingOn() {
        #expect(Updates.mayInstallNow(busy: false, serving: false, downloading: false))
        #expect(!Updates.mayInstallNow(busy: true, serving: false, downloading: false))
        #expect(!Updates.mayInstallNow(busy: false, serving: true, downloading: false))
        #expect(!Updates.mayInstallNow(busy: false, serving: false, downloading: true))
        #expect(!Updates.mayInstallNow(busy: true, serving: true, downloading: true))
    }

    @Test func noFeedMeansNoUpdater() {
        #expect(!Updates.hasFeed)
    }
}
