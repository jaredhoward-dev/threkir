import Foundation

/// The park course the paired iPhone sent for live timing on this wrist
/// (#1446), and the UserDefaults slot it waits in until a run.
///
/// The phone sends it over `WCSession.transferUserInfo(_:)` under its own key,
/// `park_course`, apart from the armed route's five keys: the route is the
/// line the runner follows (`ArmedRoute`), this is what the server times them
/// by — the course's two lines, its length and its checkpoints, read off the
/// `global_segments` and `park_courses` rows — and the course line the
/// missed-checkpoint warning follows the runner along (#1438). The box rule
/// itself reads no polyline; the line is optional, because a phone built
/// before it (decisions § 2652) sends none, and then the armed route stands
/// in for it (`line(from:)`).
///
/// Wire shape, every number a plist number:
///
/// ```
/// park_course: {
///   course_id: String, course_name: String, course_distance_m: Double,
///   start_gate_lat, start_gate_lng, start_gate_bearing_deg, start_gate_half_width_m,
///   end_gate_lat, end_gate_lng, end_gate_bearing_deg, end_gate_half_width_m,
///   checkpoint_lat: [Double], checkpoint_lng: [Double]   // parallel, at most 50
///   line_lat: [Double], line_lng: [Double]   // optional, parallel, 2...200
/// }
/// ```
///
/// An empty dictionary is the phone saying "no course": it clears the wrist.
struct ParkCourse: Codable, Equatable {
    let id: String
    let name: String
    let distanceMetres: Double
    let startGate: Gate
    let endGate: Gate
    let checkpointLatitudes: [Double]
    let checkpointLongitudes: [Double]
    /// The course line from the push, thinned by the phone; nil from a phone
    /// that sends none (and from a course stored before it existed).
    var lineLatitudes: [Double]? = nil
    var lineLongitudes: [Double]? = nil

    static let payloadKey = "park_course"

    /// `park_courses.checkpoints` holds at most 50.
    static let maxCheckpoints = 50

    /// Course line points a push may carry: the phone thins the segment
    /// polyline to this, as it does the Wear OS `/park_courses` line. Must
    /// match `WatchIngestBridge.maxParkCourseLinePoints` and
    /// `kMaxAppleWatchParkCourseLinePoints`.
    static let maxLinePoints = 200

    var checkpoints: [CourseBox.Point] {
        zip(checkpointLatitudes, checkpointLongitudes).map { CourseBox.Point(lat: $0, lng: $1) }
    }

    /// A fresh timer for one run, or nil when the course cannot be box-timed.
    /// `line` is the course line the missed-checkpoint warning follows the
    /// runner along (#1438); empty, only the finish-box entry can warn.
    /// `activityType` is the recording's `runs.activity_type` token, which
    /// the physics check reads (a ride is held to its own ceiling).
    func makeTimer(line: [CourseBox.Point] = [], activityType: String? = nil) -> CourseBoxTimer? {
        CourseBoxTimer(startGate: startGate, endGate: endGate, distanceM: distanceMetres,
                       checkpoints: checkpoints, line: line, activityType: activityType)
    }

    /// The course line: the push's own when it carried one (decisions
    /// § 2652), so a route picked on the wrist since can never hide it.
    /// From an older phone, which sends none, the armed route stands in: the
    /// phone arms the course line itself as the route just before the course
    /// (`armParkCourse`), under the segment's name and length. A route armed
    /// since (a wrist pick does not clear the course) is some other line, so
    /// only a route with this course's name and length is taken; anything
    /// else gives none.
    func line(from route: ArmedRoute?) -> [CourseBox.Point] {
        if let lat = lineLatitudes, let lng = lineLongitudes {
            return zip(lat, lng).map { CourseBox.Point(lat: $0, lng: $1) }
        }
        guard let route, route.name == name, abs(route.distanceMetres - distanceMetres) < 0.5 else { return [] }
        return zip(route.latitudes, route.longitudes).map { CourseBox.Point(lat: $0, lng: $1) }
    }

    enum Push: Equatable {
        case course(ParkCourse)
        /// The phone cleared the course, or sent one this build refuses.
        /// Either way the course the wrist held has been replaced, so a run
        /// must not be timed against it.
        case clear
    }

    /// What a `WCSession` payload says about the course, or nil when it says
    /// nothing (the key is absent: every other push on this session).
    static func push(in payload: [String: Any]) -> Push? {
        guard let raw = payload[payloadKey] else { return nil }
        guard let dict = raw as? [String: Any], !dict.isEmpty, let course = decode(dict) else {
            return .clear
        }
        return .course(course)
    }

