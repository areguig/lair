@testable import Lair
import Testing

@MainActor struct DemoFrameTests {
    @Test func readsOneOrSeveralTimes() throws {
        #expect(try Demo.frameTimes("3") == [3])
        #expect(try Demo.frameTimes("0,12.5, 40") == [0, 12.5, 40])
    }

    @Test(arguments: ["", "abc", "3,abc", "3,,5", "3,", "-1", "nan", "inf", "3;5"])
    func oneBadTimeRefusesThemAll(_ text: String) {
        #expect(throws: Demo.FrameError.notTimes(text)) { try Demo.frameTimes(text) }
    }

    @Test func aTimePastTheEndIsAnError() throws {
        try Demo.check([0, 60, 118], length: 118)
        #expect(throws: Demo.FrameError.pastTheEnd([118.5, 200], length: 118)) { try Demo.check([3, 118.5, 200], length: 118) }
    }

    @Test func aClipIsNamedOrTheStory() throws {
        #expect(try Demo.clip(nil) == .story)
        #expect(try Demo.clip("french") == .french)
        #expect(throws: Demo.FrameError.notAClip("x")) { try Demo.clip("x") }
    }

    @Test func everyTimeHasItsOwnFile() {
        #expect([3, 12.5, 118].map(Demo.frameName) == ["003.0.png", "012.5.png", "118.0.png"])
        #expect(Demo.frameName(3.01) == "003.01.png")
        #expect(Set([3, 3.01, 3.04, 3.049, 30.1].map(Demo.frameName)).count == 5)
    }
}
