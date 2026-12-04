import PencilKit
import UIKit
import XCTest
@testable import LearningOS

final class LearningOSTests: XCTestCase {

    func testDraftWorkspaceResolvesOnlyCurrentAccountAndSurvivesServerChange() {
        let item = LocalDraftItem(scopeKey: "u12_ei", questionUUID: "question", bytes: 10,
                                  fileCount: 1, updatedAt: Date())
        XCTAssertEqual(item.workspace(for: "https://47.95.10.128|u12"), .ei)
        XCTAssertEqual(item.workspace(for: "https://timer.ehzsy.site|u12"), .ei)
        XCTAssertNil(item.workspace(for: "https://47.95.10.128|u1"))
        let math = LocalDraftItem(scopeKey: "u12_drill", questionUUID: "question", bytes: 10,
                                  fileCount: 1, updatedAt: Date())
        XCTAssertEqual(math.workspace(for: "https://47.95.10.128|u12"), .drill)
    }

    func testCuratedSelectionExcludesUnselectedGroupsAndDeduplicates() {
        let groups = [
            OfflineCuratedGroup(id: "a", title: "A", questionUUIDs: ["q1", "q2"]),
            OfflineCuratedGroup(id: "b", title: "B", questionUUIDs: ["q2", "q3"]),
            OfflineCuratedGroup(id: "c", title: "C", questionUUIDs: ["q4"]),
        ]
        XCTAssertEqual(OfflineCuratedGroup.selectedUUIDs(groups: groups, selectedIDs: ["a", "b"]), ["q1", "q2", "q3"])
        XCTAssertEqual(OfflineCuratedGroup.selectedUUIDs(groups: groups, selectedIDs: []), [])
        XCTAssertEqual(OfflineCuratedGroup.selectedUUIDs(groups: groups, selectedIDs: ["unknown"]), [])
        let target = OfflineCacheTarget(workspace: .ei, questionUUIDs: [])
        XCTAssertNotNil(target.questionUUIDs, "Empty curated selection must not become whole-bank caching")
        XCTAssertNil(target.documentIDs)
    }

    func testDraftNavigationResolvesExactAccountAndWorkspace() {
        let item = LocalDraftItem(scopeKey: "u12_ei", questionUUID: "question", bytes: 100,
                                  fileCount: 2, updatedAt: Date())
        XCTAssertEqual(item.workspace(for: "https://47.95.10.128|u12"), .ei)
        XCTAssertEqual(item.workspace(for: "https://ei.ehzsy.site|u12"), .ei)
        XCTAssertNil(item.workspace(for: "https://47.95.10.128|u1"))
        let math = LocalDraftItem(scopeKey: "u12_drill", questionUUID: "question", bytes: 100,
                                  fileCount: 1, updatedAt: Date())
        XCTAssertEqual(math.workspace(for: "https://47.95.10.128|u12"), .drill)
    }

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

        let draftExport = ImageStitcher.renderHandwrittenDraftImage(
            questionImages: [img1],
            drawing: PKDrawing(),
            includeQuestionImages: true,
            canonicalWidth: 400,
            renderScale: 2.0
        )
        XCTAssertNotNil(draftExport)
        XCTAssertEqual(Int(draftExport?.size.width ?? 0), 800)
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
        let suiteName = "site.ehzsy.learningos.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let ctrl = PencilToolController(defaults: defaults)
        XCTAssertEqual(ctrl.presets.count, 4)
        XCTAssertEqual(ctrl.paperStyle, .grid)

        // Select second default preset (blue)
        let blueId = ctrl.presets[1].id
        ctrl.selectPreset(id: blueId)
        XCTAssertEqual(ctrl.activeTool, .preset(blueId))

        // First double-tap switches blue pen -> vector eraser
        ctrl.handlePencilDoubleTap(actionOverride: .switchEraser, bypassDebounce: true)
        XCTAssertEqual(ctrl.activeTool, .vectorEraser)

        // Duplicate callback arriving within 180ms MUST be debounced (cannot cancel out!)
        ctrl.handlePencilDoubleTap(actionOverride: .switchEraser, bypassDebounce: false)
        XCTAssertEqual(ctrl.activeTool, .vectorEraser)

        // Next genuine double-tap switches eraser -> back to blue pen
        ctrl.handlePencilDoubleTap(actionOverride: .switchEraser, bypassDebounce: true)
        XCTAssertEqual(ctrl.activeTool, .preset(blueId))

        // Add custom pen preset with custom width & color and verify persistence
        let custom = ctrl.addPreset(CustomPenPreset(
            name: "0.5 翠绿推导",
            inkKind: .fountainPen,
            colorHex: "#16A34A",
            width: 1.6
        ))
        XCTAssertEqual(ctrl.presets.count, 5)
        XCTAssertEqual(ctrl.activeTool, .preset(custom.id))

        // Switch-previous toggles back to blue pen
        ctrl.handlePencilDoubleTap(actionOverride: .switchPrevious, bypassDebounce: true)
        XCTAssertEqual(ctrl.activeTool, .preset(blueId))

        // Paper background preset, bitmap eraser size & draft export switch persist across controller re-init
        ctrl.setPaperStyle(.dot)
        ctrl.setBitmapEraserWidth(28.0)
        ctrl.setDraftExportDestination(.photoLibrary)
        ctrl.setDraftExportIncludeQuestion(false)

        let reloaded = PencilToolController(defaults: defaults)
        XCTAssertEqual(reloaded.presets.count, 5)
        XCTAssertEqual(reloaded.presets.last?.name, "0.5 翠绿推导")
        XCTAssertEqual(reloaded.presets.last?.width ?? 0, 1.6, accuracy: 0.01)
        XCTAssertEqual(reloaded.paperStyle, .dot)
        XCTAssertEqual(reloaded.bitmapEraserWidth, 28.0, accuracy: 0.01)
        XCTAssertEqual(reloaded.draftExportDestination, .photoLibrary)
        XCTAssertEqual(reloaded.draftExportIncludeQuestion, false)

        // Delete custom preset cleanly
        reloaded.deletePreset(id: custom.id)
        XCTAssertEqual(reloaded.presets.count, 4)

        // Fullscreen top bar config defaults include copyAnnotated and persist customization
        let defaultTopBar = FullscreenTopBarConfigStore.loadEnabled(defaults: defaults)
        XCTAssertTrue(defaultTopBar.contains(.copyAnnotated))
        XCTAssertTrue(defaultTopBar.contains(.answer))
        var customized = defaultTopBar
        customized.insert(.copyCleanImage)
        customized.remove(.zoom)
        FullscreenTopBarConfigStore.saveEnabled(customized, defaults: defaults)
        let reloadedTopBar = FullscreenTopBarConfigStore.loadEnabled(defaults: defaults)
        XCTAssertTrue(reloadedTopBar.contains(.copyCleanImage))
        XCTAssertFalse(reloadedTopBar.contains(.zoom))

        FullscreenTopBarConfigStore.saveZoomScale(0.58, defaults: defaults)
        XCTAssertEqual(FullscreenTopBarConfigStore.loadZoomScale(defaults: defaults), 0.58, accuracy: 0.001)
        FullscreenTopBarConfigStore.saveZoomScale(3.65, defaults: defaults)
        XCTAssertEqual(FullscreenTopBarConfigStore.loadZoomScale(defaults: defaults), 3.65, accuracy: 0.001)

