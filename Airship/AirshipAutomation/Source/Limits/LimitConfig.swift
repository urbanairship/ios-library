/* Copyright Airship and Contributors */

import Foundation

@_spi(AirshipInternal) import AirshipCore

/// Configures how the limit is evaluated against the ledger.
///
/// The limit always counts this schedule's own `execution` events, of every
/// ``LedgerExecutionResult`` (never `triggered`); it never changes the cap
/// itself (the schedule's `limit`), only what counts toward it.
///
/// The two cases are a hard split, not a flag with a doc caveat: with
/// ``selfOnly(exclude:)`` (or no `limit_config` at all), the tally is this
/// schedule's own events, full stop — nothing another schedule declares can
/// affect it, and there's no `source` field around to write a no-op
/// reference to another schedule with. Only ``shared(exclude:)`` additionally
/// counts events whose `schedule_id` matches any of this schedule's
/// `ledger_config.shared_ids`, or whose own `shared_ids` overlap them — not
/// just events from schedules that also declare one of those IDs themselves,
/// but any event carrying it in either field, including a named schedule's
/// own un-tagged history. Only then does ``ExclusionRule``'s `source` have
/// another schedule's events to actually subtract.
enum LimitConfig: Sendable, Equatable {

    /// Counts only this schedule's own events. `exclude` rules have no
    /// `source` field to misuse, since nothing else is in scope.
    case selfOnly(exclude: SelfExclusionSet?)

    /// Also counts events matching any of this schedule's `shared_ids`, in
    /// either field. `exclude` rules can reference other schedules, since
    /// they're actually in scope now.
    case shared(exclude: ExclusionSet?)

    /// A limit-config type this SDK version does not recognize. Falls back to
    /// counting only this schedule's own events — the same safe default as no
    /// config at all.
    case unknown
}

/// A set of exclusion rules combined with a boolean operator. An event is
/// excluded when it matches ANY rule in ``or`` (logical OR). Room is left to
/// add other combinators (e.g. `and`) later.
struct ExclusionSet: Sendable, Codable, Equatable {

    /// The rules OR'd together. An event is excluded when it matches any rule.
    var or: [ExclusionRule]

    enum CodingKeys: String, CodingKey {
        case or
    }

    init(or: [ExclusionRule]) {
        self.or = or
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.or = try container.decodeIfPresent([ExclusionRule].self, forKey: .or) ?? []
    }
}

/// A set of self-only exclusion rules, mirroring ``ExclusionSet``'s shape but
/// restricted to ``SelfExclusionRule``, used when `limit_config.type` is
/// `"self"`.
struct SelfExclusionSet: Sendable, Codable, Equatable {

    /// The rules OR'd together. An event is excluded when it matches any rule.
    var or: [SelfExclusionRule]

    enum CodingKeys: String, CodingKey {
        case or
    }

    init(or: [SelfExclusionRule]) {
        self.or = or
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.or = try container.decodeIfPresent([SelfExclusionRule].self, forKey: .or) ?? []
    }
}

/// Excludes recorded events from a schedule's limit tally when its
/// `limit_config.type` is `"shared"`. A rule subtracts events that both come
/// from ``source`` and satisfy ``match`` (every event from the source when
/// `match` is nil).
struct ExclusionRule: Sendable, Codable, Equatable {

    /// Which schedule's events this rule can subtract.
    var source: LedgerSource

    /// Which of that source's events to subtract. If nil, every event from the
    /// source is subtracted.
    var match: LedgerEventMatch?

    enum CodingKeys: String, CodingKey {
        case source
        case match
    }
}

/// Excludes recorded events from a schedule's own limit tally when its
/// `limit_config.type` is `"self"`. No `source` field: with no shared group
/// in scope, "this schedule's own events" is the only possible source, so a
/// rule is just what to subtract.
struct SelfExclusionRule: Sendable, Codable, Equatable {

    /// Which of this schedule's own events to subtract. If nil, every event
    /// is subtracted.
    var match: LedgerEventMatch?

    enum CodingKeys: String, CodingKey {
        case match
    }
}

