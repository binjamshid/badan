import Foundation

// MARK: - EPIC-39 (Phase 3F slice 2) — cycle module composition layer.
//
// This is Lane A's own composition root for the cycle module's UI lanes: mirrors
// `LabNotebookServices`'s pattern exactly (`Features/Labs/LabNotebookHomeScreen.swift`) — a
// `@MainActor` struct constructed once per top-level screen instance from `AppEnvironment`,
// NOT added to `AppEnvironment` itself, for the same reason that slice's own doc gives (this
// slice's owned files are a small, closed set; promoting this into `AppEnvironment` is a future,
// separate change once every lane's routing has landed).
//
// Every repository below is constructed against `env.database.sensitive` ONLY — never
// `env.database.main` — per I7 and the reproductive-data threat model's own framing
// (`docs/legal/reproductive-threat-model.md` §1/§5): this is BADAN's single highest-sensitivity
// data family, and a cycle row landing in `badan.db` would silently escape
// `Database.purgeSensitiveNamespace()`'s reach.
//
// Holds a reference to `env` itself (unlike `LabNotebookServices`, which only extracts
// `deviceId`) because `refreshAll` below needs to read `env.profile.cycleModuleEnabled` /
// `cyclePredictionsPaused` LIVE at call time (they can change between construction and a later
// call), and needs `env.measurements`/`env.registry`/`env.clock`/`env.deviceId` to construct a
// fresh, correctly-wired `BaselineEngine` per call. `AppEnvironment` is a reference type, so
// holding it costs nothing extra and never goes stale.
@MainActor
struct CycleModuleServices {
    let cycleRecords: CycleRecordRepository
    let flowLogs: FlowLogRepository
    let contraceptiveContext: ContraceptiveContextRepository
    let predictions: CyclePredictionRepository
    let phaseEstimates: CyclePhaseEstimateRepository
    let anomalies: CycleAnomalyEventRepository
    /// A17/ADR-0010/D-24 (EPIC-39 CYCLE-12). See `refreshAll`'s own step 3b for the
    /// `fertileWindowMode`-gated append.
    let fertileWindowEstimates: CycleFertileWindowEstimateRepository
    let deviceId: String

    private let env: AppEnvironment

    /// Frozen algorithm identities for this composition layer's own calls into the pure engines.
    /// Not tied to `BaselineEngine.baselineAlgorithm`'s own versioning scheme (that identifies the
    /// BASELINE math; these identify the cycle engines' own output shape) — a future change to
    /// either engine's math is a semver bump here, independent of the baseline contract.
    static let predictionAlgorithmVersion = "cycle.prediction@1.0.0"
    /// Matches the exact string `CyclePhaseCovariateCoordinatorTests`'s own fixtures already use
    /// for this same conceptual identity, so a shared fixture string never silently drifts between
    /// that suite and this one.
    static let phaseEstimateAlgorithmVersion = "cycle.phase_estimate@1.0.0"
    static let anomalyAlgorithmVersion = "cycle.anomaly@1.0.0"
    /// A17/ADR-0010/D-24 (EPIC-39 CYCLE-12) — its own, distinct identity from every constant above,
    /// per this same doc comment's own rule ("each engine's own output shape gets its own version
    /// identity").
    static let fertileWindowAlgorithmVersion = "cycle.fertile_window@1.0.0"

    init(env: AppEnvironment) {
        let sensitive = env.database.sensitive
        cycleRecords = CycleRecordRepository(sensitive: sensitive)
        flowLogs = FlowLogRepository(sensitive: sensitive)
        contraceptiveContext = ContraceptiveContextRepository(sensitive: sensitive)
        predictions = CyclePredictionRepository(sensitive: sensitive)
        phaseEstimates = CyclePhaseEstimateRepository(sensitive: sensitive)
        anomalies = CycleAnomalyEventRepository(sensitive: sensitive)
        fertileWindowEstimates = CycleFertileWindowEstimateRepository(sensitive: sensitive)
        deviceId = env.deviceId
        self.env = env
    }

    // MARK: - refreshAll

