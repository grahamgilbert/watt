import AppKit
import XCTest
@testable import Watt

final class StatusItemTests: XCTestCase {
    @MainActor func testDrawingLeavesReadingsAndIndicatorClickableThroughButton() {
        _ = NSApplication.shared
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 24))
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 52, height: 24))
        let ribbon = Ribbon(frame: button.bounds)
        host.addSubview(button)
        button.addSubview(ribbon)

        for mode in KeepAwake.Mode.allCases {
            ribbon.keepAwakeMode = mode
            button.frame.size.width = 52 + ribbon.indicatorWidth
            ribbon.frame = button.bounds
            XCTAssertTrue(host.hitTest(NSPoint(x: 12, y: 12)) === button)
            XCTAssertTrue(host.hitTest(NSPoint(x: button.frame.maxX - 4, y: 12)) === button)
        }
    }
}