/// Selects which schedule recorded the events a rule applies to, relative to
/// the evaluating schedule. Candidates are already scoped to the schedule's
/// ledger IDs (its schedule ID and shared ledger IDs); this picks among the
/// schedule IDs within that scope by matching each event's `schedule_id`.
enum LedgerSource: Sendable, Equatable {

    /// Events recorded under the evaluating schedule's own schedule ID.
    case ownSchedule

    /// Every schedule sharing the ledger except the evaluating one.
    case otherSchedules

    /// A specific schedule, named absolutely by its schedule ID.
    case schedule(String)

    /// Any schedule sharing the ledger, including the evaluating schedule.
    case any

    /// A source type this SDK version does not recognize. Matches nothing, so a
    /// rule carrying it subtracts no events (a safe no-op that errs toward
    /// showing less).
    case unknown
}

/// Matches recorded ledger events by their own properties, discriminated by
/// event `type` so each variant only exposes fields that exist on that event.
enum LedgerEventMatch: Sendable, Equatable {

    /// Matches `triggered` events.
    case triggered(TriggeredMatch)

    /// Matches `execution` events, optionally narrowed by result and cancel.
    case execution(ExecutionMatch)

    /// A match type this SDK version does not recognize. Matches nothing, so a
    /// rule carrying it subtracts no events (a safe no-op).
    case unknown

    /// Matches `triggered` events. Has no result to match on.
    struct TriggeredMatch: Sendable, Equatable {
        /// Match only events recorded within this time span (against the event
        /// timestamp). If nil, no time bound is applied.
        var timeBounds: AirshipTimeCriteria?

        /// Match only events recorded under a matching shared group. If nil,
        /// shared group is not filtered.
        var sharedGroup: SharedGroupMatch?

        /// Match only events recorded under a matching variant audience. If nil,
        /// variant audience is not filtered.
        var variantAudience: VariantAudienceMatch?

        /// Match only events whose `trigger_id` equals this. If nil, all
        /// trigger IDs match.
        var triggerID: String?
    }

    /// Matches `execution` events, optionally narrowed by result and cancel.
    struct ExecutionMatch: Sendable, Equatable {
        /// Match only events recorded within this time span (against the event
        /// timestamp). If nil, no time bound is applied.
        var timeBounds: AirshipTimeCriteria?

        /// Match only events recorded under a matching shared group. If nil,
        /// shared group is not filtered.
        var sharedGroup: SharedGroupMatch?

        /// Match only events recorded under a matching variant audience. If nil,
        /// variant audience is not filtered.
        var variantAudience: VariantAudienceMatch?

        /// Execution results to match. If nil, all results match. Result values
        /// this SDK version does not recognize are dropped, so a rule that
        /// lists only unrecognized results matches nothing (errs toward showing
        /// less).
        var results: [LedgerExecutionResult]?

        /// Match only events whose `cancel` flag equals this. If nil, both
        /// cancelled and non-cancelled executions match.
        var cancel: Bool?

        /// Match only events whose `trigger_id` equals this. If nil, all
        /// trigger IDs match.
        var triggerID: String?
    }
}

/// Matches events by the shared groups they were recorded under (their
/// `shared_ids`), relative to the evaluating schedule's current shared groups
/// or by an absolute ID.
///
/// Both sides can hold several IDs, so the relative cases are overlap tests: an
/// event matches ``current`` when it shares at least one group with the
/// evaluating schedule. Partial overlap counts as current — an event recorded
/// under `[experiment, promo]` is current for a schedule now in `[experiment]`
/// alone.
enum SharedGroupMatch: Sendable, Equatable {

    /// Events sharing at least one group with the evaluating schedule's current
    /// shared groups. If the schedule has none, matches events recorded with
    /// none.
    case current

    /// The complement of `current` — matches whatever that doesn't. When the
    /// schedule has current shared groups, that's every event sharing none of
    /// them, including events recorded with no shared group at all. When the
    /// schedule has no current shared groups, `current` already matches
    /// events recorded with none, so this matches none of them.
    case notCurrent

    /// Events recorded under a specific shared group, named absolutely. Matches
    /// when that ID is among the event's groups.
    case id(String)

