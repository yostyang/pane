import XCTest
import AppKit
@testable import Pane

final class FakeScreens: SplitScreens {
    var displays: [SplitDisplay] = [
        .init(uuid: "main", name: "Main", visible: CGRect(x: 0, y: 0, width: 1440, height: 875), scale: 2),
        .init(uuid: "left", name: "Left", visible: CGRect(x: -1920, y: 100, width: 1920, height: 1080), scale: 1)
    ]
    var primaryHeight: CGFloat = 900
}

final class FakeTracker: SplitAppTracker {
    var lastExternal: SplitTarget? = .init(pid: 54321, name: "Test App")
    var reactivated: SplitTarget?
    func reactivate(_ target: SplitTarget) { reactivated = target }
}

final class FakeDriver: SplitWindowDriver {
    var allowed = true
    var active: NSString = "first"
    var frames: [String: CGRect] = ["first": CGRect(x: 200, y: 100, width: 900, height: 600), "second": CGRect(x: 500, y: 200, width: 600, height: 500)]
    var armed: String?
    var writes: [(String, CGRect)] = []
    var transform: ((CGRect) -> CGRect)?
    func trusted() -> Bool { allowed }
    var armedWindow: AnyObject? { armed.map { $0 as NSString } }
    func focusedFrame(pid: pid_t) -> CGRect? { arm(active) }
    func arm(_ window: AnyObject) -> CGRect? {
        guard let key = window as? String, let frame = frames[key] else { armed = nil; return nil }
        armed = key; return frame
    }
    func setFocused(_ frame: CGRect) -> CGRect? {
        guard let key = armed else { return nil }
        let result = transform?(frame) ?? frame
        frames[key] = result; writes.append((key, frame)); armed = nil
        return result
    }
}

final class SplitTests: XCTestCase {
    var defaults: UserDefaults!
    var domain: String!
    override func setUp() {
        domain = "com.yost.pane.tests.\(UUID().uuidString)"; defaults = UserDefaults(suiteName: domain)
    }
    override func tearDown() { defaults.removePersistentDomain(forName: domain) }

    func testAllPresetGeometryStaysInsideNegativeOriginDisplay() {
        let screen = CGRect(x: -1920, y: -200, width: 1920, height: 1080)
        for preset in LayoutPreset.all {
            for gap in [CGFloat(0), 8, 24] {
                let zones = SplitLayout.rects(weights: preset.columns.map(CGFloat.init), rowPercents: preset.rows, in: screen, gap: gap)
                for (i, zone) in zones.enumerated() {
                    XCTAssertTrue(screen.contains(zone)); XCTAssertGreaterThan(zone.width, 0); XCTAssertGreaterThan(zone.height, 0)
                    for other in zones.dropFirst(i + 1) { XCTAssertFalse(zone.intersects(other)) }
                }
            }
        }
    }

    func testCoordinateRoundTripForAboveAndLeftDisplays() {
        for frame in [CGRect(x: -1920, y: 100, width: 900, height: 800), CGRect(x: 50, y: 1000, width: 600, height: 500)] {
            XCTAssertEqual(SplitLayout.fromAX(SplitLayout.toAX(frame, primaryHeight: 900), primaryHeight: 900), frame)
        }
    }

    func testPercentEditsPreserveSumAndMinimumsAtEveryBoundary() {
        for preset in LayoutPreset.all {
            for index in 0..<(preset.columns.count - 1) {
                for delta in -150...150 {
                    XCTAssertTrue(SplitCustom.valid(SplitCustom.moveDivider(preset.columns, index, by: delta, snap: false)))
                }
            }
        }
        XCTAssertEqual(SplitCustom.percents([1, 1, 1]), [34, 33, 33])
        XCTAssertEqual(SplitCustom.moveDivider([50, 50], 0, by: 5), [55, 45])
        XCTAssertEqual(SplitCustom.moveDivider([50, 50], 0, by: -5), [45, 55])
    }

    func testInvalidNumericValuesAreRejected() {
        if case .ok = SplitCustom.set([50, 50], column: 0, to: 95) { XCTFail("Would shrink neighbor under minimum") }
        if case .ok = SplitRows.parse("19") { XCTFail("Invalid row percentage accepted") }
        if case .ok = SplitRows.parse("50.5") { XCTFail("Noninteger accepted") }
        XCTAssertEqual(SplitRows.parse(" 60% "), .ok([60, 40]))
    }

