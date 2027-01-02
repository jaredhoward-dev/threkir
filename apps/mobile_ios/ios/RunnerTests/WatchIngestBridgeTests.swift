import Flutter
import WatchConnectivity
import XCTest

@testable import Runner

/// Pure-host tests for the seams of `WatchIngestBridge` that can run without a
/// live `WCSession`: the phone -> watch route payload check, the watch -> phone
/// ingest payload builder, the on-disk inbox that keeps what the watch sent
/// until Dart has it, and the hand-over. `WCSession` itself, and
/// `WCSessionFile`, cannot be constructed in a test, so these are the testable
/// seams — same convention as the Kotlin bridge tests on the Android twin.
final class WatchIngestBridgeTests: XCTestCase {

    private func routeArgs(
        points: Int,
        id: String = "route-1",
        name: String = "Canal loop",
        distance: Any = NSNumber(value: 5012.5)
    ) -> [String: Any] {
        [
            "route_id": id,
            "route_name": name,
            "route_distance_m": distance,
            "route_lat": (0..<points).map { 51.5 + Double($0) * 1e-5 },
            "route_lng": (0..<points).map { -0.12 + Double($0) * 1e-5 },
        ]
    }

    // MARK: - Route push cap

    func testMaxRoutePointsMatchesTheDartAndWatchConstants() {
        // Matched only by identical literals in `kMaxAppleWatchRoutePoints`
        // (apple_watch_route_bridge.dart) and `ArmedRoute.maxPoints`
        // (watch_ios). Drift means the phone queues a durable transfer the
        // watch drops whole, and the runner is told the push succeeded.
        XCTAssertEqual(WatchIngestBridge.maxRoutePoints, 512)
    }