    /// Refresh live inferences after logging. The user pause stops next-cycle forecasts,
    /// phase estimates and phase-conditioned baselines while preserving raw records and
    /// historical estimates. Fertile-window consent and anomaly detection keep their own gates.
    func refreshAll(asOf: Date) throws {
        // Step 1.
        let cycles = try cycleRecords.liveRecords()
        let activeContraceptiveContext = try contraceptiveContext.activeContext()
        var allFlowLogs: [FlowLog] = []
        for cycle in cycles {
            allFlowLogs.append(contentsOf: try flowLogs.liveLogs(cycleId: cycle.id))
        }

        // Retain the last forecast for the existing anomaly policy, without computing a new
        // forecast while paused. Live presentation uses the pause-aware accessors below.
        var prediction = try predictions.latestPrediction()
        var phaseEstimate: CyclePhaseEstimate?
        if !env.profile.cyclePredictionsPaused {
            var next = CyclePredictionEngine.predictNextCycle(
                history: cycles, contraceptiveContext: activeContraceptiveContext, asOf: asOf,
                algorithmVersion: Self.predictionAlgorithmVersion)
            next.originDeviceId = deviceId
            try predictions.appendPrediction(next)
            prediction = next

            var phase = CyclePredictionEngine.estimatePhase(
                history: cycles, contraceptiveContext: activeContraceptiveContext, asOf: asOf,
                algorithmVersion: Self.phaseEstimateAlgorithmVersion)
            phase.originDeviceId = deviceId
            try phaseEstimates.appendEstimate(phase)
            phaseEstimate = phase
        }

        // Step 3b. The user-declared ceiling gate — see this method's own doc comment above. Reads
        // `env.profile.fertileWindowMode` LIVE, exactly like step 4 below reads
        // `cycleModuleEnabled`/`cyclePredictionsPaused` live.
        if env.profile.fertileWindowMode != .suppressed {
            var fertileWindow = CycleFertileWindowEngine.estimateFertileWindow(
                history: cycles, contraceptiveContext: activeContraceptiveContext,
                mode: env.profile.fertileWindowMode, asOf: asOf,
                algorithmVersion: Self.fertileWindowAlgorithmVersion)
            fertileWindow.originDeviceId = deviceId
            try fertileWindowEstimates.appendEstimate(fertileWindow)
        }

        // Step 4.
        if env.profile.cycleModuleEnabled && !env.profile.cyclePredictionsPaused, let phaseEstimate {
            let sensitiveDerivation = DerivationRepository(env.database.sensitive)
            let sensitiveBaselines = BaselineEngine(
                derivation: sensitiveDerivation, measurements: env.measurements,
                registry: env.registry, clock: env.clock, deviceId: env.deviceId)
            try CyclePhaseCovariateCoordinator.maybeRecomputePhaseConditionedBaselines(
                phaseEstimate: phaseEstimate, baselines: sensitiveBaselines, asOf: asOf)
        }

        // Step 5. `detectAnomalies` already takes `originDeviceId` directly (unlike the two engine
        // calls above), so every returned `CycleAnomalyEvent` already carries the real device id —
        // no stamping needed here.
        let detected = CycleAnomalyEngine.detectAnomalies(
            cycles: cycles, flowLogs: allFlowLogs, prediction: prediction, asOf: asOf,
            algorithmVersion: Self.anomalyAlgorithmVersion, originDeviceId: deviceId)
        let existingLive = try anomalies.liveEvents()
        let typesAlreadyLive = Set(existingLive.filter { $0.state != .dismissed }.map(\.type))
        for event in detected where !typesAlreadyLive.contains(event.type) {
            try anomalies.appendEvent(event)
        }
    }

    /// Live screens must not revive an old forecast or phase estimate while paused.
    func currentPrediction() throws -> CyclePrediction? {
        guard !env.profile.cyclePredictionsPaused else { return nil }
        return try predictions.latestPrediction()
    }

    func currentPhaseEstimate(asOf: Date) throws -> CyclePhaseEstimate? {
        guard !env.profile.cyclePredictionsPaused else { return nil }
        return try phaseEstimates.latestEstimate(asOf: asOf)
    }

    /// Resume from today's retained raw history, rather than exposing the pre-pause dates.
    /// If refreshing fails, retain the pause and let the caller show a retryable notice.
    func setPredictionsPaused(_ paused: Bool, asOf: Date) throws {
        let wasPaused = env.profile.cyclePredictionsPaused
        env.update { $0.cyclePredictionsPaused = paused }
        if wasPaused && !paused {
            do { try refreshAll(asOf: asOf) }
            catch {
                env.update { $0.cyclePredictionsPaused = true }
                throw error
            }
        }
    }

    // MARK: - purgeCycleData

    /// CYCLE-08's "purge" control — a real per-module purge of the user's own cycle-family rows,
    /// distinct from the whole-`badan_sensitive.db`-file deletion `Database.purgeSensitiveNamespace()`
    /// performs for the "disable all sensitive modules" case. Every step named here so a future
    /// reader can verify nothing was missed, per CYCLE-08's "purge deletes rows AND invalidates
    /// derived values" requirement:
    ///
    /// 1. `DELETE FROM` each of the 7 cycle tables (`cycle_records`, `flow_logs`,
    ///    `contraceptive_context_logs`, `cycle_predictions`, `cycle_phase_estimates`,
    ///    `cycle_anomaly_events`, `cycle_fertile_window_estimates`) — plain deletes via
    ///    `env.database.sensitive` directly, since no repository here exposes a "delete everything"
    ///    method of its own. `cycle_fertile_window_estimates` (A17/ADR-0010/D-24, CYCLE-12) is
    ///    included here for the identical reason every other derived cycle table is: a purge must
    ///    invalidate every derived row that depended on the deleted raw data, never leave a stale
    ///    fertile-window estimate rendering from cycle records that were supposedly deleted.
    /// 2. ALSO deletes phase-conditioned baseline rows from the sensitive `baselines` table (added
    ///    in migration v6 specifically for `CyclePhaseCovariateCoordinator`) WHERE
    ///    `covariate_context IN (<CyclePhase's own rawValues>)` — read directly off
    ///    `CyclePhase.allCases`, never a hand-copied list, so this can never silently drift from the
    ///    real set of phase words the coordinator ever writes. This is what makes a purge also
    ///    invalidate the derived phase-conditioned bands, not just the raw/derived cycle rows above.
    ///
    /// Both steps run in ONE transaction — a purge either fully lands or fully doesn't, never a
    /// partial one that leaves a stale derived row rendering from data that was supposedly deleted.
    func purgeCycleData() throws {
        let sensitive = env.database.sensitive
        try sensitive.transaction {
            for table in ["cycle_records", "flow_logs", "contraceptive_context_logs",
                          "cycle_predictions", "cycle_phase_estimates", "cycle_anomaly_events",
                          "cycle_fertile_window_estimates"] {
                try sensitive.execute("DELETE FROM \"\(table)\";")
            }
            let phaseContexts = CyclePhase.allCases.map(\.rawValue)
            let placeholders = phaseContexts.map { _ in "?" }.joined(separator: ", ")
            _ = try sensitive.run(
                "DELETE FROM baselines WHERE covariate_context IN (\(placeholders));",
                phaseContexts.map { .text($0) })
        }
    }
}