    func testIncorrectVerticalPositionNeverCountsAsSizeLimitedSuccess() {
        let target = CGRect(x: 8, y: 25, width: 700, height: 800)
        let actual = CGRect(x: 8, y: 400, width: 700, height: 400)
        XCTAssertEqual(SplitLayout.classify(target: target, actual: actual), .notMovable)
        XCTAssertEqual(SplitLayout.classify(target: target, actual: CGRect(x: 8, y: 25, width: 900, height: 800)), .sizeLimited)
    }

    func testNewPrefsKeepOldRowMigrationAndPersistIndependentDisplays() {
        defaults.set(["main": [50, 50]], forKey: "split.customPct")
        defaults.set(["main": [1, 2]], forKey: "split.customRows")
        let prefs = SplitPrefs(defaults)
        XCTAssertEqual(prefs.rowPercents("main"), [[], [50, 50]])
        prefs.setRowPercents([30, 70], column: 1, for: "main")
        prefs.setCustom([25, 50, 25], for: "left")
        prefs.setCustom([60, 40], for: "main")
        XCTAssertEqual(prefs.rowPercents("main"), [[], [30, 70]])
        XCTAssertEqual(prefs.custom("left"), [25, 50, 25])
        prefs.resetCustom("main")
        XCTAssertEqual(prefs.custom("main"), [50, 50]); XCTAssertEqual(prefs.rows("main"), [1, 1])
        XCTAssertEqual(prefs.custom("left"), [25, 50, 25])
    }

    func testImportAllowlistExcludesPrivilegesAndGlobalGestureSettings() {
        let input: [String: Any] = ["split.templates": ["main": "121"], "split.appZones.v1": Data(), "work.layouts.v1": Data(), "charge.limit": 80, "split.dragZones": true, "hotkey": "off", "dns": "custom"]
        let output = PanePreferences.imported(input)
        XCTAssertEqual(Set(output.keys), ["split.templates", "split.appZones.v1", "work.layouts.v1"])
    }

    func testPackagedAppUsesStandardDomainInsteadOfInvalidSameNameSuite() {
        XCTAssertTrue(PanePreferences.makeDefaults(bundleIdentifier: "com.yost.pane", standard: defaults) === defaults)
    }

    private func fixture() -> (SplitController, FakeDriver, FakeTracker, FakeScreens) {
        let controller = SplitController(), driver = FakeDriver(), tracker = FakeTracker(), screens = FakeScreens()
        controller.driver = driver; controller.tracker = tracker; controller.screens = screens; controller.prefs = SplitPrefs(defaults)
        controller.prefs.set(.halves, for: "main"); controller.prefs.set(.threeCol, for: "left")
        return (controller, driver, tracker, screens)
    }

    func testSelectedDisplayIsUsedAndUndoRestoresExactWindow() {
        let (controller, driver, _, _) = fixture()
        let original = driver.frames["first"]!
        controller.capture(); driver.active = "second"
        let result = controller.place(index: 2, on: "left")
        XCTAssertTrue(result.contains("右侧")); XCTAssertEqual(driver.writes.first?.0, "first")
        XCTAssertLessThan(driver.writes.first!.1.minX, 0)
        driver.active = "second"
        _ = controller.undoLast()
        XCTAssertEqual(driver.frames["first"], original)
        XCTAssertEqual(driver.frames["second"], CGRect(x: 500, y: 200, width: 600, height: 500))
        XCTAssertFalse(controller.canUndo)
    }

    func testClosedCapturedWindowDoesNotMoveAnotherWindow() {
        let (controller, driver, _, _) = fixture()
        controller.capture(); driver.frames["first"] = nil; driver.active = "second"
        XCTAssertTrue(controller.place(index: 0, on: "main").contains("已关闭"))
        XCTAssertTrue(driver.writes.isEmpty)
    }

    func testNoPermissionOrDisconnectedDisplayNeverWrites() {
        let (controller, driver, _, screens) = fixture()
        driver.allowed = false
        _ = controller.place(index: 0, on: "main"); XCTAssertTrue(driver.writes.isEmpty)
        driver.allowed = true; screens.displays = []
        _ = controller.place(index: 0, on: "main"); XCTAssertTrue(driver.writes.isEmpty)
    }

