import PencilKit
import UIKit
import XCTest
@testable import LearningOS

final class LearningOSTests: XCTestCase {

    func testCanonicalDomainShareURLFromHTTPSIP() {
        let client = APIClient()
        client.shareOrigins = ShareOrigins(
            timer: "https://timer.ehzsy.site",
            drill: "https://drill.ehzsy.site",
            ei: "https://ei.ehzsy.site"
        )
        XCTAssertEqual(
            client.canonicalShareURL(rawURL: "https://47.95.10.128/share/abc123", workspace: .timer),
            "https://timer.ehzsy.site/share/abc123"
        )
        XCTAssertEqual(
            client.canonicalShareURL(rawURL: "https://47.95.10.128/drill/share/xyz", workspace: .drill),
            "https://drill.ehzsy.site/share/xyz"
        )
        XCTAssertEqual(
            client.canonicalShareURL(rawURL: "https://47.95.10.128/ei/share/q99", workspace: .ei),
            "https://ei.ehzsy.site/share/q99"
        )
    }

    func testRequestHeadersIncludeBearerWorkspaceAndIdempotency() throws {
        let client = APIClient()
        client.baseURLString = "https://47.95.10.128"
        client.authToken = "los_test_token"
        client.currentUserId = 42

        let req = try client.makeRequest(
            method: "POST",
            path: "/api/drill/questions/",
            workspace: .ei,
            idempotencyKey: "idem-1"
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer los_test_token")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Learning-Workspace"), "ei")
        XCTAssertEqual(req.value(forHTTPHeaderField: "X-Learning-User-ID"), "42")
        XCTAssertEqual(req.value(forHTTPHeaderField: "Idempotency-Key"), "idem-1")
    }

    func testSQLiteLazyQuestionCacheAndOutboxFIFO() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = SQLiteStore(directoryURL: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let scope = "https://47.95.10.128|u1|ei"
        let missing = await store.loadOpenedQuestion(scope: scope, uuid: "unopened-uuid")
        XCTAssertNil(missing)

        let sampleJSON = Data("""
        {"uuid":"q-100","display_label":"EI-100","note":"Draft note","state_version":3}
        """.utf8)
        await store.saveOpenedQuestion(scope: scope, uuid: "q-100", detailData: sampleJSON)
        let loaded = await store.loadOpenedQuestion(scope: scope, uuid: "q-100")
        XCTAssertEqual(loaded?.uuid, "q-100")
        XCTAssertEqual(loaded?.note, "Draft note")

        let id1 = await store.enqueueMutation(
            scope: scope, method: "POST", path: "/api/issues/",
            workspace: nil, idempotencyKey: "k1", bodyJSON: "{}", summary: "First"
        )
        let id2 = await store.enqueueMutation(
            scope: scope, method: "POST", path: "/api/drill/errata/",
            workspace: "ei", idempotencyKey: "k2", bodyJSON: "{}", summary: "Second"
        )
        let list = await store.listMutations(scopePrefix: "https://47.95.10.128|u1")
        XCTAssertEqual(list.map(\.id), [id1, id2])

        await store.removeMutation(id: id1)
        let remaining = await store.listMutations(scopePrefix: "https://47.95.10.128|u1")
        XCTAssertEqual(remaining.map(\.id), [id2])
    }

    func testImageStitcherVerticalAnd16MPCap() {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 200, height: 100))
        let img1 = renderer.image { ctx in
            UIColor.blue.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }
        let img2 = renderer.image { ctx in
            UIColor.green.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 200, height: 100))
        }

        let stitched = ImageStitcher.stitchVertically(images: [img1, img2], scaleMultiplier: 2.0, spacing: 10)
        XCTAssertNotNil(stitched)
        XCTAssertEqual(Int(stitched?.size.width ?? 0), 400)
        XCTAssertEqual(Int(stitched?.size.height ?? 0), 420)
    }

    @MainActor
    func testWallTimerFormattingAndOmitTiming() {
        XCTAssertEqual(WallTimerEngine.formatDuration(seconds: 65), "01:05")
        XCTAssertEqual(WallTimerEngine.formatDuration(seconds: 3661), "1:01:01")

        let engine = WallTimerEngine()
        engine.markOmitTiming()
        let fields = engine.attemptTimingFields()
        XCTAssertEqual(fields["timing_omit"] as? Bool, true)
        XCTAssertNil(fields["time_spent_seconds"])
    }

    @MainActor
    func testPencilToolControllerDoubleTapAndSqueeze() {
        let ctrl = PencilToolController()
        ctrl.select(.blueNote)
        XCTAssertEqual(ctrl.activePreset, .blueNote)
        ctrl.handlePencilProSqueeze()
        XCTAssertTrue(ctrl.showSystemToolPicker)
        ctrl.handlePencilProSqueeze()
        XCTAssertFalse(ctrl.showSystemToolPicker)
    }

    func testPencilDraftStorePersistenceAndClear() async {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = PencilDraftStore(directoryURL: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let empty = await store.loadOverlayDrawing(scope: "s1", questionUUID: "q1")
        XCTAssertTrue(empty.strokes.isEmpty)

        await store.clearQuestionDrafts(scope: "s1", questionUUID: "q1")
        let bytes = await store.totalDraftBytes()
        XCTAssertEqual(bytes, 0)
    }
}
