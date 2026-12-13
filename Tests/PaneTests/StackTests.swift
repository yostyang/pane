import XCTest
import AppKit
@testable import Pane

final class StackTests: XCTestCase {
    private let display = SplitDisplay(uuid: "wide", name: "Wide",
        visible: CGRect(x: 0, y: 0, width: 5120, height: 2130), scale: 1)
    private let tile = ZoneTile(displayUUID: "wide", index: 1, name: "中间 1/2",
        rect: CGRect(x: 1288, y: 38, width: 2544, height: 2114))

    private func window(_ id: UInt32, frame: CGRect? = nil) -> LiveWindow {
        LiveWindow(id: id, pid: 123, appKey: "app", appName: "Writer", title: "Document \(id)",
            frame: frame ?? tile.rect, displayUUID: "wide")
    }

    private func stacks(_ windows: [LiveWindow]) -> [ZoneStack] {
        ZoneOccupancy.stacks(windows: windows, displays: [display], tiles: [tile], primaryHeight: 2160)
    }

    func testSameZoneNeedsTwoDistinctWindowsAndMutualCoverage() {
        let a = window(1), b = window(2)
        XCTAssertTrue(stacks([a, a]).isEmpty)
        XCTAssertTrue(stacks([a, window(2, frame: display.visible)]).isEmpty)
        XCTAssertTrue(stacks([a, window(2, frame: tile.rect.insetBy(dx: 500, dy: 400))]).isEmpty)
        let edge = tile.rect.offsetBy(dx: tile.rect.width / 4, dy: 0)
        XCTAssertEqual(stacks([a, window(2, frame: edge)]).count, 1)
        XCTAssertTrue(stacks([a, window(2, frame: edge.offsetBy(dx: 1, dy: 0))]).isEmpty)
        var closed = b; closed.canMove = false
        XCTAssertTrue(stacks([a, closed]).isEmpty)
    }

    func testSplitRowsAndNegativeOriginScreensStayIndependent() {
        let domain = "com.yost.pane.rail.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let screens = [display, SplitDisplay(uuid: "left", name: "Left",
            visible: CGRect(x: -1920, y: 400, width: 1920, height: 1080), scale: 2)]
        let prefs = SplitPrefs(defaults)
        for screen in screens {
            XCTAssertTrue(prefs.save(LayoutConfiguration(columns: [60,40], rows: [[], [35,65]], gap: 8), for: screen.uuid))
        }
        let tiles = ZoneTiles.current(displays: screens, prefs: prefs, primaryHeight: 2160)
        XCTAssertEqual(tiles.count, 6)
        let windows = [window(1, frame: tiles[1].rect), window(2, frame: tiles[4].rect),
                       window(3, frame: tiles[5].rect), window(4, frame: tiles[4].rect)]
        let result = ZoneOccupancy.stacks(windows: windows, displays: screens, tiles: tiles, primaryHeight: 2160)
        XCTAssertEqual(result.map(\.id), ["left#1"])
        XCTAssertEqual(result.first?.tabs.map(\.id), [2, 4])
        XCTAssertTrue(ZoneOccupancy.stacks(windows: windows, displays: [display], tiles: tiles, primaryHeight: 2160).isEmpty)
    }

    func testSelectionChangesButOrderDoesNotJumpAndStaleClicksAreRejected() throws {
        let old = try XCTUnwrap(stacks([window(1), window(2)]).first)
        let new = try XCTUnwrap(stacks([window(2), window(3), window(1)]).first).keepingOrder(from: [old])
        XCTAssertEqual(new.tabs.map(\.id), [1, 2, 3])
        XCTAssertEqual(new.selectedID, 2)
        XCTAssertEqual(old.currentTab(2, in: [new])?.id, 2)
        XCTAssertNil(old.currentTab(1, in: stacks([window(2),window(3)])))
        var reused = window(1); reused.pid = 555
        XCTAssertNil(old.currentTab(1, in: stacks([reused,window(2)])))
        var changed = new; changed.rect.origin.x += 8
        XCTAssertNil(old.currentTab(1, in: [changed]))
        XCTAssertNil(old.currentTab(1, in: []))
    }

    func testRailCentersAndStaysClearOfWindowControlsWhenFull() {
        let r = ZoneRailLayout.rail(in: tile.rect, tabCount: 3)
        XCTAssertEqual(r.midY, tile.rect.midY, accuracy: 1)
        XCTAssertEqual(r.minX, tile.rect.minX + 4)
        let short = CGRect(x: -1440, y: -800, width: 600, height: 172)
        let many = ZoneRailLayout.rail(in: short, tabCount: 12)
        XCTAssertTrue(short.contains(many))
        XCTAssertFalse(many.intersects(ZoneRailLayout.trafficLights(in: short)))
        XCTAssertLessThan(many.height, ZoneRailLayout.contentHeight(tabCount: 12))
    }

    func testHoverHandlesFastCrossingHiddenDockAndExit() throws {
        let stack = try XCTUnwrap(stacks([window(1),window(2)]).first)
        func hit(_ x: CGFloat, from: CGFloat? = nil, dock: Bool = false, shown: Bool = false) -> String? {
            let point = CGPoint(x: x + tile.rect.minX, y: tile.rect.midY)
            return ZoneRailHover.hit(point, from: from.map { CGPoint(x: tile.rect.minX + $0, y: point.y) },
               stacks: [stack], tiles: [tile], dockAutoHidesOnLeft: dock, shownID: shown ? stack.id : nil)
        }
        XCTAssertEqual(hit(2), stack.id)
        XCTAssertNil(hit(2, dock: true))
        XCTAssertEqual(hit(22, dock: true), stack.id)
        XCTAssertEqual(hit(95, from: -15), stack.id)
        XCTAssertEqual(hit(46, shown: true), stack.id)
        XCTAssertNil(hit(-20, from: 100, shown: true))
        XCTAssertNil(hit(300))
    }
}
