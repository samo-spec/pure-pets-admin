// Campaign Studio • lifecycle review, attribution and publishing
import SwiftUI

private struct CampaignDecision: Identifiable {
    let id = UUID()
    let command: CampaignCommand
    let description: String
    var destructive = false
    var review: CampaignDelivery? = nil
}

struct CampaignReview: View {
    @ObservedObject var store: CampaignStore
    let id: String
    @State private var editor: BannerCampaign?
    @State private var decision: CampaignDecision?
    @State private var arabic = Language.isRTL()
    @State private var metrics: [String: Int]?
    @State private var metricsFailed = false
    @State private var delivery: CampaignDelivery?
    @State private var deliveryError: String?
    @State private var checkID = UUID()

    var body: some View {
        Group {
            if let card = store.cards.first(where: { $0.id == id }) {
                TimelineView(.periodic(from: Date(), by: 15)) { time in
                    let phase = card.phase(at: time.date)
                    List {
                        Section { CampaignPreview(card: card, data: nil, arabic: $arabic, delivery: review(for: card)) }
                        Section {
                            Label(phase.title, systemImage: phase.symbol).font(.headline)
                            if store.settings?.enabled == false { Text(bc("disabled")).foregroundStyle(.secondary) }
                            if let starts = card.starts { LabeledContent(bc("start"), value: starts.formatted()) }
                            if let ends = card.ends { LabeledContent(bc("end"), value: ends.formatted()) }
                            LabeledContent(bc("position"), value: String(card.position))
                            LabeledContent(bc("priority"), value: String(card.priority))
                            if let settings = store.settings {
                                LabeledContent(bc("limit"), value: String(settings.limit))
                            }
                        }
                        destinations(card)
                        audience(card)
                        actions(card)
                        engagement
                        Section {
                            LabeledContent(bc("revision"), value: String(card.revision))
                            Text(card.id).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                .task(id: card.revision) {
                    arabic = card.arabic && (Language.isRTL() || !card.english)
                    await fetchMetrics()
                }
                .task(id: "\(id)-\(card.revision)-\(store.refreshID)-\(checkID)") {
                    delivery = nil
                    deliveryError = nil
                    do {
                        let result = try await store.review(card)
                        if !Task.isCancelled { delivery = result }
                    } catch {
                        if !Task.isCancelled { deliveryError = CampaignProblem.message(error) }
                    }
                }
            } else { ContentUnavailableView(bc("unavailableShort"), systemImage: "photo") }
        }
        .navigationTitle(bc("review"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.access) { old, current in
            if old.uid != current.uid || !current.edit { editor = nil }
            if old.uid != current.uid || !current.publish { decision = nil }
        }
        .sheet(item: $editor) { item in NavigationStack { CampaignComposer(store: store, initial: item) } }
        .sheet(item: $decision) { item in
            NavigationStack { CampaignConfirmation(store: store, decision: item) }
        }
    }

    private func review(for card: BannerCampaign) -> CampaignDelivery? {
        guard let delivery, delivery.campaignID == card.id, delivery.revision == card.revision else { return nil }
        return delivery
    }

    @ViewBuilder private func destinations(_ card: BannerCampaign) -> some View {
        let result = review(for: card)
        Section {
            LabeledContent(card.action.kind.title, value: card.action.summary)
            if card.action.kind == .appLink { LabeledContent(bc("backupURL"), value: card.action.backupURL) }
            if let result { Text(result.primaryResult).font(.subheadline).foregroundStyle(.secondary) }
            if let fallback = card.fallback {
                LabeledContent(bc("fallback") + " · " + fallback.kind.title, value: fallback.summary)
                if fallback.kind == .appLink { LabeledContent(bc("backupURL"), value: fallback.backupURL) }
                if let available = result?.fallbackReady {
                    Text(bc(available ? "passes" : "fails")).font(.subheadline).foregroundStyle(.secondary)
                }
            }
        } header: { Text(bc("destination")) }
        Section {
            if let result {
                Label(result.message, systemImage: result.canDeliver && !result.usedFallback
                      ? "checkmark.circle" : "exclamationmark.triangle")
                if result.destinationReady {
                    let route = result.usedFallback ? (card.fallback ?? card.action) : card.action
                    LabeledContent(bc("effectiveRoute"), value: route.kind.title + " · " + route.summary)
                    if route.kind == .screen && route.screen == "offers" {
                        Text(bc("offersCondition")).font(.subheadline)
                    }
                }
                if !result.locales.isEmpty {
                    LabeledContent(bc("language"), value: result.locales.map { bc($0 == "ar" ? "nameArabic" : "nameEnglish") }.joined(separator: " · "))
                }
                if !result.homePlacement.isEmpty {
                    let visible = result.homePlacement == "visible"
                    let unknown = result.homePlacement == "unknown"
                    Label(bc(visible ? "homeVisible" : (unknown ? "homeUnknown" : "homeHidden")),
                          systemImage: visible ? "house" : "eye.slash")
                        .font(AdminType.calloutBold)
                    if visible && result.canDeliver {
                        CampaignPlacementCheck(store: store, card: card, arabic: arabic)
                            .id("\(card.id)-\(card.revision)-\(store.refreshID)")
                    }
                }
                Button(bc("test")) { delivery = nil; checkID = UUID() }
            } else if let deliveryError {
                Text(deliveryError)
                Button(bc("refresh")) { Task { await store.refresh() } }
            } else { ProgressView() }
        } header: { Text(bc("deliveryCheck")) } footer: { Text(bc("deliveryHint")) }
    }

    private func audience(_ card: BannerCampaign) -> some View {
        Section {
            LabeledContent(bc("language"), value: card.locales.map { bc($0 == "ar" ? "nameArabic" : "nameEnglish") }.joined(separator: " · "))
            if card.newOnly { Text(bc("newOnly")) }
            if !card.pets.isEmpty { LabeledContent(bc("pets"), value: card.pets) }
            if !card.cities.isEmpty { LabeledContent(bc("cities"), value: card.cities) }
            if !card.segments.isEmpty { LabeledContent(bc("segments"), value: card.segments) }
            if !card.minVersion.isEmpty { LabeledContent(bc("minVersion"), value: card.minVersion) }
            if !card.maxVersion.isEmpty { LabeledContent(bc("maxVersion"), value: card.maxVersion) }
        } header: { Text(bc("audience")) }
    }

    @ViewBuilder private func actions(_ card: BannerCampaign) -> some View {
        if store.access.edit || store.access.publish {
            Section {
                if store.access.mayPublish(card) {
                    Button(bc("publish")) {
                        guard let result = review(for: card), result.canDeliver else { return }
                        decision = CampaignDecision(command: .publish(card), description: bc("publishHint"), review: result)
                    }
                    .disabled(review(for: card)?.canDeliver != true)
                    .accessibilityIdentifier("campaign.publish")
                } else if [.draft, .paused].contains(card.status) && card.phase(at: Date()) == .expired {
                    Text(bc("checkDates")).font(.subheadline).foregroundStyle(.secondary)
                } else if [.draft, .paused].contains(card.status) {
                    Text(bc(card.editor.isEmpty ? "lineage" : "approval")).font(.subheadline).foregroundStyle(.secondary)
                }
                if store.access.publish && [.live, .scheduled].contains(card.status) {
                    Button(bc("pause")) {
                        decision = CampaignDecision(command: .pause(card), description: bc("pauseHint"))
                    }
                }
                if store.access.edit {
                    if card.editable { Button(bc("edit")) { editor = card } }
                    Button(bc("duplicate")) { editor = card.duplicate(position: store.nextPosition) }
                }
                if store.access.publish && card.status != .archived {
                    Button(bc("archive"), role: .destructive) {
                        decision = CampaignDecision(command: .archive(card), description: bc("archiveHint"), destructive: true)
                    }
                }
            } header: { Text(bc("actions")) } footer: {
                if store.failure != nil { Text(bc("refreshFirst")) }
                else if !card.editable && card.status != .archived { Text(bc("pauseFirst")) }
            }
            .disabled(store.saving || store.loading || store.failure != nil)
        }
    }

    private var engagement: some View {
        Section {
            if let metrics {
                ForEach(["cardImpression", "cardTapped", "actionInitiated", "actionFailed"], id: \.self) { key in
                    LabeledContent(bc(key), value: metrics[key]?.formatted() ?? "—")
                }
                LabeledContent(bc("railViewed"), value: metrics["railViewed"]?.formatted() ?? "—")
                    .foregroundStyle(.secondary)
            } else if metricsFailed {
                Text(bc("metricsMissing")).foregroundStyle(.secondary)
                Button(bc("retry")) { Task { await fetchMetrics() } }
            } else { ProgressView() }
        } header: { Text(bc("metrics")) } footer: { Text(bc("eventsHint")) }
    }

    private func fetchMetrics() async {
        metrics = nil
        metricsFailed = false
        do {
            let result = try await store.metrics(id)
            if !Task.isCancelled { metrics = result }
        } catch { if !Task.isCancelled { metricsFailed = true } }
    }
}

private struct CampaignPlacementCheck: View {
    @ObservedObject var store: CampaignStore
    let card: BannerCampaign
    let arabic: Bool
    @State private var sample = CampaignAudienceSample()
    @State private var expanded = false
    @State private var checking: Task<Void, Never>?
    @State private var explanation: String?

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Text(bc("sampleHint")).font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
            LabeledContent(bc("language"), value: bc(arabic ? "nameArabic" : "nameEnglish"))
            TextField(bc("sampleVersion"), text: $sample.appVersion).keyboardType(.numbersAndPunctuation)
                .environment(\.layoutDirection, .leftToRight)
            // Other eligible banners also determine this banner's position.
            TextField(bc("sampleCity"), text: $sample.city)
            TextField(bc("samplePet"), text: $sample.pet)
            TextField(bc("sampleSegment"), text: $sample.segment)
            Toggle(bc("sampleNew"), isOn: $sample.newUser)
            Button {
                explanation = nil
                let input = sample
                checking = Task { @MainActor in
                    defer { if !Task.isCancelled { checking = nil } }
                    do {
                        let response = try await store.placement(card, sample: input, arabic: arabic)
                        if !Task.isCancelled { explanation = response }
                    } catch {
                        if !Task.isCancelled { explanation = CampaignProblem.message(error) }
                    }
                }
            } label: {
                if checking != nil { ProgressView(bc("checking")) }
                else { Label(bc("sampleCheck"), systemImage: "scope") }
            }
            .buttonStyle(.borderless)
            .disabled(!sample.valid || checking != nil || !store.access.view)
            if let explanation {
                Text(verbatim: explanation).font(AdminType.calloutBold).accessibilityIdentifier("campaign.placement.result")
            }
        } label: {
            Text(bc("sampleTitle")).font(AdminType.headline).frame(minHeight: 44)
        }
        .font(AdminType.body)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onChange(of: store.access) { _, _ in invalidate() }
        .onChange(of: sample) { _, _ in invalidate() }
        .onChange(of: arabic) { _, _ in invalidate() }
        .onChange(of: expanded) { _, _ in invalidate() }
        .onDisappear { invalidate() }
    }

    private func invalidate() {
        checking?.cancel()
        checking = nil
        explanation = nil
    }
}

private struct CampaignConfirmation: View {
    @ObservedObject var store: CampaignStore
    let decision: CampaignDecision
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var acceptedFallback = false
    @State private var failure: String?

    var body: some View {
        Form {
            Section {
                switch decision.command {
                case .archive(let item), .pause(let item), .publish(let item):
                    CampaignRow(card: item, now: Date())
                default: EmptyView()
                }
                Text(decision.description)
                if case .publish(let card) = decision.command, let result = decision.review {
                    LabeledContent(bc("revision"), value: String(result.revision))
                    let route = result.usedFallback ? (card.fallback ?? card.action) : card.action
                    LabeledContent(bc("effectiveRoute"), value: route.kind.title + " · " + route.summary)
                    if result.usedFallback {
                        Label(bc("usingBackup"), systemImage: "exclamationmark.triangle")
                        Toggle(bc("acceptBackup"), isOn: $acceptedFallback)
                    }
                }
            }
            Section {
                TextField(bc("reason"), text: $reason, axis: .vertical).lineLimit(3...6)
            } footer: { Text(bc("reasonHint")) }
            Button(role: decision.destructive ? .destructive : nil) {
                Task {
                    do {
                        try await store.perform(decision.command, reason: reason, review: decision.review)
                        dismiss()
                    } catch {
                        if CampaignProblem.isConflict(error) {
                            await store.refresh()
                            store.notice = CampaignProblem.message(error)
                            dismiss()
                        } else { failure = CampaignProblem.message(error) }
                    }
                }
            } label: {
                if store.saving { ProgressView() } else { Text(decision.command.title).font(.headline) }
            }.disabled(!reason.bcReason || (decision.review?.usedFallback == true && !acceptedFallback))
        }
        .navigationTitle(decision.command.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button(bc("cancel")) { dismiss() } } }
        .disabled(store.saving)
        .interactiveDismissDisabled(store.saving)
        .campaignFailure($failure)
    }
}

extension String {
    var bcReason: Bool { bcTrim.utf16.count >= 3 && bcText(500) }
}
