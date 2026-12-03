import AppKit
import SwiftUI

extension SettingsView {
    var telemetryPane: some View {
        Form {
            telemetrySection
            if telemetryEnabled {
                communityPulseSection
            }
        }
        .formStyle(.grouped)
        .task {
            await reloadTelemetryPreview()
            await reloadCommunityStats()
        }
    }

    var telemetrySection: some View {
        Section {
            Toggle(
                HeadroomCopy.telemetryToggle,
                isOn: $telemetryEnabled
            )
            .onChange(of: telemetryEnabled) { _, enabled in
                HeadroomTelemetry.setEnabled(enabled)
                if !enabled {
                    telemetryPreview = nil
                    telemetryCopyMessage = nil
                }
            }

            DisclosureGroup(HeadroomCopy.telemetryWhatIsShared) {
                Text(HeadroomCopy.telemetrySharedDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(HeadroomCopy.telemetryNeverSharedDetail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link(
                    HeadroomCopy.telemetryViewSource,
                    destination: HeadroomTelemetry.sourceURL
                )
                .font(.caption)
            }

            if telemetryEnabled {
                DisclosureGroup(HeadroomCopy.telemetryVisualizer) {
                    telemetryVisualizer
                }
            }
        } header: {
            Text(HeadroomCopy.telemetryHeader)
        } footer: {
            Text(HeadroomCopy.telemetryFooter)
        }
    }

    @ViewBuilder
    var communityPulseSection: some View {
        Section {
            if communityStatsLoading {
                ProgressView(HeadroomCopy.telemetryCommunityLoading)
                    .controlSize(.small)
            } else if let communityStats,
                      let latest = communityStats.latest {
                communityPulseView(communityStats, latest: latest)
            } else if communityStatsMessage != nil {
                Text(HeadroomCopy.telemetryCommunityUnavailable)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(HeadroomCopy.telemetryCommunityGrowing)
                        .font(.callout.weight(.medium))
                    Text(HeadroomCopy.telemetryCommunityThreshold)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 12) {
                Button {
                    Task { await reloadCommunityStats() }
                } label: {
                    Label(
                        HeadroomCopy.telemetryRefreshCommunity,
                        systemImage: "arrow.clockwise"
                    )
                }
                .buttonStyle(.borderless)
                Link(
                    HeadroomCopy.telemetryCommunityPulse,
                    destination: HeadroomTelemetry.communityURL
                )
                .font(.caption)
            }
        } header: {
            Text(HeadroomCopy.telemetryCommunityHeader)
        } footer: {
            Text(HeadroomCopy.telemetryCommunityFooter)
        }
    }

    @ViewBuilder
    func communityPulseView(
        _ stats: HeadroomCommunityStats,
        latest: HeadroomCommunityStats.Latest
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                telemetryMetric(
                    HeadroomCopy.telemetryWeeklyActive,
                    value: latest.reportingMacs.map(String.init)
                        ?? (latest.reportingMacsSuppressed
                            ? HeadroomCopy.telemetryBelowFloor
                            : HeadroomCopy.telemetryCommunityGrowing),
                    detail: latestIsPartial(latest)
                        ? "\(latest.period) \(HeadroomCopy.telemetryWeekToDate)"
                        : latest.period
                )
                telemetryMetric(
                    HeadroomCopy.telemetryWeekOverWeek,
                    value: communityWeekDeltaLabel(stats.weeklyActiveMacs),
                    detail: communityWeekDeltaDetail(stats.weeklyActiveMacs)
                )
                telemetryMetric(
                    HeadroomCopy.telemetryLatestRelease,
                    value: stats.latestRelease?.version ?? "—",
                    detail: stats.latestRelease?.published.map {
                        String($0.prefix(10))
                    } ?? HeadroomCopy.telemetryLatestWeek
                )
                telemetryMetric(
                    HeadroomCopy.telemetryTopArchitecture,
                    value: latest.architectures.first?.name ?? "—",
                    detail: latest.architectures.first.map {
                        "\($0.count) \(HeadroomCopy.telemetryMacs)"
                    }
                        ?? HeadroomCopy.telemetryCommunityThreshold
                )
            }

            if latestIsPartial(latest) {
                Text(HeadroomCopy.telemetryWeekToDateNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            communityWeeklyChart(stats.weeklyActiveMacs)
            communityCohortChart(stats.weeklyActiveMacs)
            communityVersionHistogram(
                latest.versions,
                suppressed: latest.suppressedGroups.versions,
                release: stats.latestRelease?.version
            )

            if latest.versions.isEmpty,
               latest.architectures.isEmpty,
               latest.macosMajors.isEmpty,
               latest.countries.isEmpty,
               latest.services.enabled.isEmpty,
               latest.services.used.isEmpty,
               latest.services.healthy.isEmpty,
               latest.modelShares.isEmpty,
               latest.features.isEmpty,
               latest.suppressedGroups.isEmpty {
                Text(HeadroomCopy.telemetryCommunityThreshold)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let small = latest.suppressedGroups
                communityCountRows(
                    HeadroomCopy.telemetryArchitectureMix,
                    items: CommunityPulseRow.rows(
                        latest.architectures, suppressed: small.architectures),
                    total: latest.reportingMacs
                )
                communityCountRows(
                    HeadroomCopy.telemetryMacOSMix,
                    items: CommunityPulseRow.rows(
                        latest.macosMajors, suppressed: small.macosMajors
                    ) { "macOS \($0)" },
                    total: latest.reportingMacs
                )
                communityCountRows(
                    HeadroomCopy.telemetryCountryMix,
                    items: CommunityPulseRow.rows(
                        latest.countries, suppressed: small.countries
                    ) { telemetryCountryName($0) },
                    total: latest.reportingMacs
                )
                communityServiceSections(
                    latest.services,
                    suppressed: small.services,
                    total: latest.reportingMacs
                )
                communityModelRows(latest.modelShares, suppressed: small.modelShares)
                communityFeatureRows(latest.features, suppressed: small.features)
            }
        }
    }

    /// Whether every breakdown under `latest` covers a week still filling.
    /// Trusts the server flag, and falls back to the Mac's own ISO week so the
    /// caveat still shows against a Worker that predates the flag.
    func latestIsPartial(_ latest: HeadroomCommunityStats.Latest) -> Bool {
        latest.inProgress || latest.period == HeadroomTelemetry.currentPeriod()
    }

    @ViewBuilder
    func communityWeeklyChart(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(HeadroomCopy.telemetryWeeklyActive)
                .font(.callout.weight(.medium))
            let maximum = max(1, weeks.compactMap(\.count).max() ?? 1)
            HStack(alignment: .bottom, spacing: 5) {
                ForEach(weeks) { week in
                    let partial = communityWeekInProgress(week)
                    VStack(spacing: 4) {
                        Text(
                            week.count.map(String.init)
                                ?? (week.suppressed ? HeadroomCopy.telemetryBelowFloor : "·")
                        )
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        RoundedRectangle(cornerRadius: 2)
                            .fill(
                                week.count == nil
                                    ? Color.primary.opacity(0.12)
                                    : Color.primary.opacity(partial ? 0.26 : 0.55)
                            )
                            .frame(
                                maxWidth: .infinity,
                                minHeight: 3,
                                maxHeight: 88 * CGFloat(
                                    Double(week.count ?? 0) / Double(maximum)
                                )
                            )
                        Text(String(week.period.suffix(2)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(partial ? .tertiary : .secondary)
                    }
                }
            }
            .frame(height: 118, alignment: .bottom)
            if weeks.contains(where: { communityWeekInProgress($0) }) {
                Text(HeadroomCopy.telemetryWeekInProgressKey)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    func communityCohortChart(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(HeadroomCopy.telemetryGrowthHeader)
                .font(.callout.weight(.medium))
            if let split = communityCohortWeek(weeks) {
                let total = max(1, split.week.count ?? 1)
                let rows: [(String, Int?)] = [
                    (HeadroomCopy.telemetryCohortNew, split.week.newMacs),
                    (HeadroomCopy.telemetryCohortReturning, split.week.returningMacs),
                    (HeadroomCopy.telemetryCohortReactivated, split.week.reactivatedMacs),
                ]
                ForEach(rows, id: \.0) { label, value in
                    HStack(spacing: 8) {
                        Text(label)
                            .font(.caption)
                            .frame(width: 90, alignment: .leading)
                            .lineLimit(1)
                        telemetryBar(
                            value: Double(value ?? 0),
                            total: Double(total)
                        )
                        // The week itself was published, so a nil cohort is
                        // one the Worker held back under the floor.
                        Text(value.map(String.init) ?? HeadroomCopy.telemetryBelowFloor)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
                if let returning = split.week.returningMacs,
                   let prior = split.prior, prior > 0 {
                    let kept = Int(
                        (Double(returning) / Double(prior) * 100).rounded())
                    Text("\(split.week.period) · \(kept)% \(HeadroomCopy.telemetryRetentionSuffix)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(HeadroomCopy.telemetryCohortPending)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    func communityVersionHistogram(
        _ versions: [HeadroomCommunityStats.CountedItem],
        suppressed: [String],
        release: String?
    ) -> some View {
        let rows = CommunityPulseRow.rows(versions, suppressed: suppressed)
        if rows.isEmpty {
            EmptyView()
        } else {
            let sorted = rows.sorted {
                communityVersionCompare($0.name, $1.name) == .orderedAscending
            }
            let maximum = max(1, sorted.compactMap(\.count).max() ?? 1)
            let covered = sorted.reduce(0) { $0 + ($1.count ?? 0) }
            let onLatest = release.flatMap { target in
                sorted.first { $0.name == target && $0.count != nil }
            }
            VStack(alignment: .leading, spacing: 7) {
                Text(HeadroomCopy.telemetryVersionDistribution)
                    .font(.callout.weight(.medium))
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(sorted) { item in
                        let isCurrent = item.name == release
                        VStack(spacing: 4) {
                            Text(item.label)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(
                                    item.count == nil
                                        ? Color.primary.opacity(0.12)
                                        : Color.primary.opacity(isCurrent ? 0.85 : 0.45)
                                )
                                .frame(
                                    maxWidth: .infinity,
                                    minHeight: 3,
                                    maxHeight: 88 * CGFloat(
                                        Double(item.count ?? 0) / Double(maximum)
                                    )
                                )
                            Text(item.name)
                                .font(
                                    .caption2.monospacedDigit().weight(
                                        isCurrent ? .semibold : .regular
                                    )
                                )
                                .foregroundStyle(
                                    isCurrent ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary)
                                )
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                .frame(height: 118, alignment: .bottom)
                if let release {
                    let share = onLatest.map {
                        covered > 0 ? Int((Double($0.count ?? 0) / Double(covered) * 100).rounded()) : 0
                    }
                    Text(
                        share.map {
                            "\(HeadroomCopy.telemetryLatestRelease) \(release) · \($0)% \(HeadroomCopy.telemetryOnLatest)"
                        } ?? "\(HeadroomCopy.telemetryLatestRelease) \(release)"
                    )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                }
            }
        }
    }

    func communityVersionCompare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let left = communityVersionParts(lhs)
        let right = communityVersionParts(rhs)
        let count = max(left.count, right.count)
        for index in 0..<count {
            let a = index < left.count ? left[index] : .number(0)
            let b = index < right.count ? right[index] : .number(0)
            switch (a, b) {
            case (.number(let x), .number(let y)) where x != y:
                return x < y ? .orderedAscending : .orderedDescending
            case (.text(let x), .text(let y)) where x != y:
                return x.localizedStandardCompare(y)
            case (.number, .text):
                return .orderedAscending
            case (.text, .number):
                return .orderedDescending
            default:
                continue
            }
        }
        return .orderedSame
    }

    enum CommunityVersionPart {
        case number(Int)
        case text(String)
    }

    func communityVersionParts(_ value: String) -> [CommunityVersionPart] {
        value.split(whereSeparator: { $0 == "." || $0 == "-" || $0 == "+" })
            .map { piece in
                if let number = Int(piece) { return .number(number) }
                return .text(String(piece))
            }
    }

    @ViewBuilder
    func communityCountRows(
        _ title: String,
        items: [CommunityPulseRow],
        total: Int?
    ) -> some View {
        if items.isEmpty { EmptyView() } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(title)
                    .font(.callout.weight(.medium))
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        Text(telemetryDisplayName(item.name))
                            .font(.caption)
                            .frame(width: 80, alignment: .leading)
                            .lineLimit(1)
                        telemetryBar(
                            value: Double(item.count ?? 0),
                            total: Double(max(total ?? item.count ?? 1, 1))
                        )
                        Text(item.label)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 32, alignment: .trailing)
                    }
                }
            }
        }
    }

    @ViewBuilder
    func communityServiceSections(
        _ services: HeadroomCommunityStats.Services,
        suppressed: HeadroomCommunityStats.SuppressedGroups.ServiceNames,
        total: Int?
    ) -> some View {
        let sections: [(String, [CommunityPulseRow])] = [
            (HeadroomCopy.telemetryServicesEnabled,
             CommunityPulseRow.rows(services.enabled, suppressed: suppressed.enabled)),
            (HeadroomCopy.telemetryServicesUsed,
             CommunityPulseRow.rows(services.used, suppressed: suppressed.used)),
            (HeadroomCopy.telemetryServicesHealthy,
             CommunityPulseRow.rows(services.healthy, suppressed: suppressed.healthy)),
        ]
        if sections.allSatisfy(\.1.isEmpty) {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(HeadroomCopy.telemetryServiceMix)
                    .font(.callout.weight(.medium))
                ForEach(sections, id: \.0) { label, items in
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(label.uppercased())
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                            ForEach(items) { item in
                                HStack(spacing: 8) {
                                    Text(telemetryDisplayName(item.name))
                                        .font(.caption)
                                        .frame(width: 80, alignment: .leading)
                                        .lineLimit(1)
                                    telemetryBar(
                                        value: Double(item.count ?? 0),
                                        total: Double(max(total ?? item.count ?? 1, 1)),
                                        fillOpacity: 0.4
                                    )
                                    Text(item.label)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 32, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    func communityModelRows(
        _ items: [HeadroomCommunityStats.ModelShare],
        suppressed: [String]
    ) -> some View {
        if items.isEmpty && suppressed.isEmpty { EmptyView() } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(HeadroomCopy.telemetryModelMix)
                    .font(.callout.weight(.medium))
                ForEach(items) { item in
                    let parts = item.name.split(separator: ":").map(String.init)
                    let label = parts.count > 1
                        ? "\(telemetryDisplayName(parts[0])) · \(telemetryDisplayName(parts[1]))"
                        : telemetryDisplayName(item.name)
                    HStack(spacing: 8) {
                        Text(label)
                            .font(.caption)
                            .frame(width: 110, alignment: .leading)
                            .lineLimit(1)
                        telemetryBar(value: Double(item.share), total: 100)
                        Text("\(item.share)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                ForEach(suppressed, id: \.self) { name in
                    let parts = name.split(separator: ":").map(String.init)
                    let label = parts.count > 1
                        ? "\(telemetryDisplayName(parts[0])) · \(telemetryDisplayName(parts[1]))"
                        : telemetryDisplayName(name)
                    communityBelowFloorRow(label, nameWidth: 110)
                }
            }
        }
    }

    @ViewBuilder
    func communityFeatureRows(
        _ items: [HeadroomCommunityStats.Feature],
        suppressed: [String]
    ) -> some View {
        if items.isEmpty && suppressed.isEmpty { EmptyView() } else {
            VStack(alignment: .leading, spacing: 7) {
                Text(HeadroomCopy.telemetryFeatureAdoption)
                    .font(.callout.weight(.medium))
                ForEach(items) { item in
                    HStack(spacing: 8) {
                        Text(telemetryDisplayName(item.name))
                            .font(.caption)
                            .frame(width: 110, alignment: .leading)
                            .lineLimit(1)
                        telemetryBar(value: Double(item.adoption), total: 100)
                        Text("\(item.adoption)%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
                ForEach(suppressed, id: \.self) { name in
                    communityBelowFloorRow(telemetryDisplayName(name), nameWidth: 110)
                }
            }
        }
    }

    /// A group that exists but sits below the privacy floor: a name, an empty
    /// track, and "<10" instead of a number.
    func communityBelowFloorRow(_ label: String, nameWidth: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .frame(width: nameWidth, alignment: .leading)
                .lineLimit(1)
            telemetryBar(value: 0, total: 1)
            Text(HeadroomCopy.telemetryBelowFloor)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
    }

    /// Flat grey meter. Avoids `ProgressView` + `.tint`, which on macOS often
    /// falls back to the system accent (coral/orange) and undoes the neutral
    /// Community Pulse palette.
    func telemetryBar(
        value: Double,
        total: Double,
        fillOpacity: Double = 0.5
    ) -> some View {
        let fraction = total > 0 ? min(1, max(0, value / total)) : 0
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.1))
                Capsule()
                    .fill(Color.primary.opacity(fillOpacity))
                    .frame(width: max(0, geo.size.width * fraction))
            }
        }
        .frame(height: 6)
    }

    /// A week is still filling until it ends. The server says so, and this
    /// falls back to the Mac's own ISO week so an app running ahead of the
    /// Worker still reads the newest bar correctly.
    func communityWeekInProgress(
        _ week: HeadroomCommunityStats.WeeklyActive
    ) -> Bool {
        week.inProgress || week.period == HeadroomTelemetry.currentPeriod()
    }

    /// Weeks that closed and published a count. Differencing anything else
    /// against them prints a large negative number every Monday and Tuesday,
    /// which is what "week over week" used to do.
    func communityCompleteWeeks(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> [HeadroomCommunityStats.WeeklyActive] {
        weeks.filter { !communityWeekInProgress($0) && $0.count != nil }
    }

    func communityWeekDelta(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> Int? {
        let complete = communityCompleteWeeks(weeks).compactMap(\.count)
        guard complete.count >= 2 else { return nil }
        return complete[complete.count - 1] - complete[complete.count - 2]
    }

    func communityWeekDeltaLabel(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> String {
        guard let delta = communityWeekDelta(weeks) else { return "—" }
        return delta > 0 ? "+\(delta)" : "\(delta)"
    }

    func communityWeekDeltaDetail(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> String {
        communityWeekDelta(weeks) == nil
            ? HeadroomCopy.telemetryNeedCompleteWeeks
            : HeadroomCopy.telemetryLastCompleteWeek
    }

    /// Newest closed week that carries a cohort split, with the week before it
    /// so returning can be read as a share of who was there to return.
    func communityCohortWeek(
        _ weeks: [HeadroomCommunityStats.WeeklyActive]
    ) -> (week: HeadroomCommunityStats.WeeklyActive, prior: Int?)? {
        let complete = communityCompleteWeeks(weeks)
        guard let index = complete.lastIndex(where: \.hasCohorts) else {
            return nil
        }
        let prior = index > complete.startIndex
            ? complete[complete.index(before: index)].count
            : nil
        return (complete[index], prior)
    }

    @ViewBuilder
    var telemetryVisualizer: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(
                    telemetryPreview == nil
                        ? HeadroomCopy.telemetryWaitingForPreview
                        : HeadroomCopy.telemetryPreviewReady,
                    systemImage: telemetryPreview == nil
                        ? "circle.dashed"
                        : "checkmark.circle"
                )
                .foregroundStyle(.secondary)
                Spacer()
                Button {
                    Task { await reloadTelemetryPreview() }
                } label: {
                    if telemetryPreviewLoading {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Label(
                            HeadroomCopy.telemetryRefreshPreview,
                            systemImage: "arrow.clockwise"
                        )
                    }
                }
                .buttonStyle(.borderless)
                .disabled(telemetryPreviewLoading || !telemetryEnabled)
            }

            if let preview = telemetryPreview, telemetryEnabled {
                telemetrySummary(preview)
                telemetryProviders(preview)
                telemetryModels(preview)
                telemetryFeatures(preview)

                HStack(spacing: 12) {
                    Button(HeadroomCopy.telemetryCopyPayload) {
                        copyTelemetryPayload(preview)
                    }
                    .buttonStyle(.bordered)
                    if let telemetryCopyMessage {
                        Text(telemetryCopyMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if !telemetryEnabled {
                Text(HeadroomCopy.telemetryPreviewOff)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if telemetryPreviewLoading {
                ProgressView(HeadroomCopy.telemetryBuildingPreview)
                    .controlSize(.small)
            } else {
                Text(HeadroomCopy.telemetryPreviewUnavailable)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder
    func telemetrySummary(_ preview: HeadroomTelemetryBatch) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                telemetryMetric(
                    HeadroomCopy.telemetryApp,
                    value: preview.app.version,
                    detail: "build \(preview.app.build)"
                )
                telemetryMetric(
                    HeadroomCopy.telemetryHost,
                    value: preview.app.hostVersion ?? HeadroomCopy.notAvailable,
                    detail: HeadroomCopy.telemetryHostVersionDetail
                )
                telemetryMetric(
                    HeadroomCopy.telemetryPeriod,
                    value: preview.period,
                    detail: HeadroomCopy.telemetryWeeklyDetail
                )
            }

            HStack(spacing: 8) {
                telemetryMetric(
                    HeadroomCopy.telemetryMac,
                    value: "macOS \(preview.app.macOSMajor)",
                    detail: preview.app.architecture
                )
                telemetryMetric(
                    HeadroomCopy.telemetryLastSent,
                    value: telemetryLastSubmittedLabel,
                    detail: telemetryPendingLabel
                )
            }
        }
    }

    @ViewBuilder
    func telemetryMetric(_ label: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Text(detail)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(9)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    func telemetryProviders(_ preview: HeadroomTelemetryBatch) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(HeadroomCopy.telemetryServices)
                .font(.callout.weight(.medium))
            let ids = Set(
                preview.providers.enabled
                    + preview.providers.used
                    + preview.providers.healthy
            ).sorted()
            if ids.isEmpty {
                Text(HeadroomCopy.telemetryNoServices)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(ids, id: \.self) { id in
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 8, height: 8)
                        Text(telemetryDisplayName(id))
                            .font(.caption)
                        Spacer()
                        telemetryFlag(
                            HeadroomCopy.telemetryEnabled,
                            preview.providers.enabled.contains(id)
                        )
                        telemetryFlag(
                            HeadroomCopy.telemetryUsed,
                            preview.providers.used.contains(id)
                        )
                        telemetryFlag(
                            HeadroomCopy.telemetryHealthy,
                            preview.providers.healthy.contains(id)
                        )
                    }
                }
            }
        }
    }

    @ViewBuilder
    func telemetryFlag(_ label: String, _ on: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: on ? "checkmark" : "minus")
                .font(.caption2.weight(.bold))
                .foregroundStyle(
                    on
                        ? AnyShapeStyle(.primary.opacity(0.7))
                        : AnyShapeStyle(.tertiary)
                )
            Text(label)
                .font(.caption2)
                .foregroundStyle(
                    on
                        ? AnyShapeStyle(.secondary)
                        : AnyShapeStyle(.tertiary)
                )
        }
        .help(label)
    }

    @ViewBuilder
    func telemetryModels(_ preview: HeadroomTelemetryBatch) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(HeadroomCopy.telemetryModels)
                .font(.callout.weight(.medium))
            if preview.models.isEmpty {
                Text(HeadroomCopy.telemetryNoModels)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(preview.models.keys.sorted(), id: \.self) { provider in
                    ForEach(
                        (preview.models[provider] ?? [:]).sorted {
                            if $0.value != $1.value { return $0.value > $1.value }
                            return $0.key < $1.key
                        },
                        id: \.key
                    ) { family, share in
                        HStack(spacing: 8) {
                            Text(telemetryDisplayName(provider))
                                .font(.caption)
                                .frame(width: 64, alignment: .leading)
                            Text(family.capitalized)
                                .font(.caption)
                                .frame(width: 58, alignment: .leading)
                            telemetryBar(value: Double(share), total: 100)
                            Text("\(share)%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    func telemetryFeatures(_ preview: HeadroomTelemetryBatch) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(HeadroomCopy.telemetryFeatures)
                .font(.callout.weight(.medium))
            if preview.features.isEmpty {
                Text(HeadroomCopy.telemetryNoFeatures)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 6) {
                    ForEach(preview.features.keys.sorted(), id: \.self) { key in
                        Text("\(telemetryDisplayName(key)): \(preview.features[key] == true ? HeadroomCopy.on : HeadroomCopy.off)")
                            .font(.caption2)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 4)
                            .background(.quaternary.opacity(0.45), in: Capsule())
                    }
                }
            }
        }
    }

    var telemetryLastSubmittedLabel: String {
        UserDefaults.standard.string(
            forKey: HeadroomTelemetry.lastSubmittedPeriodKey
        ) ?? HeadroomCopy.telemetryNever
    }

    var telemetryPendingLabel: String {
        HeadroomTelemetry.loadPendingBatch() == nil
            ? HeadroomCopy.telemetryNoPending
            : HeadroomCopy.telemetryPending
    }

    func reloadTelemetryPreview() async {
        guard telemetryEnabled else {
            telemetryPreview = nil
            return
        }
        telemetryPreviewLoading = true
        telemetryCopyMessage = nil
        telemetryPreview = await TelemetryCoordinator.shared.preview()
        telemetryPreviewLoading = false
    }

    func reloadCommunityStats() async {
        guard telemetryEnabled else {
            communityStats = nil
            return
        }
        communityStatsLoading = true
        communityStatsMessage = nil
        defer { communityStatsLoading = false }
        do {
            var request = URLRequest(url: HeadroomTelemetry.communityAPIURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 8
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            communityStats = try JSONDecoder().decode(
                HeadroomCommunityStats.self,
                from: data
            )
        } catch {
            communityStats = nil
            communityStatsMessage = error.localizedDescription
        }
    }

    func copyTelemetryPayload(_ preview: HeadroomTelemetryBatch) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(preview),
              let string = String(data: data, encoding: .utf8)
        else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
        telemetryCopyMessage = HeadroomCopy.telemetryCopied
    }

    func telemetryDisplayName(_ id: String) -> String {
        id.split { $0 == "-" || $0 == "_" }
            .map { $0.capitalized }
            .joined(separator: " ")
    }

    func telemetryCountryName(_ code: String) -> String {
        Locale.current.localizedString(forRegionCode: code) ?? code
    }
}

/// One Community Pulse row: a published count, or a group the Worker held
/// back under the privacy floor (`count == nil`, shown as "<10").
struct CommunityPulseRow: Identifiable {
    let name: String
    let count: Int?

    var id: String { name }

    var label: String {
        count.map(String.init) ?? HeadroomCopy.telemetryBelowFloor
    }

    /// Published items first, in the Worker's order, then the held-back names.
    static func rows(
        _ items: [HeadroomCommunityStats.CountedItem],
        suppressed: [String],
        name: (String) -> String = { $0 }
    ) -> [CommunityPulseRow] {
        items.map { CommunityPulseRow(name: name($0.name), count: $0.count) }
            + suppressed.map { CommunityPulseRow(name: name($0), count: nil) }
    }
}
