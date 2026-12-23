import Foundation
import Testing
@testable import VitalCore

private func process(_ pid: Int32, _ parent: Int32, _ kind: CensusTaker.Kind, gb: UInt64 = 1, cores: Double = 0) -> CensusTaker.Process {
    .init(pid: pid, parent: parent, kind: kind, load: .init(bytes: gb << 30, cores: cores))
}

@Test func testsBelongToTheSessionThatStartedThem() {
    let census = CensusTaker.group([
        process(10, 1, .app("Ghostty")), process(20, 10, .plain), process(30, 20, .claude, gb: 2),
        process(40, 30, .plain), process(50, 40, .testRunner("vitest")), process(51, 50, .testRunner("vitest")), process(52, 51, .plain, gb: 3),
        process(60, 30, .testRunner("vitest")), process(70, 20, .testRunner("jest")),
        process(80, 30, .app("Chromium")), process(90, 1, .plain, gb: 9),
    ]) { $0 == 70 ? "api" : "shop" }
    #expect(census.owners[.tests] == .init(bytes: 7 << 30))
    #expect(census.owners[.claude] == .init(bytes: 4 << 30), "Claude, its shell and the browser it opened")
    #expect(census.owners[.app("Ghostty")] == .init(bytes: 2 << 30))
    #expect(census.sessions[30] == .init(bytes: 10 << 30), "a session answers for its tests too")
    let vitest = census.tests.first { $0.runner == "vitest" }
    #expect(vitest?.count == 2 && vitest?.sessionPID == 30 && vitest?.project == "shop", "a worker is not another run")
    #expect(census.tests.first { $0.runner == "jest" }?.sessionPID == nil)
}

@Test func aBackgroundSessionIsItsNearestClaudeProcess() {
    let census = CensusTaker.group([process(1000, 1, .claude), process(1001, 1000, .claude), process(1002, 1001, .plain)]) { _ in "" }
    #expect(census.sessions[1001] == .init(bytes: 2 << 30))
}

@Test func aLoopInTheProcessTableEnds() {
    #expect(CensusTaker.group([process(5, 6, .plain), process(6, 5, .plain)]) { _ in "" }.owners.isEmpty)
}

@Test(arguments: [
    (["node", "/repo/node_modules/.bin/vitest", "run"], "vitest"), (["node (vitest 1)"], "vitest"),
    (["node", "/x/node_modules/vitest/vitest.mjs"], "vitest"), (["node", "/x/playwright/cli.js", "test"], nil),
    (["node", "/x/.bin/playwright", "test"], "playwright"), (["node", "/x/.bin/playwright", "install"], nil),
    (["/usr/bin/swift", "test"], "swift test"), (["go", "build"], nil), (["vim", "jest.config.ts"], nil), ([], nil),
] as [([String], String?)])
func recognizesTestRunners(arguments: [String], expected: String?) {
    #expect(CensusTaker.testRunner(arguments) == expected)
}

@Test func namesAppsTheWayPeopleDo() {
    #expect(CensusTaker.appName("/Applications/Google Chrome.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper") == "Chrome")
    #expect(CensusTaker.appName("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder") == nil)
    #expect(CensusTaker.isClaudeCode("/Users/me/.local/share/claude/versions/2.1.0"))
    #expect(!CensusTaker.isClaudeCode("/Applications/Claude.app/Contents/MacOS/claude"))
}

@Test func argumentsNeverIncludeTheEnvironment() {
    var data = withUnsafeBytes(of: Int32(2)) { Data($0) }
    data.append(Data("/bin/tool\0\0\0\0tool\0--flag\0SECRET=1\0".utf8))
    #expect(ProcessProbe.parse(data) == ["tool", "--flag"])
    #expect(ProcessProbe.parse(Data([1, 0])) == [])
}

@Test func measuresThisVeryProcess() {
    let taker = CensusTaker()
    #expect(!taker.take().measuredCores)
    let end = Date().addingTimeInterval(0.3)
    var x = 0.0
    while Date() < end { x += 1 }
    let census = taker.take()
    #expect(census.measuredCores && x > 0)
    let run = census.tests.first { $0.load.cores > 0.3 }
    #expect(run != nil, "this busy test run should be visible: \(census.tests)")
    #expect(ProcessProbe.workingDirectory(of: getpid()) == FileManager.default.currentDirectoryPath)
}