    /// A shared-group match type this SDK version does not recognize. Matches
    /// nothing (a safe no-op).
    case unknown
}

/// Matches events by the variant audience they were recorded under (their
/// `variant_audience_id`), relative to the evaluating schedule's current
/// `variant_audience.id` or by an absolute ID.
///
/// Events recorded with no variant audience never match any case, `notCurrent`
/// included, so a rule cannot reach history from before the schedule joined an
/// experiment. This differs from ``SharedGroupMatch/notCurrent``.
enum VariantAudienceMatch: Sendable, Equatable {

    /// Events recorded under the evaluating schedule's current variant audience.
    /// Matches nothing if the schedule has no variant audience.
    case current

    /// Events recorded under a variant audience other than the evaluating
    /// schedule's current one. If the schedule has no variant audience, matches
    /// every event that was recorded under one.
    case notCurrent

    /// Events recorded under a specific variant audience, named absolutely.
    case id(String)

    /// A variant-audience match type this SDK version does not recognize.
    /// Matches nothing (a safe no-op).
    case unknown
}

// MARK: - Codable

extension LimitConfig: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case exclude
    }

    private enum RawType: String {
        case selfOnly = "self"
        case shared
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        switch RawType(rawValue: rawType) {
        case .selfOnly:
            self = .selfOnly(
                exclude: try container.decodeIfPresent(SelfExclusionSet.self, forKey: .exclude)
            )
        case .shared:
            self = .shared(
                exclude: try container.decodeIfPresent(ExclusionSet.self, forKey: .exclude)
            )
        case nil:
            self = .unknown
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .selfOnly(let exclude):
            try container.encode(RawType.selfOnly.rawValue, forKey: .type)
            try container.encodeIfPresent(exclude, forKey: .exclude)
        case .shared(let exclude):
            try container.encode(RawType.shared.rawValue, forKey: .type)
            try container.encodeIfPresent(exclude, forKey: .exclude)
        case .unknown:
            try container.encode("unknown", forKey: .type)
        }
    }
}

extension LedgerSource: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case scheduleID = "schedule_id"
    }

    private enum RawType: String {
        case ownSchedule = "own_schedule"
        case otherSchedules = "other_schedules"
        case schedule
        case any
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        switch RawType(rawValue: rawType) {
        case .ownSchedule: self = .ownSchedule
        case .otherSchedules: self = .otherSchedules
        case .schedule: self = .schedule(try container.decode(String.self, forKey: .scheduleID))
        case .any: self = .any
        case nil: self = .unknown
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .ownSchedule:
            try container.encode(RawType.ownSchedule.rawValue, forKey: .type)
        case .otherSchedules:
            try container.encode(RawType.otherSchedules.rawValue, forKey: .type)
        case .schedule(let id):
            try container.encode(RawType.schedule.rawValue, forKey: .type)
            try container.encode(id, forKey: .scheduleID)
        case .any:
            try container.encode(RawType.any.rawValue, forKey: .type)
        case .unknown:
            try container.encode("unknown", forKey: .type)
        }
    }
}