    /// Fail-closed: any field this side would have to guess about refuses the
    /// whole course. A course with one line, a missing checkpoint or a wrong
    /// length would time the runner by a rule the server does not use, and
    /// tell them "Finished!" for a run that gets no time.
    static func decode(_ dict: [String: Any]) -> ParkCourse? {
        guard let id = dict["course_id"] as? String, !id.isEmpty,
              let name = dict["course_name"] as? String,
              let distance = number(dict["course_distance_m"]), distance.isFinite, distance > 0,
              let start = gate(dict, "start_gate"),
              let end = gate(dict, "end_gate"),
              let cpLat = numbers(dict["checkpoint_lat"]),
              let cpLng = numbers(dict["checkpoint_lng"]),
              cpLat.count == cpLng.count, cpLat.count <= maxCheckpoints
        else { return nil }
        for (lat, lng) in zip(cpLat, cpLng) {
            guard lat.isFinite, lng.isFinite, abs(lat) <= 90, abs(lng) <= 180 else { return nil }
        }
        // The line is optional (an older phone sends none), but one that is
        // there is read as strictly as the rest: half a line, one point or an
        // off-globe point refuses the course rather than following a guess.
        var lineLat: [Double]? = nil
        var lineLng: [Double]? = nil
        if dict["line_lat"] != nil || dict["line_lng"] != nil {
            guard let lat = numbers(dict["line_lat"]),
                  let lng = numbers(dict["line_lng"]),
                  lat.count == lng.count, lat.count >= 2, lat.count <= maxLinePoints
            else { return nil }
            for (a, b) in zip(lat, lng) {
                guard a.isFinite, b.isFinite, abs(a) <= 90, abs(b) <= 180 else { return nil }
            }
            lineLat = lat
            lineLng = lng
        }
        return ParkCourse(id: id, name: name, distanceMetres: distance, startGate: start, endGate: end,
                          checkpointLatitudes: cpLat, checkpointLongitudes: cpLng,
                          lineLatitudes: lineLat, lineLongitudes: lineLng)
    }

    private static func gate(_ dict: [String: Any], _ prefix: String) -> Gate? {
        guard let lat = number(dict["\(prefix)_lat"]),
              let lng = number(dict["\(prefix)_lng"]),
              let bearing = number(dict["\(prefix)_bearing_deg"]),
              let halfWidth = number(dict["\(prefix)_half_width_m"])
        else { return nil }
        let gate = Gate(lat: lat, lng: lng, bearingDeg: bearing, halfWidthM: halfWidth)
        return gate.isUsable && halfWidth > 0 ? gate : nil
    }

    /// A plist number: the phone's doubles arrive as `Double`, a whole-metre
    /// half-width may arrive as an integer.
    private static func number(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        return nil
    }

    private static func numbers(_ value: Any?) -> [Double]? {
        guard let raw = value as? [Any] else { return nil }
        var out: [Double] = []
        out.reserveCapacity(raw.count)
        for v in raw {
            guard let d = number(v) else { return nil }
            out.append(d)
        }
        return out
    }
}

/// The course's home between a phone push and the run that follows it.
enum ParkCourseStore {
    private static let key = "park_course_v1"

    static func load(defaults: UserDefaults = .standard) -> ParkCourse? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(ParkCourse.self, from: data)
    }

    static func apply(_ push: ParkCourse.Push, defaults: UserDefaults = .standard) {
        switch push {
        case .course(let course):
            guard let data = try? JSONEncoder().encode(course) else { return }
            defaults.set(data, forKey: key)
        case .clear:
            defaults.removeObject(forKey: key)
        }
    }
}

/// What the running screen shows for the course: nothing until the runner
/// leaves the start box, "Timing started" while a lap is timed, and
/// "Finished!" once one counts, with the FASTEST lap's time — the one the
/// course board keeps — kept on screen from then on, so a loop's next lap
/// opening at the same instant never hides it ("Finished! Best 21:42" once
/// there is more than one lap). Each lap still buzzes as it finishes. A lap
/// the board would refuse (the physics check, decisions § 2616) says "This
/// won't count as a course time. Your run is still saved." instead, the
/// phone's words, and stays until a faster lap that stands replaces it.
enum CourseTimingDisplay: Equatable {
    case timing
    case finished(seconds: Double, laps: Int)
    /// Timing, with the last checkpoint passed: "Checkpoint 2 of 6" (#1438).
    case checkpoint(number: Int, count: Int)
    /// Timing, with a checkpoint got past unpassed, until it is passed or the
    /// lap starts over: "Missed checkpoint 3. Go back to it, or this run
    /// won't count."
    case missed(number: Int)
    /// A lap entered the finish box, but the fastest one fails the physics
    /// check, so the run gets no course time.
    case refused(laps: Int)