        ctrl.handlePencilProSqueeze()
        XCTAssertTrue(ctrl.showSystemToolPicker)
        ctrl.handlePencilProSqueeze()
        XCTAssertFalse(ctrl.showSystemToolPicker)
    }

    func testDashboardOverviewWithActiveRunningSessionExactBackendSchema() throws {
        // Mirrors tracker/analytics.py build_dashboard_overview() + serialize_session() (note: active_session omits uuid!)
        let json = Data("""
        {
          "server_time": "2026-11-29T14:03:00+08:00",
          "range_days": 180,
          "features": {"math_visualization": true},
          "calendar": {
            "today": "2026-11-29",
            "exam_date": "2026-12-19",
            "days_until_exam": 20,
            "heatmap_start_date": "2026-06-03"
          },
          "private_display": {
            "study_room_code": "A101",
            "homepage_content": "冲刺",
            "countdown_label": "考研倒计时"
          },
          "today": {"minutes": 185, "sessions": 3, "first_start": "08:15"},
          "daily_target": {"minutes": 681, "hours": 11.35},
          "subject_targets": {
            "math": {"minutes": 300, "hours": 5.0},
            "major": {"minutes": 240, "hours": 4.0}
          },
          "active_session": {
            "id": 912,
            "subject": "math",
            "subject_label": "Mathematics",
            "chapter": "",
            "topic": "",
            "task_preset": 12,
            "task_path": "数学 › 严选题",
            "tags": [{"id": 1, "name": "高数", "color": "#2563eb"}],
            "status": "running",
            "learning_mode": "",
            "start_time": "2026-11-29T13:45:00+08:00",
            "end_time": null,
            "duration_minutes": 18,
            "is_paused": false,
            "efficiency_grade": "A",
            "efficiency_coefficient": 1.0,
            "credited_duration_minutes": 0,
            "title": "",
            "details": "",
            "breakthrough": "",
            "problems": "",
            "next_action": "",
            "disturbance_count": 0,
            "last_disturbance_at": null
          },
          "summary": {
            "total_minutes": 24500,
            "session_count": 320,
            "active_days": 140,
            "five_hour_days": 95,
            "current_streak": 14,
            "longest_streak": 42,
            "current_five_hour_streak": 6,
            "longest_five_hour_streak": 18,
            "average_start_time": "08:30"
          },
          "subject_totals": [{"subject": "math", "minutes": 12000}],
          "today_subject_totals": [
            {"subject": "math", "minutes": 125},
            {"subject": "english", "minutes": 0},
            {"subject": "major", "minutes": 60},
            {"subject": "training", "minutes": 0}
          ],
          "task_shortcuts": [],
          "tag_totals": [],
          "task_totals": [],
          "weekly_totals": [{"week_start": "2026-11-23", "minutes": 1800}],
          "monthly_totals": [{"month": "2026-11", "minutes": 8400}],
          "heatmap": [
            {"date": "2026-11-29", "minutes": 185, "sessions": 3, "first_start": "08:15", "level": 2, "five_hour_goal": false, "is_future": false, "is_exam_day": false}
          ],
          "daily_start_times": [{"date": "2026-11-29", "first_start": "08:15"}],
          "sprint_available": true,
          "sprint_progress": {
            "name": "考研最后20天冲刺",
            "start_date": "2026-11-26",
            "end_date": "2026-12-15",
            "days": 20,
            "day_index": 4,
            "daily_target_minutes": 681,
            "today": {
              "subjects": [
                {"subject": "math", "label": "数学二", "target_minutes": 300, "actual_minutes": 125.5, "base_minutes": 125.5, "extra_minutes": 0.0, "remaining_minutes": 174.5, "completion_percent": 41.8, "task": "Selected 严选题30道"}
              ],
              "credited_minutes": 185.5,
              "actual_minutes": 185.5,
              "extra_minutes": 0.0,
              "complete": false,
              "completion_percent": 27.2,
              "remaining_minutes": 495.5
            },
            "cumulative": {
              "target_minutes": 13620,
              "credited_minutes": 1950.5,
              "actual_minutes": 2010.0,
              "extra_minutes": 59.5,
              "completion_percent": 14.3,
              "completed_days": 2
            },
            "calendar": [
              {"date": "2026-11-26", "subjects": [], "credited_minutes": 681.0, "actual_minutes": 700.0, "extra_minutes": 19.0, "complete": true}
            ],
            "updated_at": "2026-11-29T14:03:00+08:00"
          }
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(DashboardOverview.self, from: json)
        XCTAssertEqual(decoded.activeSession?.id, 912)
        XCTAssertNil(decoded.activeSession?.uuid)
        XCTAssertEqual(decoded.activeSession?.subject, "math")
        XCTAssertEqual(decoded.sprintProgress?.dayIndex, 4)
        XCTAssertEqual(decoded.dailyTarget.minutes, 681)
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

    func testDrillHeatmapResponseExactBackendSchemaDecoding() throws {
        let json = Data("""
        {
          "mode": "questions",
          "question_count": 2,
          "topic_count": 1,
          "type_statistics": {
            "small": {"total": 1, "attempted": 1, "mastered": 1, "review": 0},
            "large": {"total": 1, "attempted": 0, "mastered": 0, "review": 0}
          },
          "statistics": {
            "attempted_question_count": 1,
            "mastered_question_count": 1,
            "review_question_count": 0,
            "master_rate_percent": 100.0,
            "average_time_seconds": 142.5
          },
          "groups": [
            {
              "document_id": 7,
              "document": "严选题高数",
              "source_category": "all",
              "statistics": {
                "attempted_question_count": 1,
                "mastered_question_count": 1,
                "review_question_count": 0,
                "coverage_percent": 50.0
              },
              "questions": [
                {
                  "question_type": "single_choice",
                  "type_group": "small",
                  "uuid": "q-small-1",
                  "source_indexed": false,
                  "order": 1,
                  "label": "01-001",
                  "topic": "极限",
                  "year": 2021,
                  "variant": "数二",
                  "attempt_count": 2,
                  "latest_result": "correct",
                  "review_overdue": false,
                  "state": "mastered"
                },
                {
                  "question_type": "solution",
                  "type_group": "large",
                  "uuid": "q-large-2",
                  "source_indexed": false,
                  "order": 2,
                  "label": "01-002",
                  "topic": "微分方程",
                  "year": 2016,
                  "variant": "数一",
                  "attempt_count": 0,
                  "latest_result": null,
                  "review_overdue": false,
                  "state": "unattempted"
                }
              ],
              "topics": []
            }
          ]
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(DrillHeatmapResponse.self, from: json)
        XCTAssertEqual(decoded.questionCount, 2)
        XCTAssertEqual(decoded.typeStatistics?["small"]?.total, 1)
        XCTAssertEqual(decoded.typeStatistics?["large"]?.total, 1)
        XCTAssertEqual(decoded.groups.first?.questions?.first?.typeGroup, "small")
        XCTAssertEqual(decoded.groups.first?.questions?.last?.typeGroup, "large")
        XCTAssertEqual(decoded.statistics?.averageTimeSeconds ?? 0, 142.5, accuracy: 0.01)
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

    func testLocalCacheManagementGranularStatsAndSafeCleanup() async {
        let tmpSQLite = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tmpMedia = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tmpLocalDrafts = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tmpCloudDrafts = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: tmpSQLite)
            try? FileManager.default.removeItem(at: tmpMedia)
            try? FileManager.default.removeItem(at: tmpLocalDrafts)
            try? FileManager.default.removeItem(at: tmpCloudDrafts)
        }

        // 1. SQLite granular stats + single question deletion + API-only clear
        let sql = SQLiteStore(directoryURL: tmpSQLite)
        let prefix = "https://47.95.10.128|u1"
        await sql.saveCache(scope: "\(prefix)|drill", key: "heatmap", data: Data("{\"ok\":true}".utf8))
        await sql.saveOpenedQuestion(
            scope: "\(prefix)|drill",
            uuid: "q-a",
            detailData: Data("{\"uuid\":\"q-a\",\"display_label\":\"01-001\",\"document_title\":\"严选题\"}".utf8)
        )
        await sql.saveOpenedQuestion(
            scope: "\(prefix)|ei",
            uuid: "q-b",
            detailData: Data("{\"uuid\":\"q-b\",\"display_label\":\"EI-02\",\"document_title\":\"892真题\"}".utf8)
        )

        let stats1 = await sql.cacheStats(scopePrefix: prefix)
        XCTAssertEqual(stats1.apiCacheCount, 1)
        XCTAssertEqual(stats1.questionCacheCount, 2)
        XCTAssertGreaterThan(stats1.dbFileBytes, 0)

        let listed = await sql.listCachedQuestions(scopePrefix: prefix, limit: 20)
        XCTAssertEqual(listed.count, 2)
        XCTAssertTrue(listed.contains(where: { $0.questionUUID == "q-a" && $0.title == "01-001" }))

        await sql.deleteCachedQuestion(scope: "\(prefix)|drill", uuid: "q-a")
        await sql.clearAPIResponsesOnly(scopePrefix: prefix)
        await sql.vacuum()

        let stats2 = await sql.cacheStats(scopePrefix: prefix)
        XCTAssertEqual(stats2.apiCacheCount, 0)
        XCTAssertEqual(stats2.questionCacheCount, 1)

        // 2. PencilDraftStore localDraftStats + clearAllLocalDrafts preserves cloud copy
        let drafts = PencilDraftStore(directoryURL: tmpLocalDrafts, cloudDirectoryURL: tmpCloudDrafts)
        await drafts.savePortableMeta(PortableDraftMeta(paperStyle: "grid", pageCount: 2, showOverlay: true, updatedAt: 2000), scope: "\(prefix)|drill", questionUUID: "q-draft-1")
        let draftStats1 = await drafts.localDraftStats()
        XCTAssertEqual(draftStats1.questionCount, 1)
        XCTAssertEqual(draftStats1.fileCount, 1)
        XCTAssertGreaterThan(draftStats1.totalBytes, 0)

        await drafts.clearAllLocalDrafts()
        let draftStats2 = await drafts.localDraftStats()
        XCTAssertEqual(draftStats2.questionCount, 0)
        XCTAssertEqual(draftStats2.totalBytes, 0)

        // Syncing back from cloud restores the cloud copy intact!
        let restoredSummary = await drafts.syncAllWithiCloud()
        XCTAssertEqual(restoredSummary.downloadedFiles, 1)
        let restoredMeta = await drafts.loadPortableMeta(scope: "\(prefix)|drill", questionUUID: "q-draft-1")
        XCTAssertEqual(restoredMeta?.pageCount, 2)

        // 3. MediaDiskCache stats & workspace clear
        let media = MediaDiskCache(directoryURL: tmpMedia, maxMegabytes: 200)
        let emptyMedia = await media.stats()
        XCTAssertEqual(emptyMedia.totalBytes, 0)
        XCTAssertEqual(emptyMedia.maxMegabytes, 200)

        // 4. Unlimited budget (0 MB) and hasCachedAsset check
        await media.setMaxMegabytes(0)
        let unlimitedCap = await media.currentMaxMegabytes()
        XCTAssertEqual(unlimitedCap, 0)
        let hasMissing = await media.hasCachedAsset(assetID: 99999, workspace: .drill)
        XCTAssertFalse(hasMissing)
    }

    func testEmptyCloudFolderBindingAndPrecomputedBookmark() async throws {
        let localDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let emptyTargetDir = FileManager.default.temporaryDirectory.appendingPathComponent("EmptyCloudFolder-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: emptyTargetDir, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: localDir)
            try? FileManager.default.removeItem(at: emptyTargetDir)
        }

        let store = PencilDraftStore(directoryURL: localDir)
        let precomputed = try emptyTargetDir.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        let boundName = try await store.bindUserCloudFolder(url: emptyTargetDir, precomputedBookmark: precomputed)
        XCTAssertEqual(boundName, emptyTargetDir.lastPathComponent)

        let draftsSubdir = emptyTargetDir.appendingPathComponent("LearningOS-Drafts", isDirectory: true)
        var isDir: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: draftsSubdir.path, isDirectory: &isDir) && isDir.boolValue)

        await store.clearBoundUserCloudFolder()
    }

    func testPortableDraftBackupArchiveExportAndTimestampMerge() async throws {
        let devADir = FileManager.default.temporaryDirectory.appendingPathComponent("DevA-\(UUID().uuidString)", isDirectory: true)
        let devBDir = FileManager.default.temporaryDirectory.appendingPathComponent("DevB-\(UUID().uuidString)", isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: devADir)
            try? FileManager.default.removeItem(at: devBDir)
        }

        let storeA = PencilDraftStore(directoryURL: devADir)
        let storeB = PencilDraftStore(directoryURL: devBDir)
        let scope = "https://47.95.10.128|u1|drill"

        await storeA.savePortableMeta(PortableDraftMeta(paperStyle: "dot", pageCount: 2, showOverlay: true, updatedAt: 1000), scope: scope, questionUUID: "q-only-a")
        await storeA.savePortableMeta(PortableDraftMeta(paperStyle: "ruled", pageCount: 1, showOverlay: true, updatedAt: 1000), scope: scope, questionUUID: "q-shared")

        let (archiveURL, fileCount, byteSize) = try await storeA.exportAllDraftsArchive()
        defer { try? FileManager.default.removeItem(at: archiveURL) }
        XCTAssertEqual(fileCount, 2)
        XCTAssertGreaterThan(byteSize, 0)

        // Device B already has a newer draft for q-shared (written 10s later)
        await storeB.savePortableMeta(PortableDraftMeta(paperStyle: "blank", pageCount: 4, showOverlay: false, updatedAt: 9999), scope: scope, questionUUID: "q-shared")
        let sharedMetaURL = devBDir.appendingPathComponent("u1_drill/q-shared/meta.json")
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: sharedMetaURL.path)

        let result = try await storeB.importDraftsArchive(from: archiveURL)
        XCTAssertEqual(result.totalInArchive, 2)
        XCTAssertEqual(result.importedFiles, 1)
        XCTAssertEqual(result.skippedOlderFiles, 1)

        let importedA = await storeB.loadPortableMeta(scope: scope, questionUUID: "q-only-a")
        XCTAssertEqual(importedA?.paperStyle, "dot")
        XCTAssertEqual(importedA?.pageCount, 2)

        let preservedB = await storeB.loadPortableMeta(scope: scope, questionUUID: "q-shared")
        XCTAssertEqual(preservedB?.paperStyle, "blank")
        XCTAssertEqual(preservedB?.pageCount, 4)
    }

    @MainActor
    func testPKCanvasViewZoomStrokeAlignmentZeroDrift() throws {
        let viewport = CGSize(width: 1024, height: 768)
        let window = UIWindow(frame: CGRect(origin: .zero, size: viewport))
        let host = GoodNotesCanvasHostView(frame: window.bounds)
        window.addSubview(host)
        window.makeKeyAndVisible()

        let canonicalWidth: CGFloat = 820
        let docHeight: CGFloat = 1800
        let bg = host.backgroundContentView
        let canvas = host.canvasView

        bg.bounds = CGRect(x: 0, y: 0, width: canonicalWidth, height: docHeight)
        // Bright red vertical stripe centered at canonical x = 410
        let marker = UIView(frame: CGRect(x: 406, y: 100, width: 8, height: 220))
        marker.backgroundColor = .red
        bg.addSubview(marker)

        canvas.minimumZoomScale = 0.2
        canvas.maximumZoomScale = 4.0
        canvas.zoomScale = 1.0
        canvas.contentSize = CGSize(width: canonicalWidth, height: docHeight)

        // Bright blue PKStroke vertically at canonical x = 410
        let ink = PKInk(.pen, color: .blue)
        var pts: [PKStrokePoint] = []
        for step in 0...20 {
            let y = 100.0 + CGFloat(step) * 11.0
            pts.append(PKStrokePoint(
                location: CGPoint(x: 410, y: y),
                timeOffset: TimeInterval(step) * 0.01,
                size: CGSize(width: 10, height: 10),
                opacity: 1.0,
                force: 1.0,
                azimuth: 0,
                altitude: .pi / 2
            ))
        }
        let path = PKStrokePath(controlPoints: pts, creationDate: Date())
        canvas.drawing = PKDrawing(strokes: [PKStroke(ink: ink, path: path)])

        func dumpHierarchy(_ view: UIView, indent: String = "") -> String {
            var lines: [String] = []
            let cls = NSStringFromClass(type(of: view))
            let p0 = view.convert(CGPoint.zero, to: host)
            let pX = view.convert(CGPoint(x: 100, y: 0), to: host)
            lines.append("\(indent)\(cls) frame=\(NSCoder.string(for: view.frame)) bounds=\(NSCoder.string(for: view.bounds)) p0=\(NSCoder.string(for: p0)) sx=\(String(format: "%.3f", (pX.x - p0.x)/100))")
            for sub in view.subviews where !NSStringFromClass(type(of: sub)).contains("ScrollIndicator") {
                lines.append(dumpHierarchy(sub, indent: indent + "  "))
            }
            return lines.joined(separator: "\n")
        }

        func findColorCentroidX(in image: UIImage, targetBlue: Bool) -> CGFloat? {
            guard let cg = image.cgImage else { return nil }
            let w = cg.width
            let h = cg.height
            let bytesPerPixel = 4
            let bytesPerRow = w * bytesPerPixel
            var data = [UInt8](repeating: 0, count: h * bytesPerRow)
            guard let ctx = CGContext(
                data: &data,
                width: w,
                height: h,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            var sumX: Double = 0
            var count: Double = 0
            for y in 0..<h {
                for x in 0..<w {
                    let idx = y * bytesPerRow + x * bytesPerPixel
                    let r = Int(data[idx])
                    let g = Int(data[idx + 1])
                    let b = Int(data[idx + 2])
                    let a = Int(data[idx + 3])
                    if a < 80 { continue }
                    if targetBlue {
                        if b > 140 && b > r + 60 && b > g + 60 {
                            sumX += Double(x)
                            count += 1
                        }
                    } else {
                        if r > 140 && r > b + 60 && r > g + 60 {
                            sumX += Double(x)
                            count += 1
                        }
                    }
                }
            }
            guard count > 10 else { return nil }
            return CGFloat(sumX / count) / image.scale
        }

        let cases: [(name: String, zoom: CGFloat, offset: CGPoint)] = [
            ("fit-1.22x", 1.22, CGPoint(x: -12, y: -12)),
            ("pinch-in-2.20x", 2.20, CGPoint(x: 380, y: 80)),
            ("pinch-in-3.00x", 3.00, CGPoint(x: 700, y: 120)),
            ("zoom-out-0.65x", 0.65, CGPoint(x: -245, y: -12)),
        ]

        for c in cases {
            canvas.zoomScale = c.zoom
            let scaledW = canonicalWidth * c.zoom
            let horizInset = max(12.0, (viewport.width - scaledW) / 2.0)
            canvas.contentInset = UIEdgeInsets(top: 12, left: horizInset, bottom: 24, right: horizInset)
            canvas.contentSize = CGSize(width: scaledW, height: docHeight * c.zoom)
            canvas.contentOffset = c.offset
            host.setNeedsLayout()
            host.layoutIfNeeded()

            let m = canvas.drawingToHostTransform(in: host)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            bg.layer.position = .zero
            bg.layer.setAffineTransform(m)
            CATransaction.commit()
            RunLoop.main.run(until: Date().addingTimeInterval(0.08))

            let fmt = UIGraphicsImageRendererFormat()
            fmt.scale = 1.0
            let renderRect = CGRect(origin: .zero, size: viewport)
            let bgSnap = UIGraphicsImageRenderer(size: viewport, format: fmt).image { _ in
                host.backgroundClipView.drawHierarchy(in: renderRect, afterScreenUpdates: true)
            }
            let inkSnap = UIGraphicsImageRenderer(size: viewport, format: fmt).image { _ in
                canvas.drawHierarchy(in: renderRect, afterScreenUpdates: true)
            }

            let bgX = findColorCentroidX(in: bgSnap, targetBlue: false)
            let inkX = findColorCentroidX(in: inkSnap, targetBlue: true)
            let diag = "[\(c.name)] zoom=\(c.zoom) offset=\(c.offset) inset=\(canvas.contentInset) bgX=\(String(describing: bgX)) inkX=\(String(describing: inkX)) matrix=\(m)\n\(dumpHierarchy(canvas))"
            print("ZOOM_DIAG:", diag)
            XCTAssertNotNil(bgX, "Red background marker not found: \(diag)")
            if let bx = bgX, let ix = inkX {
                XCTAssertEqual(ix, bx, accuracy: 4.0, "Stroke drifted horizontally vs background! \(diag)")
            }
        }
    }

    func testCrispDefaultPenPresetAndLegacyMonolineMigration() throws {
        // 1. Fresh install defaults to crisp .pen (1.8pt), not soft corner-rounding .monoline (2.2pt)
        let suiteName = "learningos.test.crisp_pen.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let fresh = PencilPresetStore.loadPresets(defaults: defaults)
        XCTAssertEqual(fresh.first?.id, "preset-black-fine")
        XCTAssertEqual(fresh.first?.inkKind, .pen)
        XCTAssertEqual(fresh.first?.width ?? 0, 1.8, accuracy: 0.001)

        // 2. Legacy untouched default black monoline preset migrates once to crisp .pen (1.8pt)
        let legacyPresets = [
            CustomPenPreset(
                id: "preset-black-fine",
                name: "黑细推导",
                inkKind: .monoline,
                colorHex: "#111111",
                width: 2.2,
                opacity: 1.0,
                adaptsToDarkPaper: true
            ),
            CustomPenPreset(
                id: "preset-custom-monoline",
                name: "我的单线笔",
                inkKind: .monoline,
                colorHex: "#007AFF",
                width: 3.0,
                opacity: 1.0,
                adaptsToDarkPaper: false
            ),
        ]
        PencilPresetStore.savePresets(legacyPresets, defaults: defaults)
        let migrated = PencilPresetStore.loadPresets(defaults: defaults)
        XCTAssertEqual(migrated[0].inkKind, .pen, "Untouched legacy black monoline preset should migrate to crisp .pen")
        XCTAssertEqual(migrated[0].width, 1.8, accuracy: 0.001)
        XCTAssertEqual(migrated[1].inkKind, .monoline, "User-customized monoline presets must be preserved")
        XCTAssertEqual(migrated[1].width, 3.0, accuracy: 0.001)

        // 3. After migration, if the user explicitly switches back to .monoline, it is NOT overwritten again
        var userChoice = migrated
        userChoice[0].inkKind = .monoline
        userChoice[0].width = 2.2
        PencilPresetStore.savePresets(userChoice, defaults: defaults)
        let reloaded = PencilPresetStore.loadPresets(defaults: defaults)
        XCTAssertEqual(reloaded[0].inkKind, .monoline)
        XCTAssertEqual(reloaded[0].width, 2.2, accuracy: 0.001)
    }

    @MainActor
    func testGoodNotesCanvasScrollPhysicsAndPalmRejectionGate() throws {
        // 1. Canvas physics invariants: no rubber-band zoom bounce (eliminates post-release ink/paper desync),
        //    damped GoodNotes deceleration rate (prevents runaway momentum).
        let canvas = GoodNotesPKCanvasView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        XCTAssertFalse(canvas.bouncesZoom, "bouncesZoom must be false to prevent over-zoom bounce desync")
        XCTAssertEqual(canvas.decelerationRate.rawValue, GoodNotesPKCanvasView.goodNotesDecelerationRate.rawValue, accuracy: 1e-5)
        XCTAssertLessThan(canvas.decelerationRate.rawValue, UIScrollView.DecelerationRate.normal.rawValue)

        // 2. Realistic iPadOS fingertips/thumbs (20–45pt majorRadius) must NEVER be misclassified as palms!
        let responsive = CanvasFeelConfig.preset(.responsiveBalanced)
        let strict = CanvasFeelConfig.preset(.strictPalmGuard)
        let normalFinger = PalmTouchGate.ActiveDirectTouch(maxRadius: 32.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 100, y: 200))
        let flatThumb = PalmTouchGate.ActiveDirectTouch(maxRadius: 44.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 210, y: 240))
        let pinchPalmBlob = PalmTouchGate.ActiveDirectTouch(maxRadius: 55.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 300, y: 300))
        let massivePalm = PalmTouchGate.ActiveDirectTouch(maxRadius: 72.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 320, y: 320))
        let palmDuringPencil = PalmTouchGate.ActiveDirectTouch(maxRadius: 28.0, startedDuringPencil: true, startedShortlyAfterPencil: false, location: CGPoint(x: 140, y: 220))
        let palmBeforePencil = PalmTouchGate.ActiveDirectTouch(maxRadius: 30.0, startedDuringPencil: false, startedShortlyAfterPencil: false, coexistedWithPencil: true, location: CGPoint(x: 160, y: 220))
        let closePatchA = PalmTouchGate.ActiveDirectTouch(maxRadius: 30.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 400, y: 400))
        let closePatchB = PalmTouchGate.ActiveDirectTouch(maxRadius: 30.0, startedDuringPencil: false, startedShortlyAfterPencil: false, location: CGPoint(x: 418, y: 412))

        XCTAssertFalse(normalFinger.isPalm, "Normal 32pt iPad fingertip must not be treated as palm")
        XCTAssertFalse(flatThumb.isPalm, "44pt flat thumb must not be treated as palm")
        XCTAssertTrue(massivePalm.isPalm)
        XCTAssertTrue(palmDuringPencil.isPalm)
        XCTAssertTrue(palmBeforePencil.isPalm, "Palm that landed before pencil and coexisted with pencil must be classified as palm")

        // 3a. Responsive balanced default: fast, responsive intentional pinching (0.14s cooldown, no hover block, no span block)
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isZoomLocked: true, isPencilActive: false, secondsSincePencilEnded: 5.0, activeDirectTouches: [normalFinger, flatThumb], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: true, secondsSincePencilEnded: 1.0, activeDirectTouches: [normalFinger, flatThumb], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 0.05, activeDirectTouches: [normalFinger, flatThumb], config: responsive))
        XCTAssertTrue(PalmTouchGate.shouldAllowPinch(isPencilActive: false, isPencilHovering: true, secondsSincePencilEnded: 0.25, activeDirectTouches: [normalFinger, flatThumb], config: responsive), "Responsive preset must not block intentional pinch while hovering")
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [palmBeforePencil, normalFinger], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [massivePalm, normalFinger], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [normalFinger, flatThumb, normalFinger], config: responsive))
        XCTAssertTrue(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [closePatchA, closePatchB], config: responsive))

        // 3b. Strict palm guard preset: enforces hover guard, 52pt pinch radius, 0.35s cooldown, and 36pt min span
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, isPencilHovering: true, secondsSincePencilEnded: 5.0, activeDirectTouches: [normalFinger, flatThumb], config: strict))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 0.25, activeDirectTouches: [normalFinger, flatThumb], config: strict))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [pinchPalmBlob, normalFinger], config: strict))
        XCTAssertFalse(PalmTouchGate.shouldAllowPinch(isPencilActive: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [closePatchA, closePatchB], config: strict))
        XCTAssertTrue(PalmTouchGate.shouldAllowPinch(isPencilActive: false, isPencilHovering: false, secondsSincePencilEnded: 1.0, activeDirectTouches: [normalFinger, flatThumb], config: strict))

        // 4. Pan gate: NEVER blocks normal iPad fingertips regardless of radius; only blocks while pencil is active or lingering palm alone
        XCTAssertFalse(PalmTouchGate.shouldAllowPan(isPencilActive: true, allowFingerDrawing: false, activeDirectTouches: [normalFinger], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPan(isPencilActive: false, allowFingerDrawing: false, activeDirectTouches: [palmDuringPencil], config: responsive))
        XCTAssertFalse(PalmTouchGate.shouldAllowPan(isPencilActive: false, allowFingerDrawing: false, activeDirectTouches: [palmBeforePencil], config: responsive))
        XCTAssertTrue(PalmTouchGate.shouldAllowPan(isPencilActive: false, allowFingerDrawing: false, activeDirectTouches: [normalFinger], config: responsive))
        XCTAssertTrue(PalmTouchGate.shouldAllowPan(isPencilActive: false, allowFingerDrawing: false, activeDirectTouches: [flatThumb], config: responsive))
        XCTAssertTrue(PalmTouchGate.shouldAllowPan(isPencilActive: false, allowFingerDrawing: false, activeDirectTouches: [palmBeforePencil, normalFinger], config: responsive))
    }

    @MainActor
    func testNonFullscreenOneXScrollAndAlternatingZoomZeroDrift() {
        let host = GoodNotesCanvasHostView(frame: CGRect(x: 0, y: 0, width: 844, height: 768))
        let canvas = host.canvasView
        canvas.minimumZoomScale = 0.4
        canvas.maximumZoomScale = 4.0
        canvas.expectedCanonicalSize = CGSize(width: 820, height: 2200)
        host.layoutIfNeeded()

        // 1. Exact 1.00x non-fullscreen scroll: background MUST scroll in lockstep with ink (never freeze at ty=0!)
        canvas.zoomScale = 1.0
        canvas.contentSize = CGSize(width: 820, height: 2200)
        canvas.contentOffset = CGPoint(x: -12, y: 260)
        let m1 = canvas.drawingToHostTransform(in: host)
        XCTAssertEqual(m1.a, 1.0, accuracy: 0.001)
        XCTAssertEqual(m1.d, 1.0, accuracy: 0.001)
        XCTAssertEqual(m1.tx, 12.0, accuracy: 0.01)
        XCTAssertEqual(m1.ty, -260.0, accuracy: 0.01)

        // 2. Rapid alternating zoom-in / zoom-out: transform always tracks (-contentOffset.x, -contentOffset.y, scale=zoom)
        let sequence: [(CGFloat, CGPoint)] = [
            (3.2, CGPoint(x: 540, y: 410)),
            (0.55, CGPoint(x: -196, y: 40)),
            (1.03, CGPoint(x: -12, y: 185)),
            (2.4, CGPoint(x: 310, y: 620)),
            (1.0, CGPoint(x: -12, y: 95)),
        ]
        for (z, offset) in sequence {
            canvas.zoomScale = z
            canvas.contentSize = CGSize(width: 820 * z, height: 2200 * z)
            canvas.contentOffset = offset
            let m = canvas.drawingToHostTransform(in: host)
            XCTAssertEqual(m.a, z, accuracy: 0.001)
            XCTAssertEqual(m.d, z, accuracy: 0.001)
            XCTAssertEqual(m.tx, -offset.x, accuracy: 0.01)
            XCTAssertEqual(m.ty, -offset.y, accuracy: 0.01)
        }
    }

    @MainActor
    func testLiveToolWidthAndEraserSyncWithoutSwiftUIUpdate() throws {
        let suiteName = "learningos.test.live_tool_sync.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = PencilToolController(defaults: defaults)
        let canvas = GoodNotesPKCanvasView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        canvas.applyTool(controller.currentPKTool(isDarkPaper: false))

        let syncToken = controller.addCanvasSyncListener { [weak canvas] in
            guard let canvas else { return }
            canvas.applyTool(controller.currentPKTool(isDarkPaper: false))
        }
        let reactivateToken = controller.addCanvasReactivationListener { [weak canvas] in
            guard let canvas else { return }
            canvas.reactivateDrawingAfterPopover(
                shouldEnableDrawing: true,
                tool: controller.currentPKTool(isDarkPaper: false)
            )
        }
        defer {
            controller.removeCanvasSyncListener(syncToken)
            controller.removeCanvasReactivationListener(reactivateToken)
        }

        // 1. Live width adjustment pushes immediately to PKCanvasView without needing SwiftUI updateUIView
        var edited = try XCTUnwrap(controller.activePreset)
        edited.width = 9.4
        edited.pressureSensitivity = 0.25
        edited.strokeStabilization = 0.60
        controller.updatePreset(edited, persist: false)
        let inkTool = try XCTUnwrap(canvas.tool as? PKInkingTool)
        XCTAssertEqual(inkTool.width, 9.4, accuracy: 0.05)
        XCTAssertTrue(canvas.drawingGestureRecognizer.isEnabled)

        // 2. Popover dismissal reactivation keeps tool applied and canvas interactive + scrollable
        controller.reactivateCanvasesAfterPopover()
        XCTAssertTrue(canvas.isUserInteractionEnabled)
        XCTAssertTrue(canvas.isScrollEnabled)
        XCTAssertTrue(canvas.drawingGestureRecognizer.isEnabled)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.width ?? 0, 9.4, accuracy: 0.05)

        // 3. Switching to vector eraser and bitmap eraser immediately updates PKCanvasView.tool
        controller.selectTool(.vectorEraser)
        XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .vector)

        controller.selectTool(.bitmapEraser)
        let bitmapType = (canvas.tool as? PKEraserTool)?.eraserType
        XCTAssertTrue(
            bitmapType == .bitmap || bitmapType == .fixedWidthBitmap,
            "Expected bitmap or fixedWidthBitmap eraser, got \(String(describing: bitmapType))"
        )
    }

    @MainActor
    func testMidStrokeToolChangeAndPopoverReactivationNeverCancelActiveStroke() throws {
        let suiteName = "learningos.test.mid_stroke_guard.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = PencilToolController(defaults: defaults)
        let canvas = GoodNotesPKCanvasView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))

        let initialTool = controller.currentPKTool(isDarkPaper: false)
        canvas.applyTool(initialTool)
        let initialWidth = try XCTUnwrap((canvas.tool as? PKInkingTool)?.width)

        var syncFireCount = 0
        let syncToken = controller.addCanvasSyncListener { [weak canvas] in
            syncFireCount += 1
            canvas?.applyTool(controller.currentPKTool(isDarkPaper: false))
        }
        let reactivateToken = controller.addCanvasReactivationListener { [weak canvas] in
            canvas?.reactivateDrawingAfterPopover(
                shouldEnableDrawing: true,
                tool: controller.currentPKTool(isDarkPaper: false)
            )
        }
        defer {
            controller.removeCanvasSyncListener(syncToken)
            controller.removeCanvasReactivationListener(reactivateToken)
        }

        // 1. Live width adjustment pushes once; persist-only follow-up with identical preset must NOT re-trigger tool sync
        var edited = try XCTUnwrap(controller.activePreset)
        edited.width = 4.6
        controller.updatePreset(edited, persist: false)
        XCTAssertEqual(syncFireCount, 1)
        let revAfterLiveEdit = controller.toolRevision
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.width ?? 0, 4.6, accuracy: 0.05)

        controller.updatePreset(edited, persist: true)
        XCTAssertEqual(controller.toolRevision, revAfterLiveEdit, "Persist-only save of unchanged preset must not bump toolRevision")
        XCTAssertEqual(syncFireCount, 1, "Persist-only save must not re-apply canvas.tool")
        let persistedWidth = PencilPresetStore.loadPresets(defaults: defaults).first(where: { $0.id == edited.id })?.width ?? 0
        XCTAssertEqual(persistedWidth, 4.6, accuracy: 0.05)

        // 2. Popover reactivation must NOT redundantly bump toolRevision or fire sync listeners
        controller.reactivateCanvasesAfterPopover()
        XCTAssertEqual(controller.toolRevision, revAfterLiveEdit)
        XCTAssertEqual(syncFireCount, 1)

        // 3. While Stroke #1 is actively in progress, delayed popover reactivation or tool push MUST defer until stroke ends
        canvas.handleStrokeDidBegin()
        XCTAssertTrue(canvas.isStrokeInProgress)

        let midStrokeTool = PKInkingTool(.fountainPen, color: .systemRed, width: 7.2)
        canvas.applyTool(midStrokeTool)
        canvas.reactivateDrawingAfterPopover(shouldEnableDrawing: true, tool: midStrokeTool)

        XCTAssertTrue(canvas.isStrokeInProgress, "Mid-stroke tool/reactivation call must not abort active stroke")
        XCTAssertTrue(canvas.drawingGestureRecognizer.isEnabled)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.width ?? 0, 4.6, accuracy: 0.05, "canvas.tool must stay untouched mid-stroke")
        XCTAssertNotEqual(initialWidth, 4.6)

        // 4. As soon as Stroke #1 finishes, the deferred tool applies cleanly
        canvas.handleStrokeDidEnd()
        XCTAssertFalse(canvas.isStrokeInProgress)
        let appliedAfterStroke = try XCTUnwrap(canvas.tool as? PKInkingTool)
        XCTAssertEqual(appliedAfterStroke.width, 7.2, accuracy: 0.05)
        XCTAssertEqual(appliedAfterStroke.inkType, PKInkingTool.InkType.fountainPen)

        // 5. Semantic tool equivalence helper accurately avoids redundant PKCanvasView.tool reassignments
        let penA1 = PKInkingTool(.pen, color: UIColor(red: 0, green: 0.48, blue: 1.0, alpha: 1.0), width: 2.4)
        let penA2 = PKInkingTool(.pen, color: UIColor(red: 0, green: 0.48, blue: 1.0, alpha: 1.0), width: 2.4)
        let penWider = PKInkingTool(.pen, color: UIColor(red: 0, green: 0.48, blue: 1.0, alpha: 1.0), width: 3.6)
        XCTAssertTrue(GoodNotesPKCanvasView.toolsAreEquivalent(penA1, penA2))
        XCTAssertFalse(GoodNotesPKCanvasView.toolsAreEquivalent(penA1, penWider))
        XCTAssertTrue(GoodNotesPKCanvasView.toolsAreEquivalent(PKEraserTool(.vector), PKEraserTool(.vector)))
        XCTAssertTrue(GoodNotesPKCanvasView.toolsAreEquivalent(PKLassoTool(), PKLassoTool()))
        XCTAssertFalse(GoodNotesPKCanvasView.toolsAreEquivalent(penA1, PKEraserTool(.vector)))
    }

    func testStrokeRefinementPressureSensitivityAndCornerPreservingStabilization() {
        // Build a stroke with high-frequency Y jitter on a horizontal segment, a sharp 90° corner, and varying forces
        let rawCoords: [(CGPoint, CGFloat)] = [
            (CGPoint(x: 0, y: 0), 0.3),
            (CGPoint(x: 20, y: 8), 2.1),
            (CGPoint(x: 40, y: -8), 0.4),
            (CGPoint(x: 60, y: 8), 2.2),
            (CGPoint(x: 80, y: 0), 1.0),    // sharp 90° corner
            (CGPoint(x: 80, y: 30), 0.5),
            (CGPoint(x: 80, y: 60), 1.9),
        ]
        let points = rawCoords.enumerated().map { idx, item in
            PKStrokePoint(
                location: item.0,
                timeOffset: TimeInterval(idx) * 0.01,
                size: CGSize(width: 2.0 + item.1, height: 2.0 + item.1),
                opacity: 1.0,
                force: item.1,
                azimuth: 0,
                altitude: .pi / 2
            )
        }
        let stroke = PKStroke(
            ink: PKInk(.pen, color: .black),
            path: PKStrokePath(controlPoints: points, creationDate: Date())
        )

        // 1. Neutral settings (0.50 pressure, 0.0 stabilization) return stroke unchanged
        XCTAssertFalse(StrokeRefinementEngine.needsRefinement(pressureSensitivity: 0.50, stabilization: 0.0))

        // 2. 0% pressure sensitivity flattens force variance to uniform mean
        let uniform = StrokeRefinementEngine.refineStroke(stroke, pressureSensitivity: 0.0, stabilization: 0.0)
        let uniformForces = Array(uniform.path).map(\.force)
        let forceSpread = (uniformForces.max() ?? 0) - (uniformForces.min() ?? 0)
        XCTAssertLessThan(forceSpread, 0.001, "0% pressure sensitivity should produce uniform force")

        // 3. High stabilization smooths mid-segment oscillation while keeping endpoints and the 90° corner crisp
        let stabilized = StrokeRefinementEngine.refineStroke(stroke, pressureSensitivity: 0.50, stabilization: 0.85)
        let stabPoints = Array(stabilized.path)
        XCTAssertEqual(stabPoints.first?.location ?? .zero, CGPoint(x: 0, y: 0))
        XCTAssertEqual(stabPoints.last?.location ?? .zero, CGPoint(x: 80, y: 60))
        XCTAssertLessThan(abs(stabPoints[2].location.y), 8.0, "Mid-segment tremor must be damped by stabilization")
        XCTAssertEqual(stabPoints[4].location.x, 80.0, accuracy: 0.01, "Sharp 90° corner must stay crisp")
        XCTAssertEqual(stabPoints[4].location.y, 0.0, accuracy: 0.01, "Sharp 90° corner must stay crisp")
    }

    @MainActor
    func testCanvasFeelSettingsPresetsAndLegacyPresetDecoding() throws {
        let suiteName = "learningos.test.canvas_feel.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = CanvasFeelSettingsStore(defaults: defaults)
        XCTAssertEqual(store.config.matchingPresetKind(), .responsiveBalanced)
        XCTAssertFalse(store.config.hoverPalmGuardEnabled)

        store.applyPreset(.strictPalmGuard)
        XCTAssertEqual(store.config.matchingPresetKind(), .strictPalmGuard)
        XCTAssertTrue(store.config.hoverPalmGuardEnabled)

        store.config.hoverZOffsetThreshold = 0.25
        store.config.scrollDirectionMode = .verticalOnly
        XCTAssertNil(store.config.matchingPresetKind(), "Custom tweak should switch to custom state")

        let reloaded = CanvasFeelSettingsStore(defaults: defaults)
        XCTAssertEqual(reloaded.config.hoverZOffsetThreshold, 0.25, accuracy: 0.001)
        XCTAssertEqual(reloaded.config.scrollDirectionMode, .verticalOnly)

        // Legacy preset JSON without pressureSensitivity/strokeStabilization decodes cleanly with defaults
        let legacyJSON = Data("""
        {"id":"legacy-1","name":"旧蓝笔","inkKind":"pen","colorHex":"#007AFF","width":2.4,"opacity":1.0,"adaptsToDarkPaper":false}
        """.utf8)
        let decoded = try JSONDecoder().decode(CustomPenPreset.self, from: legacyJSON)
        XCTAssertEqual(decoded.pressureSensitivity, 0.50, accuracy: 0.001)
        XCTAssertEqual(decoded.strokeStabilization, 0.0, accuracy: 0.001)
    }

    @MainActor
    func testThickPencilToolAndZoomLockKeepCanvasScrollable() throws {
        let suiteName = "learningos.test.thick_pencil_zoom_lock.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Thick 11pt pencil and out-of-range pencil widths must clamp cleanly into PencilKit's validWidthRange
        let thickPencil = CustomPenPreset(
            id: "test-thick-pencil",
            name: "粗铅笔",
            inkKind: .pencil,
            colorHex: "#1E3A8A",
            width: 11.0
        )
        let validRange = PKInkingTool.InkType.pencil.validWidthRange
        let pkThick = try XCTUnwrap(thickPencil.makePKTool(isDarkPaper: false) as? PKInkingTool)
        XCTAssertEqual(pkThick.inkType, .pencil)
        XCTAssertGreaterThanOrEqual(pkThick.width, validRange.lowerBound)
        XCTAssertLessThanOrEqual(pkThick.width, validRange.upperBound)
        XCTAssertEqual(pkThick.width, 11.0, accuracy: 0.01)

        // 2. Applying thick pencil tool and ending a stroke must NEVER disable scrolling or single-finger panning
        let canvas = GoodNotesPKCanvasView(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        canvas.expectedCanonicalSize = CGSize(width: 820, height: 2200)
        canvas.contentSize = CGSize(width: 820, height: 2200)
        canvas.applyTool(pkThick)
        canvas.handleStrokeDidBegin()
        canvas.handleStrokeDidEnd()

        XCTAssertTrue(canvas.isScrollEnabled)
        XCTAssertTrue(canvas.panGestureRecognizer.isEnabled)
        XCTAssertEqual(canvas.panGestureRecognizer.minimumNumberOfTouches, 1)
        XCTAssertEqual(canvas.drawingPolicy, .pencilOnly)
        XCTAssertFalse(canvas.isPencilCurrentlyActive)

        // 3. Zoom lock disables pinchGestureRecognizer while keeping pan scrolling enabled, and persists in controller
        let controller = PencilToolController(defaults: defaults)
        XCTAssertFalse(controller.isZoomLocked)
        controller.toggleZoomLocked()
        XCTAssertTrue(controller.isZoomLocked)
        XCTAssertTrue(PencilPresetStore.loadZoomLocked(defaults: defaults))

        canvas.setZoomLocked(controller.isZoomLocked)
        if let pinch = canvas.pinchGestureRecognizer {
            XCTAssertFalse(pinch.isEnabled)
        }
        XCTAssertTrue(canvas.isZoomLocked)
        XCTAssertTrue(canvas.isScrollEnabled)
        XCTAssertTrue(canvas.panGestureRecognizer.isEnabled)

        controller.toggleZoomLocked()
        canvas.setZoomLocked(controller.isZoomLocked)
        if let pinch = canvas.pinchGestureRecognizer {
            XCTAssertTrue(pinch.isEnabled)
        }
        XCTAssertFalse(canvas.isZoomLocked)

        // 4. Fullscreen top bar config includes .zoomLock by default and migrates legacy saved button sets once
        let freshButtons = FullscreenTopBarConfigStore.loadEnabled(defaults: defaults)
        XCTAssertTrue(freshButtons.contains(.zoomLock))

        let legacySet: Set<FullscreenTopBarButton> = [.prevNext, .answer, .zoom]
        FullscreenTopBarConfigStore.saveEnabled(legacySet, defaults: defaults)
        let migratedButtons = FullscreenTopBarConfigStore.loadEnabled(defaults: defaults)
        XCTAssertTrue(migratedButtons.contains(.zoomLock), "Legacy top bar config should auto-surface zoomLock once")

        var userDisabled = migratedButtons
        userDisabled.remove(.zoomLock)
        FullscreenTopBarConfigStore.saveEnabled(userDisabled, defaults: defaults)
        let reloadedButtons = FullscreenTopBarConfigStore.loadEnabled(defaults: defaults)
        XCTAssertFalse(reloadedButtons.contains(.zoomLock), "User choice to hide zoomLock must be respected after migration")
    }

    func testAgentPushOrderedCursorNavigationAndBanner() {
        let uuids = ["q-1", "q-2", "q-3"]

        let first = AgentPushOrderedCursor(orderedUUIDs: uuids, currentUUID: "q-1", label: "高次幂第1组")
        XCTAssertEqual(first.currentIndex, 0)
        XCTAssertNil(first.previousUUID)
        XCTAssertEqual(first.nextUUID, "q-2")
        XCTAssertEqual(first.bannerText, "高次幂第1组 · 第 1 / 3 题")

        let middle = AgentPushOrderedCursor(orderedUUIDs: uuids, currentUUID: "q-2", label: "高次幂第1组")
        XCTAssertEqual(middle.previousUUID, "q-1")
        XCTAssertEqual(middle.nextUUID, "q-3")
        XCTAssertEqual(middle.bannerText, "高次幂第1组 · 第 2 / 3 题")

        let last = AgentPushOrderedCursor(orderedUUIDs: uuids, currentUUID: "q-3", label: nil)
        XCTAssertEqual(last.previousUUID, "q-2")
        XCTAssertNil(last.nextUUID)
        XCTAssertEqual(last.bannerText, "Agent 推送 · 第 3 / 3 题")

        let missing = AgentPushOrderedCursor(orderedUUIDs: uuids, currentUUID: "unknown", label: "高次幂第1组")
        XCTAssertNil(missing.currentIndex)
        XCTAssertNil(missing.previousUUID)
        XCTAssertNil(missing.nextUUID)
        XCTAssertNil(missing.bannerText)
    }

    func testQuestionIdAndAgentPushDetailDecoding() throws {
        let summaryData = Data("""
        {"id":8859,"uuid":"64662603-c3b6-5c9b-8e5b-7e213ef1c9bc","display_label":"#078","document":"数二线代臻选题","state":"unattempted"}
        """.utf8)
        let summary = try JSONDecoder().decode(QuestionSummary.self, from: summaryData)
        XCTAssertEqual(summary.questionId, 8859)
        XCTAssertEqual(summary.uuid, "64662603-c3b6-5c9b-8e5b-7e213ef1c9bc")

        let suggData = Data("""
        {"query":"8859","results":[{"kind":"question_id","label":"ID 8859 · #078","query":"id:8859","filters":{"question_id":8859,"question_uuid":"64662603-c3b6-5c9b-8e5b-7e213ef1c9bc","document":27},"reason":"question_id"}]}
        """.utf8)
        let sugg = try JSONDecoder().decode(SearchSuggestionsResponse.self, from: suggData)
        XCTAssertEqual(sugg.results.first?.kind, "question_id")
        XCTAssertEqual(sugg.results.first?.filters?.questionId, 8859)
        XCTAssertEqual(sugg.results.first?.filters?.questionUuid, "64662603-c3b6-5c9b-8e5b-7e213ef1c9bc")

        let detailData = Data("""
        {
          "uuid":"p-1",
          "key":"k-1",
          "title":"高次幂 · 第1组",
          "description":"待定系数降次专练",
          "source":"agent",
          "created_at":"2026-12-01T10:00:00Z",
          "question_count":2,
          "attempted_count":1,
          "mastered_count":1,
          "review_count":0,
          "first_question":"q-1",
          "next_unmastered_question":"q-2",
          "items":[
            {"position":1,"question_id":8859,"question_uuid":"q-1","label":"#078","document":"数二线代臻选题","topic":"高次幂","question_type":"large","state":"mastered","review_overdue":false,"is_favorite":false,"review_later":true},
            {"position":2,"question_id":1476,"question_uuid":"q-2","label":"例题","document":"线性代数","topic":"高次幂","question_type":"large","state":"unattempted","review_overdue":false,"is_favorite":false,"review_later":false}
          ]
        }
        """.utf8)
        let groupDetail = try JSONDecoder().decode(AgentPushGroupDetail.self, from: detailData)
        XCTAssertEqual(groupDetail.masteredCount, 1)
        XCTAssertEqual(groupDetail.nextUnmasteredQuestion, "q-2")
        XCTAssertEqual(groupDetail.items.map(\.questionId), [8859, 1476])
    }

    @MainActor
    func testFloatingPenWidthPanelImmediateWriteAndFirstResponderRecovery() throws {
        let suiteName = "learningos.test.floating_pen_panel.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            XCTFail("Failed to allocate isolated UserDefaults suite")
            return
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = PencilToolController(defaults: defaults)
        let window: UIWindow = {
            if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
                let w = UIWindow(windowScene: scene)
                w.frame = CGRect(x: 0, y: 0, width: 1024, height: 768)
                return w
            }
            return UIWindow(frame: CGRect(x: 0, y: 0, width: 1024, height: 768))
        }()
        let hostVC = UIViewController()
        window.rootViewController = hostVC
        let canvas = GoodNotesPKCanvasView(frame: window.bounds)
        let inactiveCanvas = GoodNotesPKCanvasView(frame: window.bounds)
        let textField = UITextField(frame: CGRect(x: 20, y: 20, width: 200, height: 32))
        hostVC.view.addSubview(canvas)
        hostVC.view.addSubview(inactiveCanvas)
        hostVC.view.addSubview(textField)
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        canvas.applyTool(controller.currentPKTool(isDarkPaper: false))
        inactiveCanvas.applyTool(controller.currentPKTool(isDarkPaper: false))

        var reactivateCount = 0
        let syncToken = controller.addCanvasSyncListener { [weak canvas] in
            canvas?.applyTool(controller.currentPKTool(isDarkPaper: false))
        }
        let reactivateToken = controller.addCanvasReactivationListener { [weak canvas, weak inactiveCanvas] in
            reactivateCount += 1
            canvas?.reactivateDrawingAfterPopover(
                shouldEnableDrawing: true,
                tool: controller.currentPKTool(isDarkPaper: false),
                isActiveSurface: true
            )
            inactiveCanvas?.reactivateDrawingAfterPopover(
                shouldEnableDrawing: true,
                tool: controller.currentPKTool(isDarkPaper: false),
                isActiveSurface: false
            )
        }
        defer {
            controller.removeCanvasSyncListener(syncToken)
            controller.removeCanvasReactivationListener(reactivateToken)
        }

        // 1. Open floating panel for active preset, adjust width, and immediately start writing (passive dismiss)
        let preset = try XCTUnwrap(controller.activePreset)
        controller.toggleFloatingPanel(.editPreset(preset.id))
        XCTAssertEqual(controller.activeFloatingPanel, .editPreset(preset.id))

        var edited = preset
        edited.width = 3.8
        controller.updatePreset(edited, persist: true)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.width ?? 0, 3.8, accuracy: 0.05)

        // Starting a stroke passively dismisses the floating panel WITHOUT triggering reactivation
        canvas.handleStrokeDidBegin()
        controller.dismissFloatingPanel(reactivateCanvas: false)
        XCTAssertNil(controller.activeFloatingPanel)
        XCTAssertEqual(reactivateCount, 0)
        XCTAssertTrue(canvas.isStrokeInProgress)
        XCTAssertTrue(canvas.drawingGestureRecognizer.isEnabled)
        canvas.handleStrokeDidEnd()
        XCTAssertFalse(canvas.isStrokeInProgress)

        // 2. Explicit close ("完成") resigns TextField focus and hands first responder to active canvas only
        controller.openFloatingPanel(.editPreset(preset.id))
        _ = textField.becomeFirstResponder()
        XCTAssertTrue(textField.isFirstResponder)

        edited.width = 6.0
        controller.updatePreset(edited, persist: true)
        controller.dismissFloatingPanel(reactivateCanvas: true)
        XCTAssertNil(controller.activeFloatingPanel)
        XCTAssertEqual(reactivateCount, 1)
        XCTAssertFalse(textField.isFirstResponder)
        XCTAssertTrue(canvas.isFirstResponder, "Active canvas must reclaim first responder after closing pen panel")
        XCTAssertFalse(inactiveCanvas.isFirstResponder, "Inactive background canvas must not steal first responder")
        XCTAssertTrue(canvas.drawingGestureRecognizer.isEnabled)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.width ?? 0, 6.0, accuracy: 0.05)

        // 3. Switching to another tool or toggling system tool picker automatically closes any open panel
        controller.openFloatingPanel(.bitmapEraserSize)
        XCTAssertEqual(controller.activeFloatingPanel, .bitmapEraserSize)
        controller.selectTool(.vectorEraser)
        XCTAssertNil(controller.activeFloatingPanel)

        controller.openFloatingPanel(.addPreset)
        XCTAssertEqual(controller.activeFloatingPanel, .addPreset)
        controller.toggleSystemToolPicker()
        XCTAssertNil(controller.activeFloatingPanel)
    }

    @MainActor
    func testHandwritingSyncScopeParsingAndExamQuestionDetailFactory() {
        // 1. Normal practice scopes (drill & ei)
        let drillScope = HandwritingSyncManager.parseScope("https://47.95.10.128|u1|drill")
        XCTAssertEqual(drillScope.workspace, .drill)
        XCTAssertNil(drillScope.paperUUID)
        XCTAssertEqual(drillScope.contextKey, "")

        let eiScope = HandwritingSyncManager.parseScope("https://47.95.10.128|u1|ei")
        XCTAssertEqual(eiScope.workspace, .ei)
        XCTAssertNil(eiScope.paperUUID)
        XCTAssertEqual(eiScope.contextKey, "")

        // 2. Exam paper scope preserves workspace + paper UUID
        let examScope = HandwritingSyncManager.parseScope("https://47.95.10.128|u1|ei|paper_da29b2a0-1111-2222-3333-444455556666")
        XCTAssertEqual(examScope.workspace, .ei)
        XCTAssertEqual(examScope.paperUUID, "da29b2a0-1111-2222-3333-444455556666")
        XCTAssertEqual(examScope.contextKey, "paper:da29b2a0-1111-2222-3333-444455556666")

        // 3. ExamPaperItemPayload -> QuestionDetail factory maps label, mastery & favorite cleanly
        let json = """
        {
          "position": 7,
          "score": 10.0,
          "question": {
            "uuid": "6fac6cf8-0000-0000-0000-000000000007",
            "display_label": "Question 07",
            "source_label": "892-Q7",
            "document": "892模电",
            "topic": "放大电路",
            "is_favorite": true,
            "mastery_state": "review",
            "question_assets": []
          }
        }
        """
        let item = try! JSONDecoder().decode(ExamPaperItemPayload.self, from: Data(json.utf8))
        let detail = QuestionDetail.fromExamItem(item)
        XCTAssertEqual(detail.uuid, "6fac6cf8-0000-0000-0000-000000000007")
        XCTAssertEqual(detail.latestResult, "review")
        XCTAssertEqual(detail.isFavorite, true)
        XCTAssertEqual(detail.documentTitle, "892模电")
    }

    @MainActor
    func testExamGradingParsingAndEmptyHandwritingSkipsSync() throws {
        // 1. Exact backend /api/drill/papers/<uuid>/review/ payload schema (earned_score lives inside grading!)
        let reviewJSON = """
        {
          "uuid": "f2ab8798-0000-0000-0000-000000000001",
          "title": "电子信息 · 3 小时标准训练",
          "status": "completed",
          "duration_minutes": 180,
          "total_score": 150,
          "grading": {
            "title": "892第一次完整模拟考试",
            "exam_date": "2026-11-24",
            "score": 76.5,
            "maximum": 150,
            "actual_duration_seconds": 4200,
            "summary": "整体稳健",
            "strategy": "复习电路",
            "conflicts": ["第8题选项核实"],
            "weaknesses": {"电路原理": "参考方向易错"},
            "subjects": [{"subject": "电路原理", "score": 12.5, "maximum": 30}],
            "items": [
              {"position": 1, "question_uuid": "q-1", "status": "correct", "user_answer": "A", "reference": "A", "note": "推导严谨", "priority": "P2", "verification": "已核对", "earned": 3, "maximum": 3},
              {"position": 2, "question_uuid": "q-2", "status": "incorrect", "user_answer": "B", "reference": "C", "note": "译码器输出低有效\\n需要重写真值表", "priority": "P0", "verification": "原图核实", "earned": 0, "maximum": 3}
            ]
          },
          "items": [
            {"position": 1, "score": 3, "question": {"uuid": "q-1", "display_label": "Question 01", "document": "892数电", "topic": "组合逻辑", "question_assets": []}},
            {"position": 2, "score": 3, "question": {"uuid": "q-2", "display_label": "Question 02", "document": "892数电", "topic": "译码器", "question_assets": []}}
          ]
        }
        """
        let paper = try JSONDecoder().decode(ExamPaperSummary.self, from: Data(reviewJSON.utf8))
        XCTAssertEqual(paper.displayName, "892第一次完整模拟考试")
        XCTAssertEqual(paper.resolvedEarnedScore ?? -1, 76.5, accuracy: 0.001)
        XCTAssertEqual(paper.resolvedTotalScore ?? -1, 150, accuracy: 0.001)

        let report = try XCTUnwrap(paper.parsedGrading)
        XCTAssertEqual(report.subjects.count, 1)
        XCTAssertEqual(report.subjects.first?.maximum, 30)
        XCTAssertEqual(report.conflicts, ["第8题选项核实"])
        XCTAssertEqual(report.weaknesses.first?.subject, "电路原理")

        let q1 = try XCTUnwrap(paper.items?.first(where: { $0.position == 1 }))
        let q2 = try XCTUnwrap(paper.items?.first(where: { $0.position == 2 }))
        XCTAssertEqual(q1.resolvedVerdict(gradingItem: report.itemsByPosition[1]), .correct)
        XCTAssertEqual(q2.resolvedVerdict(gradingItem: report.itemsByPosition[2]), .incorrect)
        XCTAssertEqual(ExamScoreFormatter.fraction(earned: q1.resolvedEarnedScore(gradingItem: report.itemsByPosition[1]), maximum: q1.resolvedMaxScore(gradingItem: report.itemsByPosition[1])), "3/3")
        XCTAssertEqual(ExamScoreFormatter.fraction(earned: q2.resolvedEarnedScore(gradingItem: report.itemsByPosition[2]), maximum: q2.resolvedMaxScore(gradingItem: report.itemsByPosition[2])), "0/3")
        XCTAssertEqual(ExamScoreFormatter.fraction(earned: 76.5, maximum: 150), "76.5/150")

        // 2. RichGradingTextView uses fast native Text for plain multiline notes and auto-height KaTeX for math
        XCTAssertFalse(RichGradingTextView.needsKaTeXWebView("第一行评语\n第二行详细说明，无公式"))
        XCTAssertTrue(RichGradingTextView.needsKaTeXWebView("公式 $V_{CC} = 12\\text{V}$ 推导正确"))

        // 3. Empty handwriting drawing MUST NOT trigger sync (stays .idle)
        XCTAssertFalse(HandwritingSyncManager.shouldSync(drawing: PKDrawing()))
        XCTAssertEqual(HandwritingSyncManager.defaultDepartureDelaySeconds, 15.0, accuracy: 0.001)
    }

    private func makeNonEmptyTestDrawing(offsetX: CGFloat = 10) -> PKDrawing {
        let ink = PKInk(.pen, color: .black)
        let p0 = PKStrokePoint(location: CGPoint(x: offsetX, y: 10), timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        let p1 = PKStrokePoint(location: CGPoint(x: offsetX + 40, y: 35), timeOffset: 0.1, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: .pi / 2)
        let path = PKStrokePath(controlPoints: [p0, p1], creationDate: Date())
        return PKDrawing(strokes: [PKStroke(ink: ink, path: path)])
    }

    @MainActor
    func testHandwritingDelayedQueuePreviousIndicatorAndExamFullFlush() async throws {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = PencilDraftStore(directoryURL: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }

        final class Recorder: @unchecked Sendable {
            private let lock = NSLock()
            var uploaded: [(questionUUID: String, slot: String)] = []
            func append(_ q: String, _ s: String) {
                lock.lock(); defer { lock.unlock() }
                uploaded.append((q, s))
            }
            func snapshot() -> [(questionUUID: String, slot: String)] {
                lock.lock(); defer { lock.unlock() }
                return uploaded
            }
        }
        let recorder = Recorder()

        let syncMgr = HandwritingSyncManager(
            authTokenProvider: { "test-token" },
            retryDelaysSeconds: [0],
            uploadHandler: { _, questionUUID, fields, _ in
                recorder.append(questionUUID, fields["slot"] ?? "")
            }
        )

        let practiceScope = "https://47.95.10.128|u1|ei"
        let q1Drawing = makeNonEmptyTestDrawing(offsetX: 10)

        // 1. Departing 0-ink question triggers zero uploads and shows idle
        syncMgr.enqueueQuestionDeparture(
            scope: practiceScope,
            questionUUID: "q-empty",
            overlayDrawing: PKDrawing(),
            delaySeconds: 0.05,
            store: store
        )
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertEqual(syncMgr.state, .idle)
        XCTAssertTrue(recorder.snapshot().isEmpty)

        // 2. Departing written Q1 waits for delay, then uploads and marks Q1 synced;
        //    switching away from empty Q2 before Q1 finishes sets badge to idle (previous question = Q2),
        //    while Q1 still uploads cleanly in the background queue.
        syncMgr.enqueueQuestionDeparture(
            scope: practiceScope,
            questionUUID: "q-1",
            overlayDrawing: q1Drawing,
            delaySeconds: 0.15,
            store: store
        )
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(syncMgr.pendingDelayedCount, 1)
        XCTAssertEqual(syncMgr.state, .idle)

        // Now leave empty Q2 -> badge switches to Q2 (idle), Q1 remains queued
        syncMgr.enqueueQuestionDeparture(
            scope: practiceScope,
            questionUUID: "q-2-empty",
            overlayDrawing: PKDrawing(),
            delaySeconds: 0.15,
            store: store
        )
        // Wait for Q1's delayed queue + first-time PencilKit PNG rasterization on simulator to finish.
        let deadline = Date().addingTimeInterval(12.0)
        while syncMgr.stateForQuestion(scope: practiceScope, questionUUID: "q-1") != .synced && Date() < deadline {
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(syncMgr.state, .idle, "Badge must track previous question (q-2-empty), not q-1")
        XCTAssertEqual(syncMgr.stateForQuestion(scope: practiceScope, questionUUID: "q-1"), .synced)
        XCTAssertEqual(recorder.snapshot().map(\.questionUUID), ["q-1"])

        // 3. Exam submit immediately flushes ALL non-empty unsynced questions across the paper (0s delay),
        //    cancels pending 15s timers, and skips 0-ink questions.
        let paperUUID = "paper-abc"
        let examScope = "https://47.95.10.128|u1|ei|paper_\(paperUUID)"
        let examQ1 = makeNonEmptyTestDrawing(offsetX: 15)
        let examQ3 = makeNonEmptyTestDrawing(offsetX: 25)
        await store.saveOverlayDrawing(examQ1, scope: examScope, questionUUID: "eq-1")
        // eq-2 has 0 ink
        await store.saveOverlayDrawing(examQ3, scope: examScope, questionUUID: "eq-3")

        // Queue eq-1 with full 15s delay, then submit immediately
        syncMgr.enqueueQuestionDeparture(
            scope: examScope,
            questionUUID: "eq-1",
            overlayDrawing: examQ1,
            delaySeconds: 15.0,
            store: store
        )
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(syncMgr.pendingDelayedCount, 1)

        await syncMgr.flushExamPaperNow(
            scope: examScope,
            paperUUID: paperUUID,
            questionUUIDs: ["eq-1", "eq-2", "eq-3"],
            currentQuestionUUID: "eq-3",
            currentOverlay: examQ3,
            store: store
        )
        XCTAssertEqual(syncMgr.pendingDelayedCount, 0)
        XCTAssertEqual(syncMgr.state, .synced)
        let examUploaded = recorder.snapshot().map(\.questionUUID).filter { $0.hasPrefix("eq-") }
        XCTAssertEqual(examUploaded, ["eq-1", "eq-3"], "Exam submit must flush eq-1 & eq-3 and skip 0-ink eq-2")
    }

    @MainActor
    func testWallTimerAutoOmitOnConflictBrokenChainAndFastWarmup() throws {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let baseNow = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Freshly created / unclaimed timer (never obtained server lease) -> auto-omits with valid UUIDs
        let engine = WallTimerEngine()
        let unclaimedFields = engine.attemptTimingFields(now: baseNow, isOnline: true)
        XCTAssertEqual(unclaimedFields["timing_protocol"] as? Int, 2)
        XCTAssertEqual(unclaimedFields["timing_omit"] as? Bool, true)
        XCTAssertNil(unclaimedFields["time_spent_seconds"])
        XCTAssertNotNil(UUID(uuidString: unclaimedFields["timing_key"] as? String ?? ""))
        XCTAssertNotNil(UUID(uuidString: unclaimedFields["timing_owner"] as? String ?? ""))

        // 2. Healthy live server lease during warmup (< 1s elapsed) -> timing_omit=false, NO time_spent_seconds=0
        let serverKey = UUID().uuidString
        let warmupRespJSON: [String: Any] = [
            "protocol": 2,
            "time_basis": "wall_v1",
            "timing_key": serverKey,
            "starts_at": iso.string(from: baseNow.addingTimeInterval(3)),
            "sequence": 1,
            "lease_until": iso.string(from: baseNow.addingTimeInterval(45)),
            "finalized": false,
        ]
        let warmupResp = try JSONDecoder().decode(
            QuestionTimingResponse.self,
            from: JSONSerialization.data(withJSONObject: warmupRespJSON)
        )
        engine.applyServerTiming(warmupResp, now: baseNow)
        XCTAssertTrue(engine.hasServerLease)
        let warmupFields = engine.attemptTimingFields(now: baseNow, isOnline: true)
        XCTAssertEqual(warmupFields["timing_omit"] as? Bool, false)
        XCTAssertEqual(warmupFields["timing_key"] as? String, serverKey)
        XCTAssertNil(warmupFields["time_spent_seconds"], "Must never send time_spent_seconds=0 (backend min_value=1)")

        // 3. Healthy live server lease after 25s -> timing_omit=false and time_spent_seconds=22
        let runningNow = baseNow.addingTimeInterval(25)
        let runningFields = engine.attemptTimingFields(now: runningNow, isOnline: true)
        XCTAssertEqual(runningFields["timing_omit"] as? Bool, false)
        XCTAssertEqual(runningFields["timing_key"] as? String, serverKey)
        XCTAssertEqual(runningFields["time_spent_seconds"] as? Int, 22)

        // 4. Broken timing chain (lease_until expired after iPad sleep) -> auto-omits while preserving own key
        let expiredNow = baseNow.addingTimeInterval(90)
        let expiredFields = engine.attemptTimingFields(now: expiredNow, isOnline: true)
        XCTAssertEqual(expiredFields["timing_omit"] as? Bool, true)
        XCTAssertEqual(expiredFields["timing_key"] as? String, serverKey)
        XCTAssertNil(expiredFields["time_spent_seconds"])

        // 5. Offline submission -> auto-omits with fresh UUID key so outbox replay succeeds
        let offlineFields = engine.attemptTimingFields(now: runningNow, isOnline: false)
        XCTAssertEqual(offlineFields["timing_omit"] as? Bool, true)
        XCTAssertNotEqual(offlineFields["timing_key"] as? String, serverKey)
        XCTAssertNil(offlineFields["time_spent_seconds"])

        // 6. Conflict state (e.g. another device owns timer) -> auto-omits with fresh UUID key
        engine.applyConflictState(reason: "owner_mismatch", canReclaim: false)
        let conflictFields = engine.attemptTimingFields(now: runningNow, isOnline: true)
        XCTAssertEqual(conflictFields["timing_omit"] as? Bool, true)
        XCTAssertNotEqual(conflictFields["timing_key"] as? String, serverKey)
        XCTAssertNotNil(UUID(uuidString: conflictFields["timing_key"] as? String ?? ""))
        XCTAssertNil(conflictFields["time_spent_seconds"])

        // 7. Finalized after previous submit -> second submit on same question auto-omits with fresh UUID
        engine.applyServerTiming(warmupResp, now: baseNow)
        engine.markFinalizedAfterSubmission()
        let secondSubmitFields = engine.attemptTimingFields(now: runningNow, isOnline: true)
        XCTAssertEqual(secondSubmitFields["timing_omit"] as? Bool, true)
        XCTAssertNotEqual(secondSubmitFields["timing_key"] as? String, serverKey)
        XCTAssertNil(secondSubmitFields["time_spent_seconds"])

        // 8. 409 fallback payload scrubber preserves submission_key & mastery payload, strips timing duration, mints fresh timing_key
        let subKey = UUID().uuidString
        let originalPayload: [String: Any] = [
            "result": "correct",
            "note": "keep my note",
            "submission_key": subKey,
            "timing_protocol": 2,
            "timing_key": serverKey,
            "timing_owner": engine.owner,
            "timing_omit": false,
            "timing_elapsed_ms": 22_000,
            "timing_sequence": 3,
            "time_spent_seconds": 22,
            "used_hint": false,
        ]
        let scrubbed = WallTimerEngine.stripTimingToOmit(from: originalPayload, freshTimingKey: true)
        XCTAssertEqual(scrubbed["result"] as? String, "correct")
        XCTAssertEqual(scrubbed["note"] as? String, "keep my note")
        XCTAssertEqual(scrubbed["submission_key"] as? String, subKey)
        XCTAssertEqual(scrubbed["used_hint"] as? Bool, false)
        XCTAssertEqual(scrubbed["timing_protocol"] as? Int, 2)
        XCTAssertEqual(scrubbed["timing_omit"] as? Bool, true)
        XCTAssertNotEqual(scrubbed["timing_key"] as? String, serverKey)
        XCTAssertNotNil(UUID(uuidString: scrubbed["timing_key"] as? String ?? ""))
        XCTAssertEqual(scrubbed["timing_owner"] as? String, engine.owner)
        XCTAssertNil(scrubbed["time_spent_seconds"])
        XCTAssertNil(scrubbed["timing_sequence"])
        XCTAssertNil(scrubbed["timing_elapsed_ms"])
    }
}
