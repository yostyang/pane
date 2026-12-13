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
    var armedTitle: String? { armed.map { "Title " + $0 } }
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

    func testPerDisplayDraftAndSaveNeverMoveAWindow() {
        let (controller, driver, _, _) = fixture()
        controller.prefs.setGap(12)
        let model = AppModel(controller: controller, defaults: defaults, previewOnly: true)
        model.preset(LayoutPreset.all[3])
        model.updateGap(19)
        XCTAssertEqual(model.editingLayout.columns, [67, 33])
        XCTAssertEqual(model.editingLayout.gap, 19)
        XCTAssertEqual(model.savedLayout.columns, [50, 50])
        XCTAssertEqual(model.savedLayout.gap, 12)
        model.selectDisplay("left")
        XCTAssertFalse(model.hasDraft)
        XCTAssertEqual(model.editingLayout.columns, [25, 50, 25])
        model.updateColumns([60, 40], on: "main")
        XCTAssertFalse(model.hasDraft, "A late gesture must not edit another screen")
        model.selectDisplay("main")
        XCTAssertTrue(model.hasDraft)
        model.saveLayout()
        XCTAssertEqual(model.savedLayout.rows, [[], [50, 50]])
        XCTAssertEqual(controller.prefs.gap(for: "main"), 19)
        XCTAssertEqual(controller.prefs.gap(for: "left"), 12)
        XCTAssertFalse(model.hasDraft)
        XCTAssertTrue(driver.writes.isEmpty)
    }

    func testPanelKeepsTheOriginalWindowAndUsesSavedLayout() throws {
        let (controller, driver, _, _) = fixture()
        let model = AppModel(controller: controller, defaults: defaults, previewOnly: true)
        let original = try XCTUnwrap(driver.frames["first"])
        model.preset(LayoutPreset.all[3])
        let session = QuickPanelSession(controller: controller, fallbackDisplayID: "main", pendingDisplays: Set(model.drafts.keys))
        XCTAssertTrue(session.hasDraftOnScreen)
        XCTAssertEqual(session.layout?.zones.count, 2)
        XCTAssertEqual(session.capture?.title, "Title first")
        session.step(-1)
        XCTAssertEqual(session.selection, 1)
        driver.active = "second"
        controller.capture()
        XCTAssertTrue(session.apply(session.selection)?.reachedZone == true)
        XCTAssertEqual(driver.writes.first?.0, "first")
        _ = controller.undoLast()
        XCTAssertEqual(driver.frames["first"], original)
        XCTAssertEqual(driver.writes.last?.0, "first")
    }

    func testPanelRejectsChangedLayoutIncludingGapAndDisconnectedScreen() {
        let (controller, driver, _, screens) = fixture()
        let session = QuickPanelSession(controller: controller, fallbackDisplayID: "main")
        var revised = controller.prefs.layout(for: "main")
        revised.gap = 23
        XCTAssertTrue(controller.prefs.save(revised, for: "main"))
        XCTAssertTrue(session.apply(0)?.message.contains("布局已变化") == true)
        XCTAssertTrue(session.requiresReopen)
        let next = QuickPanelSession(controller: controller, fallbackDisplayID: "main")
        screens.displays.removeAll { $0.uuid == "main" }
        XCTAssertTrue(next.apply(0)?.message.contains("已断开") == true)
        XCTAssertTrue(driver.writes.isEmpty)
    }

    func testPanelDoesNotUseNewFocusWhenCapturedWindowCloses() {
        let (controller, driver, _, _) = fixture()
        let session = QuickPanelSession(controller: controller, fallbackDisplayID: "main")
        driver.frames["first"] = nil
        driver.active = "second"
        XCTAssertTrue(session.apply(0)?.message.contains("已关闭") == true)
        XCTAssertTrue(driver.writes.isEmpty)
    }

    func testPanelKeyRoutingKeepsModifiersAndRepeatedPlacementsOut() {
        XCTAssertEqual(QuickPanelKey(code: 126, characters: nil, modifiers: [], repeating: true), .offset(-1))
        XCTAssertEqual(QuickPanelKey(code: 36, characters: nil, modifiers: [], repeating: false), .apply)
        XCTAssertEqual(QuickPanelKey(code: 19, characters: "2", modifiers: [], repeating: false), .zone(1))
        XCTAssertNil(QuickPanelKey(code: 19, characters: "2", modifiers: [.command], repeating: false))
        XCTAssertNil(QuickPanelKey(code: 19, characters: "2", modifiers: [], repeating: true))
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

    func testShiftDropFillsWideScreenCenterWithGapAndUndoesToMouseDownFrame() throws {
        let (controller, driver, _, screens) = fixture()
        screens.displays = [SplitDisplay(uuid: "main", name: "Wide",
            visible: CGRect(x: 0, y: 0, width: 5120, height: 2130), scale: 1)]
        screens.primaryHeight = 2160
        controller.prefs.set(.threeCol, for: "main")
        let layout = try XCTUnwrap(controller.placementLayout(on: "main"))
        let targets = layout.zones.map { SplitLayout.toAX($0, primaryHeight: layout.primaryHeight) }
        let source = DragTests.Source()
        let before = CGRect(x: 120, y: 140, width: 640, height: 452)
        source.frame = SplitLayout.toAX(before, primaryHeight: layout.primaryHeight)
        let untouched = driver.frames["second"]
        var gesture = WindowDragGesture()
        let start = CGPoint(x: 320, y: source.frame.minY + 15)
        let end = CGPoint(x: 2380, y: 670)
        gesture.mouseDown(start, shift: true, source: source)
        source.frame = source.frame.offsetBy(dx: end.x - start.x, dy: end.y - start.y)
        driver.frames["window"] = source.frame
        gesture.mouseDragged(end, shift: true, source: source, zonesAt: { _ in targets })
        XCTAssertEqual(gesture.active, 1)
        var drop = try XCTUnwrap(gesture.mouseUp(end, shift: true, source: source, zonesAt: { _ in targets }))
        drop.displayID = "main"
        var displayed = source.frame
        driver.transform = { target in
            let result = WindowSafety.place(target, read: { displayed }, resize: { displayed.size = target.size },
                move: { displayed.origin = target.origin }, wait: { XCTFail("Immediate app") })
            return result ?? displayed
        }
        XCTAssertTrue(controller.placeDragged(drop).contains("中间 1/2"))
        XCTAssertEqual(SplitLayout.fromAX(displayed, primaryHeight: layout.primaryHeight),
                       CGRect(x: 1288, y: 8, width: 2544, height: 2114))
        _ = controller.undoLast()
        XCTAssertEqual(SplitLayout.fromAX(displayed, primaryHeight: layout.primaryHeight), before)
        XCTAssertEqual(driver.frames["second"], untouched)
        XCTAssertEqual(driver.writes.map { $0.0 }, ["window", "window"])
    }

    func testDropTargetsExactDisplayAndUndoRestoresOriginalWindow() throws {
        let (controller, driver, _, _) = fixture()
        let original = try XCTUnwrap(driver.frames["first"])
        let layout = try XCTUnwrap(controller.placementLayout(on: "main"))
        let rect = SplitLayout.toAX(layout.zones[1], primaryHeight: layout.primaryHeight)
        var drop = WindowDragGesture.Drop(window: .init(handle: "first" as NSString, pid: 54321, name: "Writer", frame: original),
            original: original, target: rect, zone: 1, down: .zero, up: rect.origin, displayID: "offline")
        driver.active = "second"
        _ = controller.placeDragged(drop)
        XCTAssertTrue(driver.writes.isEmpty)
        drop.displayID = "main"
        driver.frames["first"] = original.offsetBy(dx: 230, dy: 100)
        XCTAssertTrue(controller.placeDragged(drop).contains("右侧 1/2"))
        XCTAssertEqual(driver.frames["first"], rect)
        _ = controller.undoLast()
        XCTAssertEqual(driver.frames["first"], original)
        XCTAssertEqual(driver.writes.map { $0.0 }, ["first", "first"])
    }

    func testRepeatedPlacementPreservesPriorUndoAndBlockedResizeIsNotSuccess() throws {
        let (controller, driver, _, _) = fixture()
        let original = driver.frames["first"]
        let session = QuickPanelSession(controller: controller, fallbackDisplayID: "main")
        _ = session.apply(0)
        _ = controller.place(index: 0, on: "main")
        XCTAssertEqual(driver.writes.count, 1)
        _ = controller.undoLast()
        XCTAssertEqual(driver.frames["first"], original)
        let rect = try XCTUnwrap(driver.writes.first?.1)
        let blocked = CGRect(origin: rect.origin, size: CGSize(width: 980, height: 700))
        driver.frames["first"] = blocked
        driver.transform = { _ in blocked }
        XCTAssertFalse(try XCTUnwrap(session.apply(0)).reachedZone)
        XCTAssertFalse(controller.canUndo)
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
        var moved = window(); moved.frame.origin.x += 100
        XCTAssertEqual(WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: [moved]).movable, 1)
    }
    func testRestoreSelectionKeepsExcludedSlotsWhenPlanChanges() throws {
        var saved = try layout()
        let other = window(id: 2, title: "Reference")
        saved.windows = try WorkPlanner.capture(name: "Write", selected: [1, 2], live: [window(), other], displays: [screen], primaryHeight: 900, now: Date()).get().windows
        let live = [window(), other].map { item -> LiveWindow in var moved = item; moved.frame.origin.x += 100; return moved }
        let first = WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: live)
        var preview = WorkRestorePreview(layout: saved, plan: first)
        preview.setSelected(1, false)
        XCTAssertEqual(preview.selected, [0]); XCTAssertEqual(preview.uncheckedCount, 1)
        var replacement = live[0]; replacement.pid += 1
        let changed = WorkPlanner.plan(layout: saved, displays: [screen], primaryHeight: 900, live: [replacement, live[1]])
        XCTAssertNotEqual(changed, first)
        preview.plan = changed
        XCTAssertEqual(preview.selected, [0])
        preview.plan = WorkPlanner.plan(layout: saved, displays: [], primaryHeight: 900, live: live)
        XCTAssertTrue(preview.selected.isEmpty); XCTAssertEqual(preview.skipCount, 2)
    }

    func testUndoOnlyContainsSelectedWindowsThatActuallyChanged() {
        final class Mover: WorkWindowMoving {
            var frames = [UInt32: CGRect]()
            var writes: [UInt32] = []
            func currentFrame(id: UInt32) -> CGRect? { frames[id] }
            func move(id: UInt32, to frame: CGRect) -> CGRect? { writes.append(id); frames[id] = frame; return frame }
        }
        let mover = Mover(), target = CGRect(x: 20, y: 40, width: 600, height: 400)
        let away = target.offsetBy(dx: 100, dy: 0)
        mover.frames = [1: away, 2: away, 3: target]
        let steps = [UInt32(1), 2, 3].map { WorkStep.move(windowID: $0, app: "Writer", title: "Window \($0)", display: "Main", rect: target) }
        let plan = WorkPlan(layoutID: UUID(), layoutName: "Write", steps: steps)
        let result = WorkApply.apply(plan: plan, including: [0, 2], mover: mover)
        XCTAssertEqual(mover.writes, [1]); XCTAssertEqual(result.undo.map(\.id), [1])
        XCTAssertEqual(result.skipped, [.alreadyPlaced(app: "Writer", title: "Window 3")])
        _ = WorkApply.undo(result.undo, mover: mover)
        XCTAssertEqual(mover.frames, [1: away, 2: away, 3: target])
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
    func testDuplicateDisplayTargetsAndAmbiguousTitlesRequireResolution() {
        let domain = "com.yost.pane.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: domain)!; defer { defaults.removePersistentDomain(forName: domain) }
        let prefs = SplitPrefs(defaults)
        let other = SplitDisplay(uuid: "other", name: "Other", visible: screen.visible.offsetBy(dx: 1440, dy: 0), scale: 2)
        let screens = [screen, other]
        let rules = screens.map { display -> AppZone in
            prefs.set(.halves, for: display.uuid)
            return AppZone(appKey: window().appKey, appName: "Writer", displayUUID: display.uuid, displayName: display.name, column: 0, half: .whole, role: .title("Draft"))
        }
        func plan(_ windows: [LiveWindow], _ selections: [String: LiveWindow] = [:]) -> [AppZonePlanner.Step] {
            AppZonePlanner.planAll(assignments: rules, displays: screens, prefs: prefs, primaryHeight: 900, live: windows, selections: selections)
        }
        XCTAssertEqual(plan([window()]).map(\.action), Array(repeating: .skip(.conflict(app: "Writer")), count: 2))
        let second = window(id: 2)
        XCTAssertEqual(plan([window(), second]).map(\.action), Array(repeating: .skip(.needsSelection(app: "Writer")), count: 2))
        let pins = [rules[0].id: window(), rules[1].id: second]
        let resolved = plan([second, window()], pins)
        XCTAssertEqual(resolved.filter(\.isMove).count, 2)
        XCTAssertEqual(plan([second], pins).filter(\.isMove).count, 1)
        var replacement = second; replacement.pid += 1
        XCTAssertFalse(plan([window(), replacement], pins)[1].isMove)
        XCTAssertNil(WindowRoleMatch.pick(.ordinal(1), appKey: second.appKey, live: [second, window()], used: []))
    }

    func testNoOpAndBlockedResizeDoNotCountAsRuleOrModeSuccess() {
        final class Blocked: WorkWindowMoving {
            var writes = 0
            let frame = CGRect(x: 30, y: 50, width: 700, height: 600)
            func currentFrame(id: UInt32) -> CGRect? { frame }
            func move(id: UInt32, to frame: CGRect) -> CGRect? { writes += 1; return self.frame }
        }
        let mover = Blocked()
        let rects = [mover.frame, CGRect(x: 30, y: 50, width: 900, height: 600)]
        for rect in rects {
            let steps = [AppZonePlanner.Step(app: "Writer", appKey: window().appKey, action: .move(windowID: 1, rect: rect, zone: "Left", extraWindows: 0))]
            let result = AppZoneApply.apply(steps: steps, mover: mover)
            XCTAssertTrue(result.moved.isEmpty && result.undo.isEmpty)
            let plan = WorkPlan(layoutID: UUID(), layoutName: "Test", steps: [.move(windowID: 1, app: "Writer", title: "Draft", display: "Main", rect: rect)])
            let outcome = WorkApply.apply(plan: plan, mover: mover)
            XCTAssertTrue(outcome.moved.isEmpty && outcome.undo.isEmpty)
        }
        XCTAssertEqual(mover.writes, 2)
    }

    func testUndoDestinationWaitsForOriginalDisplayAndRebasesAfterReconnect() {
        let saved = window()
        let item = WorkUndoItem(id: saved.id, frame: saved.frame, app: saved.appName, title: saved.title,
                                displayOrigin: WorkPlanner.axVisible(screen, primaryHeight: 900).origin)
        XCTAssertNil(item.destination(identity: saved, current: [saved], displays: [], primaryHeight: 900))
        var different = saved; different.pid += 1
        XCTAssertNil(item.destination(identity: saved, current: [different], displays: [screen], primaryHeight: 900))
        let connected = SplitDisplay(uuid: screen.uuid, name: screen.name, visible: screen.visible.offsetBy(dx: -1440, dy: 0), scale: 2)
        XCTAssertEqual(item.destination(identity: saved, current: [saved], displays: [connected], primaryHeight: 1000)?.frame,
                       saved.frame.offsetBy(dx: -1440, dy: 100))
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
        var misses = 0
        var frame = CGRect(x: 0, y: 0, width: 600, height: 400)
        func trusted() -> Bool { true }
        func window(at point: CGPoint) -> DragWindow? { calls += 1; if calls <= misses { return nil }; return .init(handle: "window" as NSString, pid: 44, name: "App", frame: frame) }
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
    func testAnimatedMoveAndResizeCompleteBeforeTheNextWrite() {
        let target = CGRect(x: 1288, y: 38, width: 2544, height: 2114)
        var current = CGRect(x: 820, y: 1568, width: 640, height: 452)
        var frames = [CGRect]()
        var writes = [String]()
        let final = WindowSafety.place(target, read: { current }, resize: {
            XCTAssertTrue(frames.isEmpty, "Resize would cancel the position animation")
            writes.append("size")
            frames = [current, CGRect(origin: target.origin, size: CGSize(width: 980, height: 660)), target]
        }, move: {
            XCTAssertTrue(frames.isEmpty, "Position write would cancel the resize animation")
            writes.append("position")
            frames = [current, current.offsetBy(dx: 200, dy: -900), CGRect(origin: target.origin, size: current.size)]
        }, wait: { if !frames.isEmpty { current = frames.removeFirst() } })
        XCTAssertEqual(final, target)
        XCTAssertEqual(writes, ["position", "size"])
        XCTAssertTrue(WindowDragGesture.needsRetry(target: target, actual: CGRect(origin: target.origin, size: CGSize(width: 640, height: 452))))
        XCTAssertFalse(WindowDragGesture.needsRetry(target: target, actual: final))
    }

    func testAXCanReportRequestedOrStaleGeometryUntilAnimationEnds() {
        let target = CGRect(x: 8, y: 38, width: 1272, height: 2114)
        for eager in [true, false] {
            var visible = CGRect(x: 120, y: 1568, width: 640, height: 452)
            var pending = visible
            var ticks = 0
            let actual = WindowSafety.place(target, read: { eager ? pending : visible }, resize: {
                XCTAssertEqual(visible.origin, target.origin, "Resize interrupted the move")
                pending.size = target.size
                ticks = 14
            }, move: {
                pending.origin = target.origin
                ticks = 14
            }, wait: {
                ticks -= 1
                if ticks == 0 { visible = pending }
            }, displayed: { $0 == visible })
            XCTAssertEqual(actual, target)
            XCTAssertEqual(visible, target)
        }
    }

    func testResizeOnlyIsImmediateAndClosedWindowStopsPlacement() {
        let target = CGRect(x: 8, y: 8, width: 1272, height: 2114)
        var frame: CGRect? = CGRect(origin: target.origin, size: CGSize(width: 640, height: 452))
        let placed = WindowSafety.place(target, read: { frame }, resize: { frame = target },
            move: { XCTFail("Already positioned") }, wait: { XCTFail("Immediate resize must not wait") })
        XCTAssertEqual(placed, target)
        frame = target.offsetBy(dx: 100, dy: 100)
        XCTAssertNil(WindowSafety.place(target, read: { frame }, resize: { XCTFail("Window closed") }, move: { frame = nil }, wait: {}))
    }

    func testFastShiftDragSurvivesLateFrameAndMissingIntermediateEvent() throws {
        let zone = CGRect(x: 800, y: 0, width: 800, height: 800)
        for lateFrame in [false, true] {
            let source = Source(), before = source.frame
            var drag = WindowDragGesture()
            drag.mouseDown(CGPoint(x: 50, y: 10), shift: true, source: source)
            let end = CGPoint(x: 1200, y: 130)
            if lateFrame { drag.mouseDragged(end, shift: true, source: source, zonesAt: { _ in [zone] }) }
            source.frame.origin = CGPoint(x: 1150, y: 120)
            let drop = try XCTUnwrap(drag.mouseUp(end, shift: true, source: source, zonesAt: { _ in [zone] }))
            XCTAssertEqual(drop.target, zone); XCTAssertEqual(drop.original, before)
            XCTAssertTrue(drop.capturedAtDown); XCTAssertEqual(drag.phase, .idle)
        }
    }

    func testTransientHitMissRecoversAndHighlightsOnlyZoneUnderPointer() {
        let left = CGRect(x: 0, y: 0, width: 390, height: 500)
        let right = left.offsetBy(dx: 410, dy: 0)
        let source = Source(); source.misses = 1
        var drag = WindowDragGesture()
        drag.mouseDown(.zero, shift: true, source: source)
        drag.mouseDragged(CGPoint(x: 10, y: 10), shift: true, source: source, zonesAt: { _ in [left, right] })
        source.frame.origin.x = 465
        drag.mouseDragged(CGPoint(x: 475, y: 10), shift: true, source: source, zonesAt: { _ in [left, right] })
        XCTAssertEqual(drag.active, 1)
        XCTAssertNil(drag.mouseUp(CGPoint(x: 400, y: 10), shift: true, source: source, zonesAt: { _ in [left, right] }))
    }

    func testShiftClickStationaryWindowAndResizeNeverSnap() {
        for delta in [CGFloat(0), 1, 20] {
            var drag = WindowDragGesture(); let source = Source()
            drag.mouseDown(.zero, shift: true, source: source)
            source.frame.origin.x += delta; source.frame.size.width += delta
            XCTAssertNil(drag.mouseUp(CGPoint(x: 300, y: 10), shift: true, source: source, zonesAt: { _ in [source.frame] }))
        }
    }

    func testShiftReleaseGraceHasStrictTimeBoundary() {
        XCTAssertTrue(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 10.2))
        XCTAssertFalse(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 10.5))
        XCTAssertFalse(WindowDragGesture.shiftCounts(held: false, lastHeld: 10, now: 9))
    }
}