    func testUndoDoesNotClaimSuccessWhenSizeIsLimited() {
        let (controller, driver, _, _) = fixture()
        _ = controller.place(index: 0, on: "main")
        driver.transform = { frame in CGRect(x: frame.minX, y: frame.minY, width: 1200, height: frame.height) }
        XCTAssertTrue(controller.undoLast().contains("没有完全")); XCTAssertTrue(controller.canUndo)
        driver.transform = nil
        _ = controller.undoLast(); XCTAssertFalse(controller.canUndo)
    }

    func testLargestOverlapDeterminesDisplay() {
        let (controller, _, _, _) = fixture()
        let crossing = CGRect(x: -800, y: 100, width: 900, height: 500)
        XCTAssertEqual(controller.display(for: crossing)?.uuid, "left")
    }
    func testUndoWaitsWhenOriginalDisplayDisconnects() {
        let (controller, driver, _, screens) = fixture()
        _ = controller.place(index: 1, on: "left")
        let count = driver.writes.count
        screens.displays.removeAll { $0.uuid == "main" }
        XCTAssertTrue(controller.undoLast().contains("已断开"))
        XCTAssertEqual(driver.writes.count, count); XCTAssertTrue(controller.canUndo)
    }

    func testStaleDragDropIsRejectedAfterLayoutChanges() {
        let (controller, driver, _, _) = fixture()
        let rect = SplitLayout.toAX(controller.prefs.zones("main", in: controller.screens.displays[0].visible)![0], primaryHeight: 900)
        let drop = WindowDragGesture.Drop(window: .init(handle: "first" as NSString, pid: 54321, name: "Test", frame: driver.frames["first"]!), original: driver.frames["first"]!, target: rect, zone: 0, down: .zero, up: .zero)
        XCTAssertTrue(controller.isCurrentDrop(drop))
        controller.prefs.set(.threeCol, for: "main")
        XCTAssertFalse(controller.isCurrentDrop(drop))
        _ = controller.placeDragged(drop); XCTAssertTrue(driver.writes.isEmpty)
    }
}

final class WorkTests: XCTestCase {
    let screen = SplitDisplay(uuid: "main", name: "Main", visible: CGRect(x: 0, y: 0, width: 1440, height: 875), scale: 2)
    func window(id: UInt32 = 1, title: String = "Draft") -> LiveWindow {
        .init(id: id, pid: 44, appKey: "com.test.writer", appName: "Writer", title: title, frame: CGRect(x: 30, y: 50, width: 700, height: 600), displayUUID: "main")
    }
    func layout() throws -> WorkLayout {
        try WorkPlanner.capture(name: "Write", selected: [1], live: [window()], displays: [screen], primaryHeight: 900, now: Date()).get()
    }
    func testRestorePreviewSkipsClosedAndAmbiguousWindows() throws {
        let saved = try layout()
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: []).movable, 0)
        let duplicate = [window(), window(id: 2)]
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: duplicate).movable, 0)
    }
    func testMissingOrShrunkenDisplayNeverGeneratesMoves() throws {
        let saved = try layout()
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [], primaryHeight: 900, live: [window()]).movable, 0)
        let small = SplitDisplay(uuid: "main", name: "Main", visible: CGRect(x: 0, y: 0, width: 400, height: 300), scale: 2)
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [small], primaryHeight: 900, live: [window()]).movable, 0)
    }
    func testRestoreUsesEachConcreteWindowAtMostOnce() throws {
        var saved = try layout(); saved.windows.append(saved.windows[0])
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: [window()]).movable, 1)
    }
    func testWindowRaisingActivatesExistingProcessBeforeRaising() {
        var order: [String] = []
        let ok = ZoneFrontSequence.bring(id: 12, pid: 44, raise: { order.append("raise:\($0)"); return true }, activate: { order.append("activate:\($0)"); return true })
        XCTAssertTrue(ok); XCTAssertEqual(order, ["activate:44", "raise:12"])
    }
    func testPartlyMovedWindowStillHasUndoWhenDestinationIsNotReached() throws {
        final class PartialMover: WorkWindowMoving {
            var frame = CGRect(x: 200, y: 100, width: 600, height: 400)
            func currentFrame(id: UInt32) -> CGRect? { frame }
            func move(id: UInt32, to target: CGRect) -> CGRect? { frame.origin.x += 70; return frame }
        }
        let mover = PartialMover(), before = mover.frame
        let plan = WorkPlan(layoutID: UUID(), layoutName: "Test", steps: [.move(windowID: 1, app: "Writer", title: "Draft", display: "Main", rect: CGRect(x: 8, y: 25, width: 700, height: 800))])
        let outcome = WorkApply.apply(plan: plan, mover: mover)
        XCTAssertTrue(outcome.moved.isEmpty); XCTAssertEqual(outcome.skipped.count, 1)
        XCTAssertEqual(outcome.undo.first?.frame, before)
        let undo = WorkApply.undo(outcome.undo, mover: mover)
        XCTAssertTrue(undo.restored.isEmpty); XCTAssertEqual(undo.skipped.count, 1)
    }
    func testAppRulesRespectStackOptInAndWindowRoles() {
        let domain = "com.yost.pane.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!; defer { defaults.removePersistentDomain(forName: domain) }
        let prefs = SplitPrefs(defaults); prefs.set(.halves, for: "main")
        let second = LiveWindow(id: 2, pid: 45, appKey: "com.test.reader", appName: "Reader", title: "Reference", frame: window().frame, displayUUID: "main")
        var rules = [AppZone(appKey: window().appKey, appName: "Writer", displayUUID: "main", displayName: "Main", column: 0, half: .whole),
            AppZone(appKey: second.appKey, appName: "Reader", displayUUID: "main", displayName: "Main", column: 0, half: .whole)]
        let plan = AppZonePlanner.planAll(assignments: rules, displays: [screen], prefs: prefs, primaryHeight: 900, live: [window(), second])
        XCTAssertEqual(plan.filter(\.isMove).count, 1)
        rules[1].joinsStack = true
        let stacked = AppZonePlanner.planAll(assignments: rules, displays: [screen], prefs: prefs, primaryHeight: 900, live: [window(), second])
        XCTAssertEqual(stacked.filter(\.isMove).count, 2)
        XCTAssertEqual(ZoneStackBuilder.stacks(from: stacked, live: [window(), second]).first?.tabs.count, 2)
    }
}

