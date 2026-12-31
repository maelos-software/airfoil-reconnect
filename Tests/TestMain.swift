// Tests for the decisions in Sources/. Run with ../test.sh.
// A tiny assertion runner keeps the build to a single swiftc call (no XCTest bundle or SwiftPM).

import Darwin

struct Runner {
    private(set) var passed = 0
    private(set) var failed = 0

    mutating func check(_ condition: Bool, _ name: String, file: StaticString = #file, line: UInt = #line) {
        if condition {
            passed += 1
        } else {
            failed += 1
            print("FAIL \(file):\(line): \(name)")
        }
    }

    mutating func equal<Value: Equatable>(
        _ actual: Value, _ expected: Value, _ name: String, file: StaticString = #file, line: UInt = #line
    ) {
        if actual != expected { print("  expected \(expected), got \(actual)") }
        check(actual == expected, name, file: file, line: line)
    }
}

@main
enum AirfoilReconnectTests {
    @MainActor
    static func main() async {
        var t = Runner()
        testRetryStep(&t)
        testRoomTracker(&t)
        testSonosReply(&t)
        testOverview(&t)
        await testReconnector(&t)
        print("\(t.passed) passed, \(t.failed) failed")
        if t.failed > 0 { exit(1) }
    }
}