extension LedgerEventMatch: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case timeBounds = "time_bounds"
        case sharedGroup = "shared_group"
        case variantAudience = "variant_audience"
        case results
        case cancel
        case triggerID = "trigger_id"
    }

    private enum RawType: String {
        case triggered
        case execution
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        let timeBounds = try container.decodeIfPresent(AirshipTimeCriteria.self, forKey: .timeBounds)
        let sharedGroup = try container.decodeIfPresent(SharedGroupMatch.self, forKey: .sharedGroup)
        let variantAudience = try container.decodeIfPresent(VariantAudienceMatch.self, forKey: .variantAudience)
        let triggerID = try container.decodeIfPresent(String.self, forKey: .triggerID)

        switch RawType(rawValue: rawType) {
        case .triggered:
            self = .triggered(
                .init(
                    timeBounds: timeBounds,
                    sharedGroup: sharedGroup,
                    variantAudience: variantAudience,
                    triggerID: triggerID
                )
            )
        case .execution:
            // Decode results leniently: drop any result value this SDK version
            // does not recognize. A rule listing only unknown results ends up
            // with an empty set, matching nothing.
            let results = try container.decodeIfPresent([String].self, forKey: .results)
                .map { $0.map(LedgerExecutionResult.init(rawValue:)).filter { !$0.isUnknown } }
            self = .execution(
                .init(
                    timeBounds: timeBounds,
                    sharedGroup: sharedGroup,
                    variantAudience: variantAudience,
                    results: results,
                    cancel: try container.decodeIfPresent(Bool.self, forKey: .cancel),
                    triggerID: triggerID
                )
            )
        case nil:
            self = .unknown
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .triggered(let match):
            try container.encode(RawType.triggered.rawValue, forKey: .type)
            try container.encodeIfPresent(match.timeBounds, forKey: .timeBounds)
            try container.encodeIfPresent(match.sharedGroup, forKey: .sharedGroup)
            try container.encodeIfPresent(match.variantAudience, forKey: .variantAudience)
            try container.encodeIfPresent(match.triggerID, forKey: .triggerID)
        case .execution(let match):
            try container.encode(RawType.execution.rawValue, forKey: .type)
            try container.encodeIfPresent(match.timeBounds, forKey: .timeBounds)
            try container.encodeIfPresent(match.sharedGroup, forKey: .sharedGroup)
            try container.encodeIfPresent(match.variantAudience, forKey: .variantAudience)
            try container.encodeIfPresent(match.results?.map { $0.rawValue }, forKey: .results)
            try container.encodeIfPresent(match.cancel, forKey: .cancel)
            try container.encodeIfPresent(match.triggerID, forKey: .triggerID)
        case .unknown:
            try container.encode("unknown", forKey: .type)
        }
    }
}

extension SharedGroupMatch: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case sharedID = "shared_id"
    }

    private enum RawType: String {
        case current
        case notCurrent = "not_current"
        case id
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        switch RawType(rawValue: rawType) {
        case .current: self = .current
        case .notCurrent: self = .notCurrent
        case .id: self = .id(try container.decode(String.self, forKey: .sharedID))
        case nil: self = .unknown
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .current:
            try container.encode(RawType.current.rawValue, forKey: .type)
        case .notCurrent:
            try container.encode(RawType.notCurrent.rawValue, forKey: .type)
        case .id(let sharedID):
            try container.encode(RawType.id.rawValue, forKey: .type)
            try container.encode(sharedID, forKey: .sharedID)
        case .unknown:
            try container.encode("unknown", forKey: .type)
        }
    }
}

extension VariantAudienceMatch: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case variantAudienceID = "variant_audience_id"
    }

    private enum RawType: String {
        case current
        case notCurrent = "not_current"
        case id
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let rawType = try container.decode(String.self, forKey: .type)
        switch RawType(rawValue: rawType) {
        case .current: self = .current
        case .notCurrent: self = .notCurrent
        case .id: self = .id(try container.decode(String.self, forKey: .variantAudienceID))
        case nil: self = .unknown
        }
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .current:
            try container.encode(RawType.current.rawValue, forKey: .type)
        case .notCurrent:
            try container.encode(RawType.notCurrent.rawValue, forKey: .type)
        case .id(let variantAudienceID):
            try container.encode(RawType.id.rawValue, forKey: .type)
            try container.encode(variantAudienceID, forKey: .variantAudienceID)
        case .unknown:
            try container.encode("unknown", forKey: .type)
        }
    }
}

// MARK: - Matching

/// The evaluating schedule's identity for relative source/shared-group/
/// variant-audience matching.
struct LedgerLimitContext: Sendable, Equatable {
    /// The evaluating schedule's own ID.
    let scheduleID: String

    /// The evaluating schedule's current shared ledger IDs. Empty when it has
    /// no shared group.
    let currentSharedIDs: Set<String>

    /// The evaluating schedule's current `variant_audience.id`. Nil when it has
    /// no variant audience.
    let currentVariantAudienceID: String?
}