final class DragTests: XCTestCase {
    final class Source: DragWindowSource {
        var calls = 0
        var frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        func trusted() -> Bool { true }
        func window(at point: CGPoint) -> DragWindow? { calls += 1; return .init(handle: "window" as NSString, pid: 44, name: "App", frame: frame) }
        func frame(of handle: AnyObject) -> CGRect? { calls += 1; return frame }
    }
    func testNormalDragDoesNoAccessibilityQueries() {
        var drag = WindowDragGesture(); let source = Source()
        drag.mouseDown(.zero)
        drag.mouseDragged(CGPoint(x: 100, y: 100), shift: false, source: source, zonesAt: { _ in [] })
        XCTAssertEqual(source.calls, 0)
        XCTAssertNil(drag.mouseUp(CGPoint(x: 100, y: 100), shift: false, zonesAt: { _ in [] }))
    }
    func testRealWindowMovementProducesDropButResizeDoesNot() {
        var drag = WindowDragGesture(); let source = Source()
        let zone = CGRect(x: 0, y: 0, width: 800, height: 800)
        drag.mouseDown(.zero)
        drag.mouseDragged(CGPoint(x: 10, y: 10), shift: true, source: source, zonesAt: { _ in [zone] })
        source.frame.origin = CGPoint(x: 20, y: 20)
        drag.mouseDragged(CGPoint(x: 30, y: 30), shift: true, source: source, zonesAt: { _ in [zone] })
        XCTAssertNotNil(drag.mouseUp(CGPoint(x: 40, y: 40), shift: true, zonesAt: { _ in [zone] }))
        drag.mouseDown(.zero); source.frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        drag.mouseDragged(CGPoint(x: 10, y: 10), shift: true, source: source, zonesAt: { _ in [zone] })
        source.frame.size.width += 30
        drag.mouseDragged(CGPoint(x: 30, y: 30), shift: true, source: source, zonesAt: { _ in [zone] })
        XCTAssertNil(drag.mouseUp(CGPoint(x: 40, y: 40), shift: true, zonesAt: { _ in [zone] }))
    }
    func testShiftReleaseGraceHasStrictTimeBoundary() {
        XCTAssertTrue(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 10.2))
        XCTAssertFalse(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 10.5))
        XCTAssertFalse(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 9))
    }
}
