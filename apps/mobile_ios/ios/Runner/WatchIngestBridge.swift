import Flutter
import Foundation
import UIKit
import WatchConnectivity

/// One thing the watch sent that Dart has still to take.
struct WatchDelivery {
    /// The raw value is the Dart method that takes it and the prefix of its
    /// inbox file name.
    enum Kind: String {
        case run
        case raceResult
    }

    let kind: Kind
    let payload: [String: Any]

    private static let nameCharacters = CharacterSet.alphanumerics
        .union(CharacterSet(charactersIn: "-"))

    /// Named by what it is about, so the same run, or the same race's time,
    /// sent twice is one entry. One that does not say gets a name of its own.
    func entryName() -> String {
        let identity: [Any?]
        switch kind {
        case .run:
            identity = [payload["id"]]
        case .raceResult:
            identity = [
                payload["race_result_event_id"],
                payload["race_result_instance_start"],
            ]
        }
        let parts = identity.compactMap { $0 as? String }.filter { !$0.isEmpty }
        var key = UUID().uuidString
        if parts.count == identity.count,
           let encoded = parts.joined(separator: "_")
               .addingPercentEncoding(withAllowedCharacters: Self.nameCharacters),
           encoded.utf8.count <= 200 {
            key = encoded
        }
        return "\(kind.rawValue)-\(key).plist"
    }
}

/// What the watch sent and Dart has not confirmed, one file each.
///
/// In Application Support, which the system never clears, out of backups
/// because a run's trace is personal location data, and with a protection
/// class that lets a background launch write while the phone is locked. Each
/// entry is one atomic write, so a kill leaves a whole entry or none.
///
/// A waiting run is never dropped to make room: it is the only copy, and there
/// is one per finished run. Finisher times keep the newest `maxRaceResults`.
/// What cannot be read goes to `set_aside`, which keeps the newest
/// `maxSetAside` for `setAsideKeptFor`.
struct WatchInbox {
    enum Reading {
        case delivery(WatchDelivery)
        /// The bytes will never make an entry.
        case unreadable
        /// The file could not be read now, or is gone.
        case unavailable
    }

    /// Matches `PendingRaceResultStore.maxEntries` on the watch and
    /// `kPendingRaceResultsMax` in `race_controller.dart`.
    static let maxRaceResults = 20
    static let maxSetAside = 20
    static let setAsideKeptFor: TimeInterval = 30 * 24 * 60 * 60
    static let strayAge: TimeInterval = 24 * 60 * 60