/// Common interface for a schedule's exclude rules, whichever `LimitConfig`
/// case they came from — `ExclusionSet` (`"shared"`) and `SelfExclusionSet`
/// (`"self"`) both subtract from the tally the same way.
protocol Excluder: Sendable {
    /// Whether `event` is removed from the tally: true when it matches ANY rule.
    func excludes(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool
}

extension ExclusionSet: Excluder {
    func excludes(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool {
        return self.or.contains { $0.matches(event, context: context, now: now) }
    }
}

extension SelfExclusionSet: Excluder {
    func excludes(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool {
        return self.or.contains { $0.matches(event, context: context, now: now) }
    }
}

extension ExclusionRule {
    /// Whether this rule subtracts `event`: the event comes from ``source`` and
    /// (if present) satisfies ``match``.
    func matches(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool {
        guard self.source.matches(event, context: context) else { return false }
        guard let match else { return true }
        return match.matches(event, context: context, now: now)
    }
}

extension SelfExclusionRule {
    /// Whether this rule subtracts `event`. No `source` to check — with no
    /// shared group in scope, every candidate event is already this
    /// schedule's own.
    func matches(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool {
        guard let match else { return true }
        return match.matches(event, context: context, now: now)
    }
}

extension LedgerSource {
    func matches(_ event: LedgerEvent, context: LedgerLimitContext) -> Bool {
        switch self {
        case .ownSchedule: return event.scheduleID == context.scheduleID
        case .otherSchedules: return event.scheduleID != context.scheduleID
        case .schedule(let id): return event.scheduleID == id
        case .any: return true
        case .unknown: return false
        }
    }
}

extension LedgerEventMatch {
    func matches(_ event: LedgerEvent, context: LedgerLimitContext, now: Date) -> Bool {
        switch (self, event) {
        case (.triggered(let match), .triggered(let payload)):
            guard match.timeBounds?.isActive(date: payload.timestamp) ?? true else { return false }
            guard match.sharedGroup?.matches(sharedIDs: payload.sharedIDs, context: context) ?? true else {
                return false
            }
            guard match.variantAudience?.matches(variantAudienceID: payload.variantAudienceID, context: context) ?? true else {
                return false
            }
            if let triggerID = match.triggerID, payload.triggerID != triggerID { return false }
            return true

        case (.execution(let match), .execution(let payload)):
            guard match.timeBounds?.isActive(date: payload.timestamp) ?? true else { return false }
            guard match.sharedGroup?.matches(sharedIDs: payload.sharedIDs, context: context) ?? true else {
                return false
            }
            guard match.variantAudience?.matches(variantAudienceID: payload.variantAudienceID, context: context) ?? true else {
                return false
            }
            if let results = match.results, !results.contains(payload.result) { return false }
            if let cancel = match.cancel, (payload.cancel ?? false) != cancel { return false }
            if let triggerID = match.triggerID, payload.triggerID != triggerID { return false }
            return true

        default:
            // Match type does not apply to this event type (or is unknown).
            return false
        }
    }
}

extension SharedGroupMatch {
    func matches(sharedIDs: [String]?, context: LedgerLimitContext) -> Bool {
        let recorded = Set(sharedIDs ?? [])
        switch self {
        // A schedule with no groups is "current" with events that also have
        // none, mirroring the single-ID behavior where nil equalled nil.
        case .current:
            return recorded.isEmpty
                ? context.currentSharedIDs.isEmpty
                : !recorded.isDisjoint(with: context.currentSharedIDs)
        case .notCurrent:
            return recorded.isEmpty
                ? !context.currentSharedIDs.isEmpty
                : recorded.isDisjoint(with: context.currentSharedIDs)
        case .id(let id):
            return recorded.contains(id)
        case .unknown:
            return false
        }
    }
}

extension VariantAudienceMatch {
    func matches(variantAudienceID: String?, context: LedgerLimitContext) -> Bool {
        guard let recorded = variantAudienceID else { return false }
        switch self {
        case .current:
            return recorded == context.currentVariantAudienceID
        case .notCurrent:
            return recorded != context.currentVariantAudienceID
        case .id(let id):
            return recorded == id
        case .unknown:
            return false
        }
    }
}
