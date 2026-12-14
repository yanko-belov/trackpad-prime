// Used only by scripts/test-core.sh on machines without the XCTest framework.
// The ordinary SwiftPM test target continues to use Apple's XCTest.
import Foundation

open class XCTestCase {
    public init() {}
    open func setUp() {}
    open func tearDown() {}
    open func setUpWithError() throws {}
    open func tearDownWithError() throws {}
}

public private(set) var assertionFailureCount = 0

public func XCTFail(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    assertionFailureCount += 1
    print("FAIL \(file):\(line): \(message)")
}

public func XCTAssertEqual<T: Equatable>(
    _ actual: @autoclosure () throws -> T,
    _ expected: @autoclosure () throws -> T,
    _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath,
    line: UInt = #line
) {
    do {
        let actualValue = try actual()
        let expectedValue = try expected()
        guard actualValue != expectedValue else { return }
        XCTFail("\(actualValue) != \(expectedValue) \(message())", file: file, line: line)
    } catch { XCTFail("Unexpected error: \(error) \(message())", file: file, line: line) }
}

public func XCTAssertThrowsError<T>(_ expression: @autoclosure () throws -> T,
                                    _ message: @autoclosure () -> String = "",
                                    file: StaticString = #filePath, line: UInt = #line,
                                    _ errorHandler: (Error) -> Void = { _ in }) {
    do {
        _ = try expression()
        XCTFail("Expected an error. \(message())", file: file, line: line)
    } catch { errorHandler(error) }
}

public func runPortableTest(_ name: String, test: XCTestCase, body: () throws -> Void) {
    let before = assertionFailureCount
    do {
        try test.setUpWithError()
        test.setUp()
        defer { test.tearDown() }
        try body()
    } catch { XCTFail("\(name) threw: \(error)") }
    do { try test.tearDownWithError() }
    catch { XCTFail("\(name) teardown threw: \(error)") }
    if assertionFailureCount != before { print("FAILED \(name)") }
}