    let directory: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("watch_inbox", isDirectory: true)
    }

    var setAsideDirectory: URL {
        directory.appendingPathComponent("set_aside", isDirectory: true)
    }

    static func kind(of name: String) -> WatchDelivery.Kind? {
        guard name.hasSuffix(".plist"), let dash = name.firstIndex(of: "-") else { return nil }
        return WatchDelivery.Kind(rawValue: String(name[..<dash]))
    }

    /// Whether the delivery is now on disk.
    func store(_ delivery: WatchDelivery, as name: String) -> Bool {
        do {
            try write(delivery.payload, to: directory, as: name)
        } catch {
            Self.log("could not store a \(delivery.kind.rawValue)", error)
            return false
        }
        if delivery.kind == .raceResult {
            let times = entries().filter { Self.kind(of: $0) == .raceResult }
            for name in times.dropLast(Self.maxRaceResults) { setAside(name) }
        }
        return true
    }

    /// Every waiting entry, oldest first.
    func entries() -> [String] {
        Self.files(in: directory).map(\.lastPathComponent).filter { Self.kind(of: $0) != nil }
    }

    func read(_ name: String) -> Reading {
        guard let kind = Self.kind(of: name) else { return .unreadable }
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else {
            return .unavailable
        }
        guard let object = try? PropertyListSerialization.propertyList(
                  from: data, options: [], format: nil
              ),
              let payload = object as? [String: Any], !payload.isEmpty
        else { return .unreadable }
        return .delivery(WatchDelivery(kind: kind, payload: payload))
    }

    func remove(_ name: String) {
        do {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        } catch {
            // It is handed over again, and lands on the same run.
            Self.log("could not remove a delivered entry", error)
        }
    }

    func setAside(_ name: String) {
        setAside(fileAt: directory.appendingPathComponent(name))
    }

    /// Move a file nothing here can use out of the way, without deleting it.
    func setAside(fileAt url: URL) {
        let fm = FileManager.default
        let target = setAsideDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        do {
            try Self.prepare(setAsideDirectory)
            try fm.moveItem(at: url, to: target)
            Self.log("set aside an entry that could not be used")
        } catch {
            Self.log("could not set an entry aside", error)
            return
        }
        // Its age counts from now, and WCSession's file carries its own class.
        try? fm.setAttributes([
            .modificationDate: Date(),
            .protectionKey: FileProtectionType.completeUntilFirstUserAuthentication,
        ], ofItemAtPath: target.path)
    }

    /// Whether it is now on disk.
    @discardableResult
    func setAside(contents: [String: Any]) -> Bool {
        do {
            try write(contents, to: setAsideDirectory, as: "\(UUID().uuidString).plist")
            Self.log("set aside a payload that could not be used")
            return true
        } catch {
            Self.log("could not set a payload aside", error)
            return false
        }
    }

    /// Every file here, for Dart to say which an account deletion takes. Dart
    /// knows who had the phone when; this knows when each run started.
    ///
    /// Throws when something cannot be listed or read now, so the deletion is
    /// tried again rather than counted as done. A file that is no entry, such
    /// as what a kill leaves of a write, counts as set aside.
    func inventory() throws -> [[String: Any]] {
        var items: [[String: Any]] = []
        for url in try Self.contents(of: directory) {
            let setAside = Self.kind(of: url.lastPathComponent) == nil
            if let item = try describe(url, setAside: setAside) { items.append(item) }
        }
        for url in try Self.contents(of: setAsideDirectory) {
            if let item = try describe(url, setAside: true) { items.append(item) }
        }
        return items
    }

    private func describe(_ url: URL, setAside: Bool) throws -> [String: Any]? {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        let object = try? PropertyListSerialization.propertyList(
            from: data, options: [], format: nil
        )
        var item: [String: Any] = [
            "name": url.lastPathComponent,
            "set_aside": setAside,
            "arrived_at": ISO8601DateFormatter().string(from: Self.modified(url)),
        ]
        if let payload = object as? [String: Any],
           let startedAt = payload["started_at"] ?? payload["race_result_started_at"] {
            item["started_at"] = startedAt
        }
        return item
    }

    /// Delete a file `inventory` named. One already gone is no failure.
    func erase(_ name: String) throws {
        guard !name.isEmpty, name != ".", name != "..", name != setAsideDirectory.lastPathComponent,
              !name.contains("/")
        else { throw CocoaError(.fileNoSuchFile) }
        for folder in [directory, setAsideDirectory] {
            do {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            } catch CocoaError.fileNoSuchFile {
                continue
            }
        }
    }

    /// The files in a folder, throwing where `files(in:)` answers none.
    private static func contents(of folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(
            at: folder,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]
        ).filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory != true }
    }

    /// Set aside what is no entry, such as what a kill leaves of a write. Only
    /// once it is `strayAge` old, so never a file being written.
    func setAsideStrays(now: Date = Date()) {
        for url in (try? Self.contents(of: directory)) ?? []
        where Self.kind(of: url.lastPathComponent) == nil
            && now.timeIntervalSince(Self.modified(url)) > Self.strayAge {
            setAside(fileAt: url)
        }
    }

    func sweepSetAside(now: Date = Date()) {
        let files = Self.files(in: setAsideDirectory)
        let newest = Set(files.suffix(Self.maxSetAside))
        for url in files {
            let age = now.timeIntervalSince(Self.modified(url))
            if newest.contains(url), age < Self.setAsideKeptFor { continue }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func write(_ contents: [String: Any], to directory: URL, as name: String) throws {
        let data = try PropertyListSerialization.data(
            fromPropertyList: contents, format: .binary, options: 0
        )
        try Self.prepare(directory)
        try data.write(
            to: directory.appendingPathComponent(name),
            options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }

    private static func prepare(_ directory: URL) throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
        )
        var target = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    private static func files(in directory: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let dated: [(url: URL, date: Date)] = urls.map { ($0, modified($0)) }
        let sorted = dated.sorted { a, b in
            a.date == b.date
                ? a.url.lastPathComponent < b.url.lastPathComponent
                : a.date < b.date
        }
        return sorted.map { $0.url }
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?
            .contentModificationDate ?? .distantPast
    }

    /// The error's domain and code only: its text carries the file's path, and
    /// with it the run's id.
    private static func log(_ message: String, _ error: Error? = nil) {
        let cause = (error as NSError?).map { " (\($0.domain) \($0.code))" } ?? ""
        NSLog("%@", "WatchInbox: \(message)\(cause)")
    }
}

/// Receives finished runs from the paired Apple Watch via
/// `WCSession.transferFile(_:metadata:)` and forwards them to Dart via
/// the `run_app/watch_ingest` method channel, and carries the opposite
/// direction — a route the runner picked on the phone, pushed to the watch
/// over `run_app/watch_route`, and the runner's unit + audio-cue preferences
/// over `run_app/watch_prefs`.
///
/// Both directions live here because `WCSession.delegate` is a single slot:
/// a second class claiming its own session would take this one's delegate
/// away and silently stop run ingest.
///
/// The singleton is installed in `AppDelegate` at launch (so the
/// delegate is live before the Flutter engine exists) and the method
/// channel is attached as soon as the engine spins up.
///
/// WCSession tells the watch a transfer succeeded, and deletes its own file,
/// once the delegate method returns, and the watch then deletes its copy. So
/// every run and finisher time is written to `WatchInbox` before that return,
/// handed to Dart from there, and deleted only when Dart answers `true`.
/// Whatever is left goes again at the next `ready` and the next watch contact
/// (decisions § 3771). Dart writes a run to its on-disk `WatchIngestQueue`
/// before it answers, signed in or not, online or not, and owns every upload
/// retry from there (decisions § 1801).
@objc class WatchIngestBridge: NSObject, WCSessionDelegate {
    @objc static let shared = WatchIngestBridge()

    /// Positions one route push may carry. Must match `ArmedRoute.maxPoints`
    /// in `apps/watch_ios/WatchApp/ArmedRoute.swift` and
    /// `kMaxAppleWatchRoutePoints` in `apple_watch_route_bridge.dart` — the
    /// watch drops an over-cap payload whole, so a phone that queued one
    /// would burn a durable transfer on a route that can never land.
    static let maxRoutePoints = 512

    /// Routes one picker-list push may offer, and positions one of them may
    /// carry. Must match `SavedRoutes.maxRoutes` / `SavedRoutes.maxPointsPerRoute`
    /// in `apps/watch_ios/WatchApp/ArmedRoute.swift` and
    /// `kMaxAppleWatchSavedRoutes` / `kMaxAppleWatchSavedRoutePoints` in
    /// `apple_watch_route_bridge.dart`. `scripts/check_shared_constants.mjs`
    /// reads all three rails, so these are not a transcription of the watch's
    /// numbers — they are held against them.
    ///
    /// A quarter of `maxRoutePoints` per route because twelve ride in one
    /// 65,536-byte user-info payload where an armed route rides alone.
    static let maxSavedRoutes = 12
    static let maxSavedRoutePoints = 128

    /// Checkpoints one park course push may carry. Must match
    /// `ParkCourse.maxCheckpoints` on the watch and
    /// `kMaxAppleWatchParkCourseCheckpoints` in `apple_watch_route_bridge.dart`;
    /// `park_courses.checkpoints` holds at most 50.
    static let maxParkCourseCheckpoints = 50

    /// Course line points one park course push may carry (`line_lat` /
    /// `line_lng`). Must match `ParkCourse.maxLinePoints` on the watch and
    /// `kMaxAppleWatchParkCourseLinePoints` in `apple_watch_route_bridge.dart`.
    static let maxParkCourseLinePoints = 200

    /// The state below and the inbox's files are touched from the WCSession
    /// delegate queue, the main queue and the channels' reply callbacks. Inbox
    /// writes and deletes happen inside it, so an entry sent again while the
    /// first is with Dart is never deleted by the first one's answer.
    private let state = DispatchQueue(label: "com.threkir.watch-ingest.state")
    private var _methodChannel: FlutterMethodChannel?
    /// Dart has installed its handler on this engine. Before that a dispatch
    /// is answered "not implemented" by a channel nobody listens on.
    private var _dartReady = false
    private var _raceReady = false
    /// Entries Dart has been given and has not answered for.
    private var _inFlight: Set<String> = []
    /// Of those, the ones the watch sent again meanwhile.
    private var _rewritten: Set<String> = []
    /// What could not be written to the inbox (a full disk, a phone not
    /// unlocked since it started). Written on the next flush.
    private var _held: [WatchDelivery] = []

    /// Where deliveries wait for Dart. A test hands in its own directory.
    var inbox = WatchInbox(directory: WatchInbox.defaultDirectory)

    private var routeChannel: FlutterMethodChannel?
    private var _raceChannel: FlutterMethodChannel?

    private var raceChannel: FlutterMethodChannel? {
        state.sync { _raceChannel }
    }
    private var prefsChannel: FlutterMethodChannel?

    /// The hop to the main queue that channel calls need. A test supplies its
    /// own, because the host app can hold the real main queue for longer than
    /// any bound worth waiting for.
    var runOnMain: (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }

    /// The channel a delivery goes down, but only once Dart can answer on it.
    private func readyChannel(for kind: WatchDelivery.Kind) -> FlutterMethodChannel? {
        state.sync { () -> FlutterMethodChannel? in
            switch kind {
            case .run: return _dartReady ? _methodChannel : nil
            case .raceResult: return _raceReady ? _raceChannel : nil
            }
        }
    }

    var held: [WatchDelivery] { state.sync { _held } }

    /// At launch and each time the app comes to the foreground.
    func tidyInbox(now: Date = Date()) {
        state.sync {
            inbox.setAsideStrays(now: now)
            inbox.sweepSetAside(now: now)
        }
    }

    func activate() {
        tidyInbox()
        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil
        ) { [weak self] _ in self?.tidyInbox() }
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @objc func attach(binaryMessenger: FlutterBinaryMessenger) {
        let ingest = FlutterMethodChannel(
            name: "run_app/watch_ingest",
            binaryMessenger: binaryMessenger
        )
        ingest.setMethodCallHandler { call, result in
            self.handleIngestCall(call, result: result)
        }
        let routes = FlutterMethodChannel(
            name: "run_app/watch_route",
            binaryMessenger: binaryMessenger
        )
        // Strong capture: `shared` is a permanent singleton, so there is no
        // cycle to break — and a weak self going nil would leave the Dart
        // future unanswered forever instead of failing.
        routes.setMethodCallHandler { call, result in
            self.handleRouteCall(call, result: result)
        }
        routeChannel = routes
        // One channel, both directions: Dart invokes `push` on it and this
        // class invokes `racePing` / `raceResult` back down it.
        let race = FlutterMethodChannel(
            name: "run_app/watch_race",
            binaryMessenger: binaryMessenger
        )
        race.setMethodCallHandler { call, result in
            self.handleRaceCall(call, result: result)
        }
        let prefs = FlutterMethodChannel(
            name: "run_app/watch_prefs",
            binaryMessenger: binaryMessenger
        )
        prefs.setMethodCallHandler { call, result in
            self.handlePrefsCall(call, result: result)
        }
        prefsChannel = prefs
        state.sync {
            _methodChannel = ingest
            // A new engine runs a new isolate, which has not installed its
            // handlers yet; `ready` from Dart is what starts the hand-over. An
            // engine that is gone never answers for what it was given.
            _dartReady = false
            _raceReady = false
            _raceChannel = race
            _inFlight.removeAll()
            _rewritten.removeAll()
        }
    }

    func handleIngestCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        do {
            switch call.method {
            case "ready":
                markDartReady()
                result(nil)
            case "inbox":
                // Inside `state`, so no write is half done while it is listed.
                result(try state.sync { try inbox.inventory() })
            case "eraseInbox":
                let names = call.arguments as? [String] ?? []
                try state.sync { for name in names { try inbox.erase(name) } }
                result(nil)
            default:
                result(FlutterMethodNotImplemented)
            }
        } catch {
            result(FlutterError(
                code: "inbox_unavailable",
                message: "The watch inbox could not be read or cleared",
                details: nil
            ))
        }
    }

    /// Dart's `ready`: its handler is installed, so what waits can go.
    func markDartReady() {
        state.sync { _dartReady = true }
        flushPending()
    }

    /// The same for finisher times, whose handler Dart installs separately.
    func markRaceReady() {
        state.sync { _raceReady = true }
        flushPending()
    }

    // MARK: - Live race relay (phone <-> watch)

    /// Arm / Go / End, phone to wrist. `transferUserInfo` for the reason the
    /// route push uses it and with one more at stake: the Arm lands while the
    /// watch is on a charger in another room, and nothing on the watch times a
    /// live race out, so an End that is merely *sent* leaves `RACE LIVE` on the
    /// wrist forever (decisions § 1712).
    private func handleRaceCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "ready":
            markRaceReady()
            result(nil)
        case "push":
            guard let args = call.arguments as? [String: Any],
                  let payload = Self.raceUserInfo(from: args) else {
                result(FlutterError(
                    code: "bad_race",
                    message: "Race payload rejected",
                    details: nil
                ))
                return
            }
            guard Self.canPushRoute() else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            WCSession.default.transferUserInfo(payload)
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Re-check the shape here as well as in Dart, for the reason
    /// `routeUserInfo` does: a payload that reaches `transferUserInfo` is
    /// queued durably and retried against a watch that will refuse it every
    /// time. `LiveRace.decode` is the other end of this list.
    static func raceUserInfo(from args: [String: Any]) -> [String: Any]? {
        guard let eventId = args["race_event_id"] as? String, !eventId.isEmpty,
              let instanceStart = args["race_instance_start"] as? String,
              !instanceStart.isEmpty,
              let status = args["race_status"] as? String,
              ["armed", "running", "finished", "cancelled"].contains(status)
        else { return nil }
        var payload: [String: Any] = [
            "race_event_id": eventId,
            "race_instance_start": instanceStart,
            "race_status": status,
        ]
        if let title = args["race_event_title"] as? String, !title.isEmpty {
            payload["race_event_title"] = title
        }
        return payload
    }

    /// One relayed fix, or nil when the message carries none this build will
    /// act on. Fail-closed like `routeUserInfo`: a half-read ping would put
    /// the runner somewhere they have not been on a map other people read.
    static func racePingPayload(from message: [String: Any]) -> [String: Any]? {
        guard let eventId = message["race_ping_event_id"] as? String, !eventId.isEmpty,
              let instanceStart = message["race_ping_instance_start"] as? String,
              !instanceStart.isEmpty,
              let latitude = message["race_ping_lat"] as? Double, latitude.isFinite,
              let longitude = message["race_ping_lng"] as? Double, longitude.isFinite
        else { return nil }
        var payload: [String: Any] = [
            "race_ping_event_id": eventId,
            "race_ping_instance_start": instanceStart,
            "race_ping_lat": latitude,
            "race_ping_lng": longitude,
        ]
        if let distance = message["race_ping_distance_m"] as? Double,
           distance.isFinite, distance >= 0 {
            payload["race_ping_distance_m"] = distance
        }
        if let elapsed = message["race_ping_elapsed_s"] as? Int, elapsed >= 0 {
            payload["race_ping_elapsed_s"] = elapsed
        }
        if let bpm = message["race_ping_bpm"] as? Int, bpm > 0 {
            payload["race_ping_bpm"] = bpm
        }
        return payload
    }

    /// One relayed finisher time, or nil when the transfer carries none.
    static func raceResultPayload(from userInfo: [String: Any]) -> [String: Any]? {
        guard let eventId = userInfo["race_result_event_id"] as? String, !eventId.isEmpty,
              let instanceStart = userInfo["race_result_instance_start"] as? String,
              !instanceStart.isEmpty,
              let runId = userInfo["race_result_run_id"] as? String, !runId.isEmpty,
              let duration = userInfo["race_result_duration_s"] as? Int, duration >= 0,
              let distance = userInfo["race_result_distance_m"] as? Double,
              distance.isFinite, distance >= 0
        else { return nil }
        var payload: [String: Any] = [
            "race_result_event_id": eventId,
            "race_result_instance_start": instanceStart,
            "race_result_run_id": runId,
            "race_result_duration_s": duration,
            "race_result_distance_m": distance,
        ]
        // Which account the time belongs to goes by when the run started. An
        // older watch app does not send it.
        if let startedAt = userInfo["race_result_started_at"] as? String {
            payload["race_result_started_at"] = startedAt
        }
        return payload
    }

    /// A ping the engine cannot take right now is DROPPED, never buffered.
    /// That is the whole trade the watch made when it sent this over
    /// `sendMessage` instead of the durable outbox: a position delivered an
    /// hour late is a lie about where the runner is, and buffering here would
    /// re-introduce exactly the stale dot the watch refused to queue.
    func dispatchRacePing(_ payload: [String: Any]) {
        runOnMain { [weak self] in
            self?.raceChannel?.invokeMethod("racePing", arguments: payload)
        }
    }

    // MARK: - Route push (phone -> watch)

    /// `transferUserInfo`, not `sendMessage`: the runner picks a route while
    /// the watch is on a charger in another room, so the push has to outlive
    /// an unreachable counterpart. WCSession queues user-info transfers
    /// across app launches and watch reboots and delivers them in order,
    /// waking the watch app in the background to hand them over.
    private func handleRouteCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "available":
            result(Self.canPushRoute())
        case "push":
            guard let args = call.arguments as? [String: Any],
                  let payload = Self.routeUserInfo(from: args) else {
                result(FlutterError(
                    code: "bad_route",
                    message: "Route payload rejected",
                    details: nil
                ))
                return
            }
            guard Self.canPushRoute() else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            WCSession.default.transferUserInfo(payload)
            result(nil)
        case "push_saved":
            guard let args = call.arguments as? [String: Any],
                  let payload = Self.savedRoutesUserInfo(from: args) else {
                result(FlutterError(
                    code: "bad_saved_routes",
                    message: "Saved-route list rejected",
                    details: nil
                ))
                return
            }
            guard Self.canPushRoute() else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            WCSession.default.transferUserInfo(payload)
            result(nil)
        case "push_park_course":
            guard let args = call.arguments as? [String: Any],
                  let payload = Self.parkCourseUserInfo(from: args) else {
                result(FlutterError(
                    code: "bad_park_course",
                    message: "Park course payload rejected",
                    details: nil
                ))
                return
            }
            guard deliverParkCourse(payload) else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            result(nil)
        case "push_workout":
            guard let args = call.arguments as? [String: Any],
                  let payload = Self.workoutUserInfo(from: args) else {
                result(FlutterError(
                    code: "bad_workout",
                    message: "Workout payload rejected",
                    details: nil
                ))
                return
            }
            guard Self.canPushRoute() else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            WCSession.default.transferUserInfo(payload)
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Today's planned workout, phone to wrist (`watch_workout_push.dart`).
    ///
    /// Forwarded as the JSON TEXT the Dart side built, under one key, so the
    /// watch's `PushedWorkout.decode` parses the same bytes Wear OS's
    /// `parseWorkoutPush` does and `fixtures/watch_workout_payload.json` holds
    /// both. Only the envelope is checked here — an object with the version
    /// the watch decodes — for the `routeUserInfo` reason: a payload that
    /// reaches `transferUserInfo` is retried durably against a watch that
    /// would refuse it every time. The step rules are the watch's.
    static let workoutPayloadVersion = 1

    static func workoutUserInfo(from args: [String: Any]) -> [String: Any]? {
        guard let json = args["workout_json"] as? String,
              let data = json.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              (object["v"] as? NSNumber)?.intValue == workoutPayloadVersion
        else { return nil }
        return ["todays_workout": json]
    }

    // MARK: - Preference push (phone -> watch)

    /// `updateApplicationContext`, not `transferUserInfo`: the distance unit
    /// and the audio-cue switch are latest-value STATE, not events. The
    /// context is a single slot the phone overwrites, so a runner flipping a
    /// switch six times costs one delivery, and WCSession hands the watch
    /// whatever was last written the moment the two are next in contact —
    /// including on the watch's own cold launch, via
    /// `receivedApplicationContext`. A queue would replay every intermediate
    /// value and a `sendMessage` would have dropped them all, which is how a
    /// runner ended up unable to silence the wrist from anywhere.
    private func handlePrefsCall(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "available":
            result(Self.canPushRoute())
        case "push":
            guard let args = call.arguments as? [String: Any],
                  let context = Self.prefsContext(from: args) else {
                result(FlutterError(
                    code: "bad_prefs",
                    message: "Preference payload rejected",
                    details: nil
                ))
                return
            }
            guard Self.canPushRoute() else {
                result(FlutterError(
                    code: "watch_unavailable",
                    message: "No paired Apple Watch running the app",
                    details: nil
                ))
                return
            }
            do {
                try WCSession.default.updateApplicationContext(context)
                result(nil)
            } catch {
                result(FlutterError(
                    code: "push_failed",
                    message: error.localizedDescription,
                    details: nil
                ))
            }
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Re-check the shape here as well as on the watch, for the same reason
    /// `routeUserInfo` does — and one stronger. The application context is
    /// RETAINED by the system and re-offered on every contact, so a value the
    /// watch's fail-closed decode refuses is refused on every contact for as
    /// long as it stands, against a runner who was told their preference
    /// applied.
    ///
    /// The unit and the cue switch are required and refuse the whole push.
    /// The other five are optional and refused ONE AT A TIME: the watch
    /// applies each key independently and reads an absent one as "keep what
    /// you have", so a rogue activity must not cost the runner their cue
    /// switch.
    static func prefsContext(from args: [String: Any]) -> [String: Any]? {
        guard let unit = args["preferred_unit"] as? String,
              unit == "km" || unit == "mi",
              let audioCues = args["audio_cues"] as? Bool
        else { return nil }
        var context: [String: Any] = ["preferred_unit": unit, "audio_cues": audioCues]
        if let activity = args["default_activity_type"] as? String,
           ["run", "walk", "hike", "cycle"].contains(activity) {
            context["default_activity_type"] = activity
        }
        if let privacy = args["privacy_default"] as? String,
           ["public", "followers", "private"].contains(privacy) {
            context["privacy_default"] = privacy
        }
        if let zones = args["hr_zone_cutoffs"] as? [Int], isZoneLadder(zones) {
            context["hr_zone_cutoffs"] = zones
        }
        if let verbosity = args["voice_feedback_verbosity"] as? String,
           ["full", "minimal"].contains(verbosity) {
            context["voice_feedback_verbosity"] = verbosity
        }
        if let stepCues = args["voice_cue_workout_steps"] as? Bool {
            context["voice_cue_workout_steps"] = stepCues
        }
        return context
    }

    /// Empty (the runner has no zones), or five strictly-ascending bounds in
    /// 40...240 — the watch's `HeartRateZones.decode` gate.
    static func isZoneLadder(_ zones: [Int]) -> Bool {
        if zones.isEmpty { return true }
        guard zones.count == 5, zones.allSatisfy({ (40...240).contains($0) }) else { return false }
        return zip(zones, zones.dropFirst()).allSatisfy { $0 < $1 }
    }

    private static func canPushRoute() -> Bool {
        guard WCSession.isSupported() else { return false }
        let session = WCSession.default
        return session.activationState == .activated
            && session.isPaired
            && session.isWatchAppInstalled
    }

    /// Re-check the shape here as well as on the watch. A malformed payload
    /// that reaches `transferUserInfo` is queued durably and retried by the
    /// system forever against a watch that will reject it every time; the
    /// runner sees a success they never got.
    static func routeUserInfo(from args: [String: Any]) -> [String: Any]? {
        guard let id = args["route_id"] as? String, !id.isEmpty,
              let name = args["route_name"] as? String,
              let distance = args["route_distance_m"] as? Double,
              distance.isFinite, distance >= 0,
              let latitudes = args["route_lat"] as? [Double],
              let longitudes = args["route_lng"] as? [Double],
              latitudes.count == longitudes.count,
              latitudes.count >= 2, latitudes.count <= maxRoutePoints
        else { return nil }
        return [
            "route_id": id,
            "route_name": name,
            "route_distance_m": distance,
            "route_lat": latitudes,
            "route_lng": longitudes,
        ]
    }

    /// Repack the park course the wrist times live (#1446) for
    /// `transferUserInfo`, under its own `park_course` key beside the armed
    /// route's five (`ParkCourse.decode` in `apps/watch_ios`).
    ///
    /// Every field is checked here as well as on the watch, for the
    /// `routeUserInfo` reason: a payload that reaches `transferUserInfo` is
    /// retried durably against a watch that would refuse it every time, and
    /// a refused course CLEARS the one the wrist held. The keys are written
    /// out literally rather than built from a prefix, so claim (7c) of
    /// `scripts/check_watch_ios_source.mjs` can read them.
    ///
    /// An EMPTY dictionary is a value: it is how arming a plain route, or
    /// signing out, clears the course. So the only rejection of an empty
    /// payload is a missing `park_course`.
    static func parkCourseUserInfo(from args: [String: Any]) -> [String: Any]? {
        guard let course = args["park_course"] as? [String: Any] else { return nil }
        if course.isEmpty { return ["park_course": [String: Any]()] }
        guard let id = course["course_id"] as? String, !id.isEmpty,
              let name = course["course_name"] as? String,
              let distance = course["course_distance_m"] as? Double,
              let startLat = course["start_gate_lat"] as? Double,
              let startLng = course["start_gate_lng"] as? Double,
              let startBearing = course["start_gate_bearing_deg"] as? Double,
              let startHalfWidth = course["start_gate_half_width_m"] as? Double,
              let endLat = course["end_gate_lat"] as? Double,
              let endLng = course["end_gate_lng"] as? Double,
              let endBearing = course["end_gate_bearing_deg"] as? Double,
              let endHalfWidth = course["end_gate_half_width_m"] as? Double,
              let checkpointLat = course["checkpoint_lat"] as? [Double],
              let checkpointLng = course["checkpoint_lng"] as? [Double],
              checkpointLat.count == checkpointLng.count,
              checkpointLat.count <= maxParkCourseCheckpoints,
              let lineLat = course["line_lat"] as? [Double],
              let lineLng = course["line_lng"] as? [Double],
              lineLat.count == lineLng.count,
              lineLat.count >= 2, lineLat.count <= maxParkCourseLinePoints
        else { return nil }
        let numbers = [distance, startLat, startLng, startBearing, startHalfWidth,
                       endLat, endLng, endBearing, endHalfWidth] + checkpointLat + checkpointLng
            + lineLat + lineLng
        guard numbers.allSatisfy(\.isFinite),
              distance > 0, startHalfWidth > 0, endHalfWidth > 0,
              abs(startLat) < 90, abs(endLat) < 90,
              abs(startLng) <= 180, abs(endLng) <= 180,
              checkpointLat.allSatisfy({ abs($0) <= 90 }),
              checkpointLng.allSatisfy({ abs($0) <= 180 }),
              lineLat.allSatisfy({ abs($0) <= 90 }),
              lineLng.allSatisfy({ abs($0) <= 180 })
        else { return nil }
        return [
            "park_course": [
                "course_id": id,
                "course_name": name,
                "course_distance_m": distance,
                "start_gate_lat": startLat,
                "start_gate_lng": startLng,
                "start_gate_bearing_deg": startBearing,
                "start_gate_half_width_m": startHalfWidth,
                "end_gate_lat": endLat,
                "end_gate_lng": endLng,
                "end_gate_bearing_deg": endBearing,
                "end_gate_half_width_m": endHalfWidth,
                "checkpoint_lat": checkpointLat,
                "checkpoint_lng": checkpointLng,
                "line_lat": lineLat,
                "line_lng": lineLng,
            ] as [String: Any],
        ]
    }

    // MARK: - Park course clear held for a watch that is not there

    /// A sign-out's course clear that found no watch to take it (unpaired, or
    /// the watch app deleted). Persisted, so it outlives the phone app too.
    static let pendingParkCourseClearKey = "watch_park_course_clear_pending"

    /// Where the pending clear is kept. A test hands in its own suite.
    var parkCourseDefaults: UserDefaults = .standard

    var parkCourseClearPending: Bool {
        get { parkCourseDefaults.bool(forKey: Self.pendingParkCourseClearKey) }
        set { parkCourseDefaults.set(newValue, forKey: Self.pendingParkCourseClearKey) }
    }

    /// Whether WCSession can take a transfer for the watch app now. Its own
    /// method so a test can answer it without a live session.
    func canDeliverParkCourse() -> Bool { Self.canPushRoute() }

    func transferParkCourse(_ payload: [String: Any]) {
        WCSession.default.transferUserInfo(payload)
    }

    /// Hand a checked `park_course` payload to the watch, or hold it. Returns
    /// false only for a course arm with no watch to take it, which the caller
    /// is told about.
    ///
    /// A CLEAR with no watch is held as `parkCourseClearPending` and sent the
    /// next time the session can deliver (`flushPendingParkCourseClear`, on
    /// activation and on every watch-state change). Refusing it, as this did,
    /// left the departing runner's course on a watch that came back later
    /// (decisions § 2716). Not `updateApplicationContext`: it fails in the
    /// same unpaired / app-missing states (`WCError.deviceNotPaired`,
    /// `.watchAppNotInstalled`), its one slot holds the preference context a
    /// prefs push overwrites whole, and it is unordered against the arms,
    /// which ride `transferUserInfo`, so a stale clear could land after a
    /// newer arm. Held here, the clear joins the same in-order queue.
    ///
    /// Anything delivered supersedes a held clear: it states the course the
    /// wrist should hold now.
    func deliverParkCourse(_ payload: [String: Any]) -> Bool {
        let isClear = (payload["park_course"] as? [String: Any])?.isEmpty == true
        guard canDeliverParkCourse() else {
            if isClear { parkCourseClearPending = true }
            return isClear
        }
        transferParkCourse(payload)
        parkCourseClearPending = false
        return true
    }

    /// Send a held clear once the session can deliver it.
    func flushPendingParkCourseClear() {
        guard parkCourseClearPending, canDeliverParkCourse() else { return }
        transferParkCourse(["park_course": [String: Any]()])
        parkCourseClearPending = false
    }

    /// Repack the wrist picker's starred list for `transferUserInfo`.
    ///
    /// Every element goes through `routeUserInfo(from:)` — the SAME validator
    /// a single armed push takes — so the list can never carry a dictionary
    /// `ArmedRoute.decode` would refuse, and picking one on the wrist is a
    /// store write rather than a second decode with a second set of rules.
    /// It is also why there is no second key list here to drift from that one.
    ///
    /// An element that fails, or that overruns `maxSavedRoutePoints`, is
    /// dropped and the rest of the list stands. Deliberately weaker than the
    /// single push's drop-the-whole-thing rule, whose reason does not reach
    /// here: there a rejection would leave a PARTLY decoded polyline and
    /// measure the runner against a line their route does not have, where each
    /// element of a list is whole or absent on its own. What is preserved is
    /// that nothing reaches the picker the watch could not follow — arming it
    /// would fail at the start of the run instead.
    ///
    /// An EMPTY array is a value rather than an absence: it is what lands when
    /// the runner unstars their last route, and it must empty the picker. So
    /// the only rejection of the whole payload is a missing `saved_routes`.
    static func savedRoutesUserInfo(from args: [String: Any]) -> [String: Any]? {
        guard let raw = args["saved_routes"] as? [[String: Any]] else { return nil }
        var routes: [[String: Any]] = []
        routes.reserveCapacity(min(raw.count, maxSavedRoutes))
        for element in raw {
            guard let route = routeUserInfo(from: element) else { continue }
            guard let latitudes = route["route_lat"] as? [Double],
                  latitudes.count <= maxSavedRoutePoints
            else { continue }
            routes.append(route)
            if routes.count == maxSavedRoutes { break }
        }
        return ["saved_routes": routes]
    }

    // MARK: - WCSessionDelegate

    func session(
        _ session: WCSession,
        activationDidCompleteWith activationState: WCSessionActivationState,
        error: Error?
    ) {
        guard activationState == .activated else { return }
        flushPending()
        flushPendingParkCourseClear()
    }

    /// Pairing or the watch app's install state changed: a held course clear
    /// may now have a watch to go to.
    func sessionWatchStateDidChange(_ session: WCSession) {
        flushPendingParkCourseClear()
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        guard let payload = Self.racePingPayload(from: message) else { return }
        dispatchRacePing(payload)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        receiveUserInfo(userInfo)
    }

    func sessionDidBecomeInactive(_ session: WCSession) {}

    func sessionDidDeactivate(_ session: WCSession) {
        // Required by the protocol on iOS; reactivate so the session
        // keeps working if the user switches paired watches.
        WCSession.default.activate()
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        // WCSession deletes the file when this returns.
        receiveRun(fileAt: file.fileURL, metadata: file.metadata)
    }

    /// The opposite trade to a ping: a finisher's official time is the one
    /// value in the feature nobody can re-derive, so it waits in the inbox.
    func receiveUserInfo(_ userInfo: [String: Any]) {
        if let payload = Self.raceResultPayload(from: userInfo) {
            accept(WatchDelivery(kind: .raceResult, payload: payload))
        } else if userInfo.keys.contains(where: { $0.hasPrefix("race_result_") }) {
            inbox.setAside(contents: userInfo)
        }
    }

    /// The file is the raw JSON array of track points the watch wrote. It is
    /// forwarded as a string and decoded in Dart.
    func receiveRun(fileAt url: URL, metadata: [String: Any]?) {
        guard var fields = metadata, !fields.isEmpty else {
            inbox.setAside(fileAt: url)
            return
        }
        let data = try? Data(contentsOf: url)
        let track: String
        if let data, let text = String(data: data, encoding: .utf8) {
            track = text
        } else {
            // With the run's own fields where they fit: when it started is what
            // says whose it is if an account is deleted.
            var whole = fields
            whole["track_data"] = data
            if data == nil || !inbox.setAside(contents: whole) { inbox.setAside(fileAt: url) }
            // The run still counts without its map, but not as a whole trace.
            fields.removeValue(forKey: "track_complete")
            track = "[]"
        }
        accept(WatchDelivery(
            kind: .run,
            payload: Self.ingestPayload(metadata: fields, track: track)
        ))
    }

    static func ingestPayload(metadata: [String: Any], track: String) -> [String: Any] {
        var payload: [String: Any] = [:]
        // Required metadata fields — match what watch_ios writes in
        // `ContentView.syncRun()`.
        for key in ["id", "started_at", "source", "activity_type", "last_modified_at"] {
            if let v = metadata[key] { payload[key] = v }
        }
        if let v = metadata["event_id"] { payload["event_id"] = v }
        if let v = metadata["duration_s"] { payload["duration_s"] = v }
        if let v = metadata["distance_m"] { payload["distance_m"] = v }
        if let v = metadata["avg_bpm"] { payload["avg_bpm"] = v }
        if let v = metadata["hr_coverage"] { payload["hr_coverage"] = v }
        if let v = metadata["steps"] { payload["steps"] = v }
        if let v = metadata["laps"] { payload["laps"] = v }
        if let v = metadata["is_public"] { payload["is_public"] = v }
        // The saved route the run followed. Dart links the run to it only when
        // it is a route this phone put on the watch (`runFromWatchPayload`).
        if let v = metadata["route_id"] { payload["route_id"] = v }
        if let v = metadata["distance_estimator"] { payload["distance_estimator"] = v }
        if let v = metadata["distance_step_filled_m"] { payload["distance_step_filled_m"] = v }
        if let v = metadata["distance_step_over_chord_m"] { payload["distance_step_over_chord_m"] = v }
        if let v = metadata["distance_segments"] { payload["distance_segments"] = v }
        if let v = metadata["track_complete"] { payload["track_complete"] = v }
        // The planned-vs-actual trail of a run started from a pushed workout.
        // `plan_workout_id` is what the database matcher links the workout by
        // (decisions § 2079); the other two are the review the run detail
        // renders. Forwarded verbatim; `runFromWatchPayload` validates them.
        if let v = metadata["plan_workout_id"] { payload["plan_workout_id"] = v }
        if let v = metadata["plan_workout_date"] { payload["plan_workout_date"] = v }
        if let v = metadata["workout_step_results"] { payload["workout_step_results"] = v }
        if let v = metadata["workout_adherence"] { payload["workout_adherence"] = v }
        payload["track"] = track
        return payload
    }

    /// On disk before this returns, then on its way to Dart if Dart is up.
    func accept(_ delivery: WatchDelivery) {
        if !keep(delivery) { hold(delivery) }
        flushPending()
    }

    private func keep(_ delivery: WatchDelivery) -> Bool {
        let name = delivery.entryName()
        return state.sync { () -> Bool in
            guard inbox.store(delivery, as: name) else { return false }
            if _inFlight.contains(name) { _rewritten.insert(name) }
            return true
        }
    }

    private func hold(_ delivery: WatchDelivery) {
        state.sync { _held.append(delivery) }
    }

    /// Hand Dart everything that waits, oldest first. Each entry is on its
    /// own: one that is refused or cannot be read holds up none of the others.
    func flushPending() {
        let fromMemory = state.sync { () -> [WatchDelivery] in
            let snapshot = _held
            _held.removeAll()
            return snapshot
        }
        for delivery in fromMemory where !keep(delivery) {
            dispatch(delivery, entry: nil)
        }
        for name in inbox.entries() {
            guard let kind = WatchInbox.kind(of: name), readyChannel(for: kind) != nil,
                  state.sync(execute: { _inFlight.insert(name).inserted })
            else { continue }
            switch inbox.read(name) {
            case .delivery(let delivery): dispatch(delivery, entry: name)
            case .unreadable: settle(name, as: .unreadable)
            case .unavailable: settle(name, as: .kept)
            }
        }
    }

    /// `entry` is the inbox file it came from, nil when only memory holds it.
    func dispatch(_ delivery: WatchDelivery, entry: String?) {
        runOnMain { [weak self] in
            guard let self else { return }
            guard let channel = self.readyChannel(for: delivery.kind) else {
                self.answered(delivery, entry: entry, reply: nil)
                return
            }
            channel.invokeMethod(
                delivery.kind.rawValue,
                arguments: delivery.payload
            ) { [weak self] reply in
                self?.answered(delivery, entry: entry, reply: reply)
            }
        }
    }

    func answered(_ delivery: WatchDelivery, entry: String?, reply: Any?) {
        let outcome = Self.outcome(of: reply)
        if let entry {
            settle(entry, as: outcome)
        } else if outcome == .unreadable {
            inbox.setAside(contents: delivery.payload)
        } else if outcome == .kept {
            hold(delivery)
        }
    }

    enum Outcome {
        case taken
        case unreadable
        case kept
    }

    /// Anything but the two answers Dart gives on purpose keeps the entry.
    static func outcome(of reply: Any?) -> Outcome {
        if isHandOff(reply) { return .taken }
        return (reply as? String) == unreadableReply ? .unreadable : .kept
    }

    /// Must match `kWatchPayloadUnreadable` in `apple_watch_race_bridge.dart`.
    static let unreadableReply = "unreadable"

    private func settle(_ name: String, as outcome: Outcome) {
        let sentAgain = state.sync { () -> Bool in
            _inFlight.remove(name)
            if _rewritten.remove(name) != nil { return true }
            switch outcome {
            case .taken: inbox.remove(name)
            case .unreadable: inbox.setAside(name)
            case .kept: break
            }
            return false
        }
        if sentAgain { flushPending() }
    }

    /// Whether Dart's reply means it now owns the run. Only a literal `true`
    /// does: `false` is Dart saying its disk write and its direct save both
    /// failed, and "not implemented" or an error is a Dart that never ran the
    /// handler. Every one of those used to be read as success except `false`,
    /// which is how a run reached a handler-less channel and vanished.
    ///
    /// There is no retry ceiling: a refusal says nothing about the payload, as
    /// the queue writes every one, decodable or not. The entry goes again on
    /// the next watch contact or `ready`, and nothing more often.
    static func isHandOff(_ reply: Any?) -> Bool {
        (reply as? Bool) == true
    }
}
