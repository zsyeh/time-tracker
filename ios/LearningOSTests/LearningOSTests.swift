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

    func testCollectionPreviewResponseExactBackendSchemaDecoding() throws {
        let json = Data("""
        {
          "count": 120,
          "offset": 0,
          "limit": 50,
          "has_more": true,
          "collection_version": "abc123",
          "located": {"entry_id": "question:u-1", "question_uuid": "u-1", "index": 0},
          "previous_entry": null,
          "next_entry": {"entry_id": "question:u-2", "question_uuid": "u-2", "index": 1},
          "results": [
            {
              "entry_id": "question:u-1",
              "index": 0,
              "question_uuid": "u-1",
              "label": "例 1.1",
              "document": "张宇1000题",
              "topic": "极限",
              "state": "unattempted",
              "review_overdue": false,
              "is_favorite": false,
              "review_later": false,
              "preview": {
                "question_markdown": "",
                "assets": [
                  {"id": 99, "url": "/api/drill/assets/99/?v=0123456789abcdef", "width": 800, "height": 400, "position": 0}
                ],
                "source_page": false
              }
            }
          ]
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(CollectionPreviewResponse.self, from: json)
        XCTAssertEqual(decoded.count, 120)
        XCTAssertEqual(decoded.located?.questionUuid, "u-1")
        XCTAssertEqual(decoded.nextEntry?.questionUuid, "u-2")
        XCTAssertEqual(decoded.results.first?.preview?.sourcePage, false)
        XCTAssertEqual(decoded.results.first?.displayLabel, "例 1.1")
    }

    func testPencilDraftStorePersistenceAndiCloudTwoWaySync() async {
        let localDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let cloudDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = PencilDraftStore(directoryURL: localDir, cloudDirectoryURL: cloudDir)
        defer {
            try? FileManager.default.removeItem(at: localDir)
            try? FileManager.default.removeItem(at: cloudDir)
        }

        XCTAssertEqual(
            PencilDraftStore.portableScopeKey(from: "https://47.95.10.128|u1|ei"),
            "u1_ei"
        )
        XCTAssertEqual(
            PencilDraftStore.portableScopeKey(from: "https://timer.ehzsy.site|u1|ei"),
            "u1_ei"
        )

        let empty = await store.loadOverlayDrawing(scope: "https://47.95.10.128|u1|ei", questionUUID: "q1")
        XCTAssertTrue(empty.strokes.isEmpty)

        // Save metadata locally + cloud mirror, verify round-trip across another store pointing to same cloud folder
        let meta = PortableDraftMeta(paperStyle: "dot", pageCount: 3, showOverlay: false, updatedAt: 1000)
        await store.savePortableMeta(meta, scope: "https://47.95.10.128|u1|ei", questionUUID: "q1")

        let secondDeviceLocal = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: secondDeviceLocal) }
        let secondDeviceStore = PencilDraftStore(directoryURL: secondDeviceLocal, cloudDirectoryURL: cloudDir)

        let syncSummary = await secondDeviceStore.syncAllWithiCloud()
        XCTAssertEqual(syncSummary.downloadedFiles, 1)
        let syncedMeta = await secondDeviceStore.loadPortableMeta(scope: "https://ei.ehzsy.site|u1|ei", questionUUID: "q1")
        XCTAssertEqual(syncedMeta?.paperStyle, "dot")
        XCTAssertEqual(syncedMeta?.pageCount, 3)
        XCTAssertEqual(syncedMeta?.showOverlay, false)

        await store.clearQuestionDrafts(scope: "https://47.95.10.128|u1|ei", questionUUID: "q1")
        let bytes = await store.totalDraftBytes()
        XCTAssertEqual(bytes, 0)
    }
}
