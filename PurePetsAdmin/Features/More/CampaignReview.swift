// Campaign Studio • lifecycle review, attribution and publishing
import SwiftUI

private struct CampaignDecision: Identifiable {
    let id = UUID()
    let command: CampaignCommand
    let description: String
    var destructive = false
}

struct CampaignReview: View {
    @ObservedObject var store: CampaignStore
    let id: String
    @State private var editor: BannerCampaign?
    @State private var decision: CampaignDecision?
    @State private var arabic = Language.isRTL()
    @State private var metrics: [String: Int]?
    @State private var metricsFailed = false
    @State private var checking = false
    @State private var destinationState: String?

    var body: some View {
        Group {
            if let card = store.cards.first(where: { $0.id == id }) {
                TimelineView(.periodic(from: Date(), by: 15)) { time in
                    let phase = card.phase(at: time.date)
                    List {
                        Section { CampaignPreview(card: card, data: nil, arabic: $arabic) }
                        Section {
                            Label(phase.title, systemImage: phase.symbol).font(.headline)
                            if store.settings?.enabled == false { Text(bc("disabled")).foregroundStyle(.secondary) }
                            if let starts = card.starts { LabeledContent(bc("start"), value: starts.formatted()) }
                            if let ends = card.ends { LabeledContent(bc("end"), value: ends.formatted()) }
                            LabeledContent(bc("position"), value: String(card.position))
                            LabeledContent(bc("priority"), value: String(card.priority))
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
                    destinationState = nil
                    await fetchMetrics()
                }
            } else { ContentUnavailableView(bc("unavailableShort"), systemImage: "photo") }
        }
        .navigationTitle(bc("review"))
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editor) { item in NavigationStack { CampaignComposer(store: store, initial: item) } }
        .sheet(item: $decision) { item in
            NavigationStack { CampaignConfirmation(store: store, decision: item) }
        }
    }

    private func destinations(_ card: BannerCampaign) -> some View {
        Section {
            LabeledContent(card.action.kind.title, value: card.action.summary)
            if card.action.kind == .appLink { LabeledContent(bc("backupURL"), value: card.action.backupURL) }
            if let fallback = card.fallback {
                LabeledContent(bc("fallback") + " · " + fallback.kind.title, value: fallback.summary)
                if fallback.kind == .appLink { LabeledContent(bc("backupURL"), value: fallback.backupURL) }
            }
            if store.access.edit {
                Button {
                    checking = true
                    destinationState = nil
                    Task {
                        defer { checking = false }
                        do {
                            let eligible = try await store.test(card.action)
                            var result = bc(eligible ? "passes" : "fails")
                            if let fallback = card.fallback {
                                let available = try await store.test(fallback)
                                result += "\n" + bc("fallback") + " · " + bc(available ? "passes" : "fails")
                            }
                            if store.cards.contains(card) { destinationState = result }
                        } catch { destinationState = CampaignProblem.message(error) }
                    }
                } label: {
                    if checking { ProgressView() } else { Text(bc("test")) }
                }.disabled(checking)
                if let destinationState { Text(destinationState).font(.subheadline) }
            }
        } header: { Text(bc("destination")) }
    }

    private func audience(_ card: BannerCampaign) -> some View {
        Section {
            LabeledContent(bc("language"), value: card.locales.map { $0 == "ar" ? "العربية" : "English" }.joined(separator: " · "))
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
                        decision = CampaignDecision(command: .publish(card), description: bc("publishHint"))
                    }.accessibilityIdentifier("campaign.publish")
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
                    Button(bc("duplicate")) { editor = card.duplicate(position: store.cards.count + 1) }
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
                ForEach(["railViewed", "cardImpression", "cardTapped", "actionInitiated", "actionFailed"], id: \.self) { key in
                    LabeledContent(bc(key), value: metrics[key]?.formatted() ?? "—")
                }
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

private struct CampaignConfirmation: View {
    @ObservedObject var store: CampaignStore
    let decision: CampaignDecision
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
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
            }
            Section {
                TextField(bc("reason"), text: $reason, axis: .vertical).lineLimit(3...6)
            } footer: { Text(bc("reasonHint")) }
            Button(role: decision.destructive ? .destructive : nil) {
                Task {
                    do {
                        try await store.perform(decision.command, reason: reason)
                        dismiss()
                    } catch { failure = CampaignProblem.message(error) }
                }
            } label: {
                if store.saving { ProgressView() } else { Text(decision.command.title).font(.headline) }
            }.disabled(!reason.bcReason)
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