    /// Whether a lap has counted: then nothing replaces the finish.
    var isFinished: Bool {
        if case .finished = self { return true }
        return false
    }

    /// Whether a lap has finished, counted or refused: then only another lap
    /// finishing replaces the line.
    var isLapDone: Bool {
        switch self {
        case .finished, .refused: return true
        case .timing, .checkpoint, .missed: return false
        }
    }

    /// The display after `events`, from `current`.
    static func next(_ current: CourseTimingDisplay?, after events: [CourseTimingEvent]) -> CourseTimingDisplay? {
        var display = current
        for event in events {
            switch event {
            case .started:
                if display?.isLapDone == true { continue }
                display = .timing
            case let .checkpoint(number, count):
                if display?.isLapDone == true { continue }
                display = .checkpoint(number: number, count: count)
            case let .missedCheckpoint(number, _):
                if display?.isLapDone == true { continue }
                display = .missed(number: number)
            case let .finished(startMs, endMs):
                let lap = (endMs - startMs) / 1000
                switch display {
                case let .finished(best, laps)?:
                    display = .finished(seconds: min(best, lap), laps: laps + 1)
                case let .refused(laps)?:
                    // The timer says a lap finished only while the fastest
                    // stands, so after a refusal this one is that lap.
                    display = .finished(seconds: lap, laps: laps + 1)
                default:
                    display = .finished(seconds: lap, laps: 1)
                }
            case .refused:
                switch display {
                case let .finished(_, laps)?, let .refused(laps)?:
                    display = .refused(laps: laps + 1)
                default:
                    display = .refused(laps: 1)
                }
            }
        }
        return display
    }

    /// `display` with the timer's current missed checkpoint: a warning still
    /// on screen after the lap started over (back into the start box and
    /// out again) gives way to "Timing started".
    static func reconcile(_ display: CourseTimingDisplay?, missed: Int?) -> CourseTimingDisplay? {
        if case .missed? = display, missed == nil { return .timing }
        return display
    }

    /// The buzz for `events`: one per feed, the finish outranking a start,
    /// and no start buzz once a lap has finished (a loop's next lap opens on
    /// the finish itself).
    static func haptic(for events: [CourseTimingEvent], before current: CourseTimingDisplay?) -> CourseTimingHaptic? {
        if events.contains(where: { $0.finishSeconds != nil }) { return .finished }
        if events.contains(where: { if case .refused = $0 { return true } else { return false } }) {
            return .refused
        }
        if current?.isLapDone == true { return nil }
        if events.contains(where: { if case .missedCheckpoint = $0 { return true } else { return false } }) {
            return .missedCheckpoint
        }
        if events.contains(where: { if case .checkpoint = $0 { return true } else { return false } }) {
            return .checkpoint
        }
        if events.contains(where: { if case .started = $0 { return true } else { return false } }) {
            return current == nil ? .started : nil
        }
        return nil
    }

    /// The words the running screen says, for the complication (#1438):
    /// the same localization keys as `CourseTimingView`, so the face reads
    /// what the screen and the phone say. A run stopped mid-course is not
    /// live, so the complication never needs "Course not finished".
    var glanceLine: String {
        switch self {
        case .timing:
            return String(localized: "Timing started")
        case let .finished(seconds, laps):
            let clock = CourseTimingDisplay.clock(seconds: seconds)
            return laps > 1 ? String(localized: "Finished! Best \(clock)") : String(localized: "Finished! \(clock)")
        case let .checkpoint(number, count):
            return String(localized: "Checkpoint \(number) of \(count)")
        case let .missed(number):
            return String(localized: "Missed checkpoint \(number). Go back to it, or this run won't count.")
        case .refused:
            return String(localized: "This won't count as a course time. Your run is still saved.")
        }
    }

    /// A course time as the board reads it: whole seconds, rounded to the
    /// nearest, `8:42:11` from an hour and `21:42` under one — the rule of
    /// the web's `formatDuration`, the phone's `formatEffortTime` and Wear's
    /// `formatCourseTime`, so the wrist never reads a second short of them.
    static func clock(seconds: Double) -> String {
        let total = seconds.isFinite ? Int(max(0, seconds).rounded()) : 0
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

enum CourseTimingHaptic: Equatable {
    case started
    case finished
    case checkpoint
    case missedCheckpoint
    /// A lap the board would refuse: the warning buzz, never the finish's.
    case refused
}