    func testAcceptsAPayloadAtTheCap() {
        XCTAssertNotNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 512)))
    }

    func testAcceptsAPayloadJustUnderTheCap() {
        XCTAssertNotNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 511)))
    }

    func testRejectsAPayloadOnePointOverTheCap() {
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 513)))
    }

    func testRejectsARouteWithNoLineToFollow() {
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 0)))
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 1)))
    }

    func testAcceptsTheShortestUsableRoute() {
        XCTAssertNotNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 2)))
    }

    // MARK: - Route push argument decoding

    func testRejectsMismatchedCoordinateCounts() {
        var args = routeArgs(points: 10)
        args["route_lng"] = (0..<9).map { -0.12 + Double($0) * 1e-5 }
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
    }

    func testRejectsAMissingOrEmptyRouteId() {
        var args = routeArgs(points: 4)
        args.removeValue(forKey: "route_id")
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 4, id: "")))
    }

    func testRejectsAMissingRouteName() {
        var args = routeArgs(points: 4)
        args.removeValue(forKey: "route_name")
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
    }

    func testAcceptsAnEmptyRouteName() {
        // An unnamed saved route is still a route worth following.
        XCTAssertNotNil(WatchIngestBridge.routeUserInfo(from: routeArgs(points: 4, name: "")))
    }

    func testRejectsADistanceThatIsNotAFiniteNonNegativeNumber() {
        for bad in [Double.nan, .infinity, -.infinity, -1] {
            XCTAssertNil(
                WatchIngestBridge.routeUserInfo(
                    from: routeArgs(points: 4, distance: NSNumber(value: bad))
                ),
                "expected \(bad) to be rejected"
            )
        }
        var args = routeArgs(points: 4)
        args.removeValue(forKey: "route_distance_m")
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
        args["route_distance_m"] = "5012.5"
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
    }

    func testAcceptsAZeroDistance() {
        XCTAssertNotNil(
            WatchIngestBridge.routeUserInfo(
                from: routeArgs(points: 4, distance: NSNumber(value: 0))
            )
        )
    }

    func testRejectsCoordinatesThatAreNotNumberArrays() {
        var args = routeArgs(points: 4)
        args["route_lat"] = "51.5,51.6"
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))

        args = routeArgs(points: 4)
        args.removeValue(forKey: "route_lng")
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))

        args = routeArgs(points: 4)
        args["route_lng"] = ["a", "b", "c", "d"]
        XCTAssertNil(WatchIngestBridge.routeUserInfo(from: args))
    }

    func testPayloadCarriesTheFiveWireKeysAndNothingElse() throws {
        var args = routeArgs(points: 3)
        args["route_colour"] = "teal"
        let payload = try XCTUnwrap(WatchIngestBridge.routeUserInfo(from: args))
        XCTAssertEqual(
            Set(payload.keys),
            ["route_id", "route_name", "route_distance_m", "route_lat", "route_lng"]
        )
    }

    func testPayloadPreservesCoordinateOrder() throws {
        let latitudes = [51.5, 51.6, 51.7]
        let longitudes = [-0.12, -0.13, -0.14]
        let payload = try XCTUnwrap(
            WatchIngestBridge.routeUserInfo(from: [
                "route_id": "route-1",
                "route_name": "Canal loop",
                "route_distance_m": NSNumber(value: 1200.0),
                "route_lat": latitudes,
                "route_lng": longitudes,
            ])
        )
        XCTAssertEqual(payload["route_lat"] as? [Double], latitudes)
        XCTAssertEqual(payload["route_lng"] as? [Double], longitudes)
    }

    // MARK: - Workout push

    func testWorkoutPushForwardsTheJsonTextUnderOneKey() {
        let json = #"{"v":1,"plan_workout_id":"pw-3","steps":[]}"#
        let payload = WatchIngestBridge.workoutUserInfo(from: ["workout_json": json])
        XCTAssertEqual(payload?.keys.sorted(), ["todays_workout"])
        XCTAssertEqual(payload?["todays_workout"] as? String, json)
    }

    func testWorkoutPushForwardsTheNothingTodayValue() {
        // The explicit empty push is how the wrist drops a stale workout, so
        // it must reach the queue like any other.
        XCTAssertNotNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": #"{"v":1}"#]))
    }

    func testWorkoutPushRefusesWhatTheWatchCouldNeverDecode() {
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: [:]))
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": NSNumber(value: 1)]))
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": "not json"]))
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": "[1,2]"]))
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": #"{"v":2}"#]))
        XCTAssertNil(WatchIngestBridge.workoutUserInfo(from: ["workout_json": #"{"plan_workout_id":"x"}"#]))
    }

    // MARK: - Park course push

    private var parkCourse: [String: Any] {
        [
            "course_id": "course-1",
            "course_name": "Beaver Lake Trail",
            "course_distance_m": 3595.0,
            "start_gate_lat": 37.386024,
            "start_gate_lng": -77.584133,
            "start_gate_bearing_deg": 153.1484956563911,
            "start_gate_half_width_m": 15.0,
            "end_gate_lat": 37.386024,
            "end_gate_lng": -77.584133,
            "end_gate_bearing_deg": 191.48459767326835,
            "end_gate_half_width_m": 15.0,
            "checkpoint_lat": [37.384171, 37.382147],
            "checkpoint_lng": [-77.585807, -77.590548],
            "line_lat": [37.386024, 37.384171, 37.386024],
            "line_lng": [-77.584133, -77.585807, -77.584133],
        ]
    }

    func testParkCoursePushRepacksTheFifteenKeysUnderItsOwnKey() {
        let payload = WatchIngestBridge.parkCourseUserInfo(from: ["park_course": parkCourse])
        XCTAssertEqual(payload?.keys.sorted(), ["park_course"])
        let course = payload?["park_course"] as? [String: Any]
        XCTAssertEqual(course?.keys.sorted(), parkCourse.keys.sorted())
        XCTAssertEqual(course?["course_id"] as? String, "course-1")
        XCTAssertEqual(course?["end_gate_bearing_deg"] as? Double, 191.48459767326835)
        XCTAssertEqual(course?["checkpoint_lng"] as? [Double], [-77.585807, -77.590548])
        XCTAssertEqual(course?["line_lat"] as? [Double], [37.386024, 37.384171, 37.386024])
    }

    func testParkCoursePushForwardsTheEmptyClear() {
        // Arming a plain route and signing out both clear the wrist's course
        // with an empty dictionary, so it must reach the queue.
        let payload = WatchIngestBridge.parkCourseUserInfo(from: ["park_course": [String: Any]()])
        XCTAssertEqual((payload?["park_course"] as? [String: Any])?.isEmpty, true)
    }

    func testParkCoursePushRefusesWhatTheWatchWouldRefuse() {
        XCTAssertNil(WatchIngestBridge.parkCourseUserInfo(from: [:]))
        XCTAssertNil(WatchIngestBridge.parkCourseUserInfo(from: ["park_course": "nope"]))
        func refused(_ change: (inout [String: Any]) -> Void) -> Bool {
            var course = parkCourse
            change(&course)
            return WatchIngestBridge.parkCourseUserInfo(from: ["park_course": course]) == nil
        }
        XCTAssertTrue(refused { $0["course_id"] = "" })
        XCTAssertTrue(refused { $0.removeValue(forKey: "end_gate_bearing_deg") })
        XCTAssertTrue(refused { $0["course_distance_m"] = 0.0 })
        XCTAssertTrue(refused { $0["course_distance_m"] = Double.nan })
        XCTAssertTrue(refused { $0["start_gate_half_width_m"] = 0.0 })
        XCTAssertTrue(refused { $0["start_gate_lat"] = 90.0 })
        XCTAssertTrue(refused { $0["checkpoint_lat"] = [37.0] })
        XCTAssertTrue(refused {
            $0["checkpoint_lat"] = Array(repeating: 37.0, count: 51)
            $0["checkpoint_lng"] = Array(repeating: -77.0, count: 51)
        })
        XCTAssertFalse(refused {
            $0["checkpoint_lat"] = Array(repeating: 37.0, count: 50)
            $0["checkpoint_lng"] = Array(repeating: -77.0, count: 50)
        })
        // The course line (decisions § 2652): the Dart encoder always sends
        // it, so a missing, uneven, one-point, oversized or off-globe line is
        // a payload the phone refuses before the queue.
        XCTAssertTrue(refused { $0.removeValue(forKey: "line_lat") })
        XCTAssertTrue(refused { $0["line_lng"] = [-77.0] })
        XCTAssertTrue(refused {
            $0["line_lat"] = [37.0]
            $0["line_lng"] = [-77.0]
        })
        XCTAssertTrue(refused { $0["line_lat"] = [37.0, 91.0, 37.0] })
        XCTAssertTrue(refused {
            $0["line_lat"] = Array(repeating: 37.0, count: 201)
            $0["line_lng"] = Array(repeating: -77.0, count: 201)
        })
        XCTAssertFalse(refused {
            $0["line_lat"] = Array(repeating: 37.0, count: 200)
            $0["line_lng"] = Array(repeating: -77.0, count: 200)
        })
    }

    // MARK: - Park course clear held for a missing watch

    /// Answers whether a watch is there, and records what would have gone to
    /// `transferUserInfo`, so the hold-and-flush rule runs without a session.
    private final class ParkCourseBridge: WatchIngestBridge {
        var watchThere = false
        var transferred: [[String: Any]] = []

        override func canDeliverParkCourse() -> Bool { watchThere }

        override func transferParkCourse(_ payload: [String: Any]) {
            transferred.append(payload)
        }
    }

    private let courseClear: [String: Any] = ["park_course": [String: Any]()]

    private func isClear(_ payload: [String: Any]) -> Bool {
        (payload["park_course"] as? [String: Any])?.isEmpty == true
    }

    /// A bridge on its own defaults suite, removed when the test ends.
    private func parkCourseBridge(suite: String? = nil) -> ParkCourseBridge {
        let name = suite ?? "WatchIngestBridgeTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        if suite == nil {
            addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        }
        let bridge = ParkCourseBridge()
        bridge.parkCourseDefaults = defaults
        bridge.inbox = temporaryInbox()
        return bridge
    }

    func testASignOutClearWithNoWatchIsHeldRatherThanRefused() {
        // The sign-out clear used to be refused here, so a watch unpaired or
        // missing the app at sign-out kept the departing runner's course.
        let bridge = parkCourseBridge()
        XCTAssertTrue(bridge.deliverParkCourse(courseClear))
        XCTAssertTrue(bridge.transferred.isEmpty)
        XCTAssertTrue(bridge.parkCourseClearPending)
    }

    func testAHeldClearGoesWhenTheWatchComesBack() {
        let bridge = parkCourseBridge()
        _ = bridge.deliverParkCourse(courseClear)
        bridge.flushPendingParkCourseClear()
        XCTAssertTrue(bridge.transferred.isEmpty, "still no watch to take it")
        bridge.watchThere = true
        bridge.sessionWatchStateDidChange(WCSession.default)
        XCTAssertEqual(bridge.transferred.count, 1)
        XCTAssertTrue(isClear(bridge.transferred[0]))
        XCTAssertFalse(bridge.parkCourseClearPending)
        bridge.flushPendingParkCourseClear()
        XCTAssertEqual(bridge.transferred.count, 1, "sent once")
    }

    func testActivationSendsAHeldClear() {
        let bridge = parkCourseBridge()
        _ = bridge.deliverParkCourse(courseClear)
        bridge.watchThere = true
        bridge.session(WCSession.default, activationDidCompleteWith: .activated, error: nil)
        XCTAssertEqual(bridge.transferred.count, 1)
        XCTAssertTrue(isClear(bridge.transferred[0]))
    }

    func testAHeldClearOutlivesTheBridgeThatHeldIt() {
        let name = "WatchIngestBridgeTests.\(UUID().uuidString)"
        addTeardownBlock { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        _ = parkCourseBridge(suite: name).deliverParkCourse(courseClear)
        let relaunched = parkCourseBridge(suite: name)
        relaunched.watchThere = true
        relaunched.flushPendingParkCourseClear()
        XCTAssertEqual(relaunched.transferred.count, 1)
    }

    func testACourseArmWithNoWatchIsStillRefusedAndTheHeldClearStands() throws {
        let arm = try XCTUnwrap(WatchIngestBridge.parkCourseUserInfo(from: ["park_course": parkCourse]))
        let bridge = parkCourseBridge()
        _ = bridge.deliverParkCourse(courseClear)
        XCTAssertFalse(bridge.deliverParkCourse(arm))
        XCTAssertTrue(bridge.transferred.isEmpty)
        XCTAssertTrue(bridge.parkCourseClearPending)
    }

    func testADeliveredArmSupersedesAHeldClear() throws {
        // The arm states the course the wrist should hold now; a stale clear
        // sent after it would take that course off again.
        let arm = try XCTUnwrap(WatchIngestBridge.parkCourseUserInfo(from: ["park_course": parkCourse]))
        let bridge = parkCourseBridge()
        _ = bridge.deliverParkCourse(courseClear)
        bridge.watchThere = true
        XCTAssertTrue(bridge.deliverParkCourse(arm))
        XCTAssertFalse(bridge.parkCourseClearPending)
        bridge.flushPendingParkCourseClear()
        XCTAssertEqual(bridge.transferred.count, 1)
        XCTAssertFalse(isClear(bridge.transferred[0]))
    }

    // MARK: - Ingest payload

    private var fullMetadata: [String: Any] {
        [
            "id": "run-7",
            "started_at": "2026-09-20T06:30:00Z",
            "source": "apple_watch",
            "activity_type": "run",
            "last_modified_at": "2026-09-20T07:35:00Z",
            "duration_s": NSNumber(value: 3_902),
            "distance_m": NSNumber(value: 12_040.5),
            "avg_bpm": NSNumber(value: 148),
            "hr_coverage": NSNumber(value: 0.93),
            "steps": NSNumber(value: 7_412),
            "laps": "[{\"n\":1}]",
            "is_public": true,
            "route_id": "3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10",
            "plan_workout_id": "pw-3",
            "workout_adherence": "partial",
            "workout_step_results": [[
                "step_index": NSNumber(value: 0),
                "kind": "warmup",
                "status": "completed",
            ]],
        ]
    }

    func testIngestPayloadForwardsEveryKnownKeyPlusTheTrack() {
        let payload = WatchIngestBridge.ingestPayload(metadata: fullMetadata, track: "[]")
        XCTAssertEqual(Set(payload.keys), Set(fullMetadata.keys).union(["track"]))
        XCTAssertEqual(payload["id"] as? String, "run-7")
        XCTAssertEqual(payload["source"] as? String, "apple_watch")
        XCTAssertEqual(payload["avg_bpm"] as? Int, 148)
        XCTAssertEqual(payload["steps"] as? Int, 7_412)
    }

    func testIngestPayloadDropsMetadataTheDartSideDoesNotRead() {
        var metadata = fullMetadata
        metadata["device_name"] = "Apple Watch Ultra"
        metadata["schema"] = NSNumber(value: 2)
        let payload = WatchIngestBridge.ingestPayload(metadata: metadata, track: "[]")
        XCTAssertNil(payload["device_name"])
        XCTAssertNil(payload["schema"])
    }

    func testIngestPayloadOmitsRatherThanNullsAbsentKeys() {
        // An absent optional must stay absent: a key present with NSNull would
        // cross the channel as a Dart null and overwrite a real value.
        let payload = WatchIngestBridge.ingestPayload(
            metadata: ["id": "run-7", "started_at": "2026-09-20T06:30:00Z"],
            track: "[]"
        )
        XCTAssertEqual(Set(payload.keys), ["id", "started_at", "track"])
    }

    func testIngestPayloadForwardsTheCompleteTrackClaim() {
        var metadata = fullMetadata
        metadata["track_complete"] = true
        let payload = WatchIngestBridge.ingestPayload(metadata: metadata, track: "[]")
        XCTAssertEqual(payload["track_complete"] as? Bool, true)
    }

    func testIngestPayloadCarriesTheVisibilityTheWristStamped() {
        let payload = WatchIngestBridge.ingestPayload(metadata: fullMetadata, track: "[]")
        XCTAssertEqual(payload["is_public"] as? Bool, true)
    }

    func testIngestPayloadCarriesTheRouteTheRunFollowed() {
        let payload = WatchIngestBridge.ingestPayload(metadata: fullMetadata, track: "[]")
        XCTAssertEqual(payload["route_id"] as? String, "3f2b8c1e-5a47-4d0b-9c36-1e7a2b9d4f10")
        var free = fullMetadata
        free.removeValue(forKey: "route_id")
        XCTAssertNil(WatchIngestBridge.ingestPayload(metadata: free, track: "[]")["route_id"],
                     "a free run names no route")
    }

    // MARK: - Preference push

    private let requiredPrefs: [String: Any] = ["preferred_unit": "km", "audio_cues": true]

    func testPrefsContextCarriesTheThreeSettingsTheWatchApplies() throws {
        var args = requiredPrefs
        args["default_activity_type"] = "hike"
        args["privacy_default"] = "public"
        args["hr_zone_cutoffs"] = [114, 133, 152, 171, 190]
        let context = try XCTUnwrap(WatchIngestBridge.prefsContext(from: args))
        XCTAssertEqual(context["default_activity_type"] as? String, "hike")
        XCTAssertEqual(context["privacy_default"] as? String, "public")
        XCTAssertEqual(context["hr_zone_cutoffs"] as? [Int], [114, 133, 152, 171, 190])
    }

    func testPrefsContextKeepsAnEmptyLadderBecauseThatIsHowZonesAreCleared() throws {
        var args = requiredPrefs
        args["hr_zone_cutoffs"] = [Int]()
        let context = try XCTUnwrap(WatchIngestBridge.prefsContext(from: args))
        XCTAssertEqual(context["hr_zone_cutoffs"] as? [Int], [])
    }

    func testARogueOptionalIsDroppedAloneAndTheRequiredPairStillShips() throws {
        var args = requiredPrefs
        args["default_activity_type"] = "stroller"
        args["privacy_default"] = "everyone"
        args["hr_zone_cutoffs"] = [150, 140, 130, 120, 110]
        let context = try XCTUnwrap(WatchIngestBridge.prefsContext(from: args))
        XCTAssertEqual(Set(context.keys), ["preferred_unit", "audio_cues"])
    }

    func testPrefsContextCarriesTheTwoWorkoutVoiceSwitches() throws {
        var args = requiredPrefs
        args["voice_feedback_verbosity"] = "minimal"
        args["voice_cue_workout_steps"] = false
        let context = try XCTUnwrap(WatchIngestBridge.prefsContext(from: args))
        XCTAssertEqual(context["voice_feedback_verbosity"] as? String, "minimal")
        // A false is the runner silencing step calls on the wrist, not an
        // absence, so it has to survive the repack.
        XCTAssertEqual(context["voice_cue_workout_steps"] as? Bool, false)
    }

    func testARogueVerbosityIsDroppedAloneRatherThanReadAsFull() throws {
        var args = requiredPrefs
        args["voice_feedback_verbosity"] = "quiet"
        args["voice_cue_workout_steps"] = "no"
        let context = try XCTUnwrap(WatchIngestBridge.prefsContext(from: args))
        XCTAssertEqual(Set(context.keys), ["preferred_unit", "audio_cues"])
    }

    func testTheZoneLadderGateMatchesTheWatchDecoder() {
        XCTAssertTrue(WatchIngestBridge.isZoneLadder([]))
        XCTAssertTrue(WatchIngestBridge.isZoneLadder([40, 100, 150, 200, 240]))
        XCTAssertFalse(WatchIngestBridge.isZoneLadder([39, 100, 150, 200, 240]))
        XCTAssertFalse(WatchIngestBridge.isZoneLadder([40, 100, 150, 200, 241]))
        XCTAssertFalse(WatchIngestBridge.isZoneLadder([100, 100, 150, 200, 240]))
        XCTAssertFalse(WatchIngestBridge.isZoneLadder([100, 150, 200, 240]))
    }

    func testIngestPayloadKeepsTheTrackVerbatim() {
        let track = #"[{"lat":51.5,"lng":-0.12,"t":0}]"#
        let payload = WatchIngestBridge.ingestPayload(metadata: fullMetadata, track: track)
        XCTAssertEqual(payload["track"] as? String, track)
    }

    // MARK: - Finisher time payload

    private func raceResult(
        event: String = "event-1",
        instance: String = "2026-05-22T18:00:00+00:00",
        run: String = "run-9",
        duration: Int = 5_412
    ) -> [String: Any] {
        [
            "race_result_event_id": event,
            "race_result_instance_start": instance,
            "race_result_run_id": run,
            "race_result_duration_s": NSNumber(value: duration),
            "race_result_distance_m": NSNumber(value: 21_097.5),
        ]
    }

    func testAFinisherTimeCarriesWhenItsRunStartedOnlyWhenTheWatchSentIt() {
        XCTAssertEqual(
            WatchIngestBridge.raceResultPayload(from: raceResult())?.keys.sorted(),
            raceResult().keys.sorted()
        )
        var timed = raceResult()
        timed["race_result_started_at"] = "2026-05-22T18:03:00Z"
        XCTAssertEqual(
            WatchIngestBridge.raceResultPayload(from: timed)?["race_result_started_at"] as? String,
            "2026-05-22T18:03:00Z"
        )
    }

    // MARK: - Inbox

    private func temporaryDirectory() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("WatchIngestBridgeTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func temporaryInbox() -> WatchInbox {
        WatchInbox(directory: temporaryDirectory().appendingPathComponent("watch_inbox"))
    }

    /// An inbox whose every write fails: its directory is a file.
    private func brokenInbox() throws -> WatchInbox {
        let url = temporaryDirectory().appendingPathComponent("not_a_directory")
        try Data("x".utf8).write(to: url)
        return WatchInbox(directory: url)
    }

    private func watchRun(_ id: String, track: String = "[]") -> WatchDelivery {
        WatchDelivery(kind: .run, payload: ["id": id, "track": track])
    }

    private func finisherTime(event: String) -> WatchDelivery {
        WatchDelivery(kind: .raceResult, payload: raceResult(event: event))
    }

    /// Store, dated `age` seconds ago so the order does not rest on the clock.
    @discardableResult
    private func store(_ delivery: WatchDelivery, in inbox: WatchInbox, age: TimeInterval) throws -> String {
        let name = delivery.entryName()
        XCTAssertTrue(inbox.store(delivery, as: name))
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSinceNow: -age)],
            ofItemAtPath: inbox.directory.appendingPathComponent(name).path
        )
        return name
    }

    private func setAsideNames(_ inbox: WatchInbox) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: inbox.setAsideDirectory.path)) ?? []
    }

    func testAnEntryReadsBackWithItsTypes() throws {
        let inbox = temporaryInbox()
        let track = #"[{"lat":51.5,"lng":-0.12,"t":0}]"#
        let sent = WatchDelivery(
            kind: .run,
            payload: WatchIngestBridge.ingestPayload(metadata: fullMetadata, track: track)
        )
        let name = try store(sent, in: inbox, age: 0)
        guard case .delivery(let back) = inbox.read(name) else {
            return XCTFail("the entry did not read back")
        }
        XCTAssertEqual(back.kind, .run)
        XCTAssertTrue(
            (back.payload as NSDictionary).isEqual(to: sent.payload),
            "the run Dart gets after a relaunch is the one the watch sent"
        )
    }

    func testTheSameRunSentTwiceIsOneEntry() throws {
        let inbox = temporaryInbox()
        try store(watchRun("a", track: "[]"), in: inbox, age: 2)
        let name = try store(watchRun("a", track: "[1]"), in: inbox, age: 1)
        XCTAssertEqual(inbox.entries(), [name])
        guard case .delivery(let back) = inbox.read(name) else { return XCTFail("unreadable") }
        XCTAssertEqual(back.payload["track"] as? String, "[1]")
    }

    func testAnIdThatLooksLikeAPathStaysInTheInbox() throws {
        let inbox = temporaryInbox()
        let name = try store(watchRun("../../escape"), in: inbox, age: 0)
        XCTAssertFalse(name.contains("/"))
        XCTAssertEqual(inbox.entries(), [name])
    }

    func testRunsWithNoIdDoNotReplaceEachOther() throws {
        let inbox = temporaryInbox()
        let nameless = WatchDelivery(kind: .run, payload: ["track": "[]"])
        try store(nameless, in: inbox, age: 2)
        try store(nameless, in: inbox, age: 1)
        XCTAssertEqual(inbox.entries().count, 2)
    }

    func testFinisherTimesKeepTheNewestAndSetTheRestAsideWhileRunsAllStay() throws {
        let inbox = temporaryInbox()
        let extra = 2
        let total = WatchInbox.maxRaceResults + extra
        for i in 0..<total {
            try store(watchRun("run-\(i)"), in: inbox, age: 1_000)
            try store(finisherTime(event: "event-\(i)"), in: inbox, age: TimeInterval(500 - i))
        }
        let kinds = inbox.entries().compactMap { WatchInbox.kind(of: $0) }
        XCTAssertEqual(kinds.filter { $0 == .run }.count, total)
        XCTAssertEqual(kinds.filter { $0 == .raceResult }.count, WatchInbox.maxRaceResults)
        XCTAssertFalse(inbox.entries().contains(finisherTime(event: "event-0").entryName()))
        XCTAssertTrue(inbox.entries().contains(finisherTime(event: "event-\(total - 1)").entryName()))
        XCTAssertEqual(setAsideNames(inbox).count, extra)
    }

    func testWhatIsSetAsideIsKeptForAWhileAndInNumbersThatStop() throws {
        let inbox = temporaryInbox()
        for i in 0..<(WatchInbox.maxSetAside + 3) { inbox.setAside(contents: ["n": i]) }
        inbox.sweepSetAside()
        XCTAssertEqual(setAsideNames(inbox).count, WatchInbox.maxSetAside)
        inbox.sweepSetAside(now: Date(timeIntervalSinceNow: WatchInbox.setAsideKeptFor + 60))
        XCTAssertTrue(setAsideNames(inbox).isEmpty)
    }

    func testWhatAKilledWriteLeftIsSetAsideADayLaterAndThenSwept() throws {
        let inbox = temporaryInbox()
        let bridge = WatchIngestBridge()
        bridge.inbox = inbox
        let name = try store(watchRun("a"), in: inbox, age: 3 * WatchInbox.strayAge)
        let strays = [".dat.nosync1": 2 * WatchInbox.strayAge, ".dat.nosync2": 60]
        for (stray, age) in strays {
            let url = inbox.directory.appendingPathComponent(stray)
            try Data("x".utf8).write(to: url)
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path
            )
        }
        bridge.tidyInbox()
        XCTAssertEqual(inbox.entries(), [name], "a waiting run is never a stray")
        XCTAssertEqual(setAsideNames(inbox).count, 1)
        XCTAssertTrue(setAsideNames(inbox)[0].hasSuffix(".dat.nosync1"))
        XCTAssertTrue(FileManager.default.fileExists(
            atPath: inbox.directory.appendingPathComponent(".dat.nosync2").path
        ), "it may still be being written")

        bridge.tidyInbox(now: Date(timeIntervalSinceNow: WatchInbox.setAsideKeptFor + 60))
        XCTAssertEqual(inbox.entries(), [name])
        XCTAssertFalse(setAsideNames(inbox).contains { $0.hasSuffix(".dat.nosync1") })
    }

    // MARK: - Hand-over to Dart

    /// Stands in for the real dispatch, which needs an engine to answer.
    /// Replies go through `answered` exactly as production's reply handler
    /// sends them; with `answers` off, Dart has yet to reply.
    private final class RecordingBridge: WatchIngestBridge {
        var dispatched: [(delivery: WatchDelivery, entry: String?)] = []
        var reply: (WatchDelivery) -> Any? = { _ in true }
        var answers = true

        override func dispatch(_ delivery: WatchDelivery, entry: String?) {
            dispatched.append((delivery, entry))
            if answers { answered(delivery, entry: entry, reply: reply(delivery)) }
        }

        var runIds: [String] {
            dispatched.compactMap { $0.delivery.payload["id"] as? String }
        }
    }

    /// A `FlutterBinaryMessenger` that answers nothing, so `attach` can build
    /// its channels without an engine.
    private final class SilentMessenger: NSObject, FlutterBinaryMessenger {
        func send(onChannel channel: String, message: Data?) {}

        func send(onChannel channel: String, message: Data?, binaryReply: FlutterBinaryReply?) {}

        func setMessageHandlerOnChannel(
            _ channel: String,
            binaryMessageHandler handler: FlutterBinaryMessageHandler?
        ) -> FlutterBinaryMessengerConnection {
            0
        }

        func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
    }

    /// Holds the bridge's main-queue work until the test runs it. Runner.app
    /// hosts this suite and boots Flutter on the main thread while it runs, so
    /// a wait on the real queue measures the simulator, not the bridge.
    private final class HeldMainQueue {
        private var held: [() -> Void] = []

        func add(_ work: @escaping () -> Void) { held.append(work) }

        func drain() {
            while !held.isEmpty { held.removeFirst()() }
        }
    }

    private func recordingBridge(_ inbox: WatchInbox, ready: Bool = true) -> RecordingBridge {
        let bridge = RecordingBridge()
        bridge.inbox = inbox
        if ready {
            bridge.attach(binaryMessenger: SilentMessenger())
            bridge.markDartReady()
            bridge.markRaceReady()
        }
        return bridge
    }

    private func watchFile(_ contents: Data) throws -> URL {
        let url = temporaryDirectory().appendingPathComponent("track.json")
        try contents.write(to: url)
        return url
    }

    func testARunThatArrivesBeforeDartOutlivesTheApp() throws {
        // The watch has been told the transfer succeeded and deletes its copy,
        // so a run held only in memory went with the process.
        let inbox = temporaryInbox()
        let track = #"[{"lat":51.5,"lng":-0.12}]"#
        recordingBridge(inbox, ready: false)
            .receiveRun(fileAt: try watchFile(Data(track.utf8)), metadata: fullMetadata)
        XCTAssertEqual(inbox.entries().count, 1)

        let relaunched = recordingBridge(inbox)
        XCTAssertEqual(relaunched.runIds, ["run-7"])
        XCTAssertEqual(relaunched.dispatched.first?.delivery.payload["track"] as? String, track)
        XCTAssertTrue(inbox.entries().isEmpty, "Dart said it has the run")
    }

    func testAFinisherTimeThatArrivesBeforeDartOutlivesTheApp() {
        let inbox = temporaryInbox()
        recordingBridge(inbox, ready: false).receiveUserInfo(raceResult())
        XCTAssertEqual(inbox.entries().count, 1)

        let relaunched = recordingBridge(inbox)
        XCTAssertEqual(relaunched.dispatched.map { $0.delivery.kind }, [.raceResult])
        XCTAssertTrue(inbox.entries().isEmpty)
    }

    func testAFinisherTimeWaitsForItsOwnHandler() {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox, ready: false)
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.markDartReady()
        bridge.receiveUserInfo(raceResult())
        XCTAssertTrue(bridge.dispatched.isEmpty)
        bridge.markRaceReady()
        XCTAssertEqual(bridge.dispatched.count, 1)
    }

    func testEntriesGoOldestFirst() throws {
        let inbox = temporaryInbox()
        try store(watchRun("c"), in: inbox, age: 1)
        try store(watchRun("a"), in: inbox, age: 3)
        try store(watchRun("b"), in: inbox, age: 2)
        XCTAssertEqual(recordingBridge(inbox).runIds, ["a", "b", "c"])
    }

    func testARefusedRunStaysAndHoldsUpNoOther() throws {
        // A refusal is a failed disk write in Dart, not a verdict on the run,
        // so it is tried again on each contact and never given up.
        let inbox = temporaryInbox()
        let refused = try store(watchRun("a"), in: inbox, age: 2)
        try store(watchRun("b"), in: inbox, age: 1)
        let bridge = recordingBridge(inbox, ready: false)
        bridge.reply = { $0.payload["id"] as? String != "a" }
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.markDartReady()
        XCTAssertEqual(bridge.runIds, ["a", "b"])
        XCTAssertEqual(inbox.entries(), [refused])
        for _ in 0..<30 { bridge.flushPending() }
        XCTAssertEqual(bridge.runIds.count, 32)
        XCTAssertEqual(inbox.entries(), [refused])
    }

    func testAnEntryNothingCanReadIsSetAsideAndHoldsUpNoOther() throws {
        let inbox = temporaryInbox()
        try store(watchRun("good"), in: inbox, age: 0)
        try Data("not a property list".utf8)
            .write(to: inbox.directory.appendingPathComponent("run-bad.plist"))
        XCTAssertEqual(recordingBridge(inbox).runIds, ["good"])
        XCTAssertTrue(inbox.entries().isEmpty)
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testATimeDartCanNeverReadIsSetAside() {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        bridge.reply = { _ in WatchIngestBridge.unreadableReply }
        bridge.receiveUserInfo(raceResult())
        XCTAssertTrue(inbox.entries().isEmpty)
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testAFinisherTimeMissingAFieldIsSetAsideAndOtherUserInfoIsIgnored() {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        var broken = raceResult()
        broken.removeValue(forKey: "race_result_run_id")
        bridge.receiveUserInfo(broken)
        bridge.receiveUserInfo(["something_else": 1])
        XCTAssertTrue(bridge.dispatched.isEmpty)
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testAFileWithNoMetadataIsSetAside() throws {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        bridge.receiveRun(fileAt: try watchFile(Data("[]".utf8)), metadata: nil)
        XCTAssertTrue(bridge.dispatched.isEmpty)
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testARunWhoseTrackIsNotTextKeepsTheRunAndTheFile() throws {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        var metadata = fullMetadata
        metadata["track_complete"] = true
        bridge.receiveRun(fileAt: try watchFile(Data([0xFF, 0xFE, 0xFF])), metadata: metadata)
        let payload = bridge.dispatched.first?.delivery.payload
        XCTAssertEqual(payload?["track"] as? String, "[]")
        XCTAssertNil(payload?["track_complete"])
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testAnEntryWithDartIsNotSentTwiceUntilANewEngine() throws {
        let inbox = temporaryInbox()
        try store(watchRun("a"), in: inbox, age: 0)
        let bridge = recordingBridge(inbox, ready: false)
        bridge.answers = false
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.markDartReady()
        bridge.flushPending()
        XCTAssertEqual(bridge.runIds, ["a"])
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.markDartReady()
        XCTAssertEqual(bridge.runIds, ["a", "a"], "the first engine will never answer")
    }

    func testARunSentAgainWhileDartHasTheFirstIsNotDeletedByThatAnswer() {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        bridge.answers = false
        bridge.accept(watchRun("a", track: "[]"))
        bridge.accept(watchRun("a", track: "[1]"))
        XCTAssertEqual(bridge.dispatched.count, 1)
        let first = bridge.dispatched[0]
        bridge.answered(first.delivery, entry: first.entry, reply: true)
        XCTAssertEqual(bridge.dispatched.last?.delivery.payload["track"] as? String, "[1]")
        XCTAssertEqual(inbox.entries().count, 1)
        let second = bridge.dispatched[1]
        bridge.answered(second.delivery, entry: second.entry, reply: true)
        XCTAssertTrue(inbox.entries().isEmpty)
    }

    func testARunThatCannotBeWrittenIsHeldAndWrittenLater() throws {
        let bridge = recordingBridge(try brokenInbox(), ready: false)
        bridge.reply = { _ in nil }
        bridge.accept(watchRun("a"))
        XCTAssertEqual(bridge.held.compactMap { $0.payload["id"] as? String }, ["a"])

        let inbox = temporaryInbox()
        bridge.inbox = inbox
        bridge.flushPending()
        XCTAssertTrue(bridge.held.isEmpty)
        XCTAssertEqual(inbox.entries(), [watchRun("a").entryName()])
    }

    func testARunThatCannotBeWrittenStillGoesToDart() throws {
        let bridge = recordingBridge(try brokenInbox())
        bridge.accept(watchRun("a"))
        XCTAssertEqual(bridge.runIds, ["a"])
        XCTAssertTrue(bridge.held.isEmpty)
    }

    func testActivationCompletingHandsOverWhatWaits() throws {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        try store(watchRun("a"), in: inbox, age: 0)
        bridge.session(WCSession.default, activationDidCompleteWith: .notActivated, error: nil)
        XCTAssertTrue(bridge.dispatched.isEmpty)
        bridge.session(WCSession.default, activationDidCompleteWith: .activated, error: nil)
        XCTAssertEqual(bridge.runIds, ["a"])
    }

    // MARK: - An account deletion

    private func call(_ bridge: WatchIngestBridge, _ method: String, _ arguments: Any? = nil) -> Any? {
        var answer: Any?
        bridge.handleIngestCall(FlutterMethodCall(methodName: method, arguments: arguments)) {
            answer = $0
        }
        return answer
    }

    func testDartIsToldWhenEachFileStartedAndWhichAreSetAside() throws {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox, ready: false)
        XCTAssertEqual((call(bridge, "inbox") as? [[String: Any]])?.count, 0)

        bridge.receiveRun(fileAt: try watchFile(Data("[]".utf8)), metadata: fullMetadata)
        bridge.receiveRun(fileAt: try watchFile(Data([0xFF, 0xFE, 0xFF])), metadata: nil)
        var broken = raceResult()
        broken.removeValue(forKey: "race_result_run_id")
        broken["race_result_started_at"] = "2026-05-22T18:03:00Z"
        bridge.receiveUserInfo(broken)
        // What a kill half way through a write can leave.
        try Data("x".utf8).write(to: inbox.directory.appendingPathComponent(".dat.nosync1"))

        let items = try XCTUnwrap(call(bridge, "inbox") as? [[String: Any]])
        XCTAssertEqual(items.count, 4)
        let waiting = items.filter { $0["set_aside"] as? Bool == false }
        XCTAssertEqual(waiting.compactMap { $0["started_at"] as? String }, ["2026-09-20T06:30:00Z"])
        let aside = items.filter { $0["set_aside"] as? Bool == true }
        XCTAssertEqual(aside.compactMap { $0["started_at"] as? String }, ["2026-05-22T18:03:00Z"])
        XCTAssertTrue(items.allSatisfy { $0["arrived_at"] is String })
    }

    func testATrackThatIsNotTextIsSetAsideWithWhenItsRunStarted() throws {
        let inbox = temporaryInbox()
        let bridge = recordingBridge(inbox)
        bridge.receiveRun(fileAt: try watchFile(Data([0xFF, 0xFE, 0xFF])), metadata: fullMetadata)
        XCTAssertEqual(
            try inbox.inventory().compactMap { $0["started_at"] as? String },
            ["2026-09-20T06:30:00Z"]
        )
    }

    func testErasingTakesTheNamedFilesFromBothFoldersAndNoOther() throws {
        let inbox = temporaryInbox()
        let kept = try store(watchRun("kept"), in: inbox, age: 2)
        let gone = try store(watchRun("gone"), in: inbox, age: 1)
        inbox.setAside(contents: ["n": 1])
        let bridge = recordingBridge(inbox, ready: false)
        let names = [gone, try XCTUnwrap(setAsideNames(inbox).first)]
        XCTAssertNil(call(bridge, "eraseInbox", names))
        XCTAssertEqual(inbox.entries(), [kept])
        XCTAssertTrue(setAsideNames(inbox).isEmpty)
        XCTAssertNil(call(bridge, "eraseInbox", names), "already gone is done")
    }

    func testErasingNeverLeavesTheInbox() throws {
        let inbox = temporaryInbox()
        try store(watchRun("a"), in: inbox, age: 0)
        inbox.setAside(contents: ["n": 1])
        let bridge = recordingBridge(inbox, ready: false)
        for name in ["", ".", "..", "set_aside", "../watch_inbox"] {
            XCTAssertTrue(call(bridge, "eraseInbox", [name]) is FlutterError, name)
        }
        XCTAssertEqual(inbox.entries().count, 1)
        XCTAssertEqual(setAsideNames(inbox).count, 1)
    }

    func testAnInboxThatCannotBeListedIsAnErrorNotAnEmptyOne() throws {
        let bridge = recordingBridge(try brokenInbox(), ready: false)
        XCTAssertTrue(call(bridge, "inbox") is FlutterError)
    }

    // MARK: - Waiting for Dart

    func testAttachingAnEngineDoesNotDispatchBeforeDartIsReady() throws {
        // A dispatch that lands before Dart installs its handler is answered
        // "not implemented" by a channel nobody listens on. That reply used to
        // read as success, and the run was gone.
        let inbox = temporaryInbox()
        try store(watchRun("a"), in: inbox, age: 0)
        let bridge = recordingBridge(inbox, ready: false)
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.flushPending()
        XCTAssertTrue(bridge.dispatched.isEmpty)
        XCTAssertEqual(inbox.entries().count, 1)
    }

    func testAnEngineReplacedBeforeTheHandOverKeepsTheRun() throws {
        let inbox = temporaryInbox()
        let name = try store(watchRun("a"), in: inbox, age: 0)
        let bridge = WatchIngestBridge()
        bridge.inbox = inbox
        let main = HeldMainQueue()
        bridge.runOnMain = main.add
        bridge.attach(binaryMessenger: SilentMessenger())
        bridge.markDartReady()
        // A fresh engine runs a fresh isolate, with no handler yet.
        bridge.attach(binaryMessenger: SilentMessenger())
        main.drain()
        XCTAssertEqual(inbox.entries(), [name])
    }

    // MARK: - The hand-off reply

    func testOnlyALiteralTrueReleasesTheRun() {
        XCTAssertTrue(WatchIngestBridge.isHandOff(true))
        XCTAssertTrue(WatchIngestBridge.isHandOff(NSNumber(value: true)))
        for reply in [
            false, nil, "true", FlutterMethodNotImplemented,
            FlutterError(code: "x", message: nil, details: nil),
        ] as [Any?] {
            XCTAssertEqual(WatchIngestBridge.outcome(of: reply), .kept)
        }
        XCTAssertEqual(WatchIngestBridge.outcome(of: "unreadable"), .unreadable)
    }

    // MARK: - Serialisation

    func testRunsArrivingTogetherAreAllKept() {
        let bridge = WatchIngestBridge()
        bridge.inbox = temporaryInbox()
        let runs = 100
        DispatchQueue.concurrentPerform(iterations: runs) { i in
            bridge.accept(self.watchRun("run-\(i)"))
        }
        XCTAssertEqual(bridge.inbox.entries().count, runs)
        XCTAssertTrue(bridge.held.isEmpty)
    }
}
