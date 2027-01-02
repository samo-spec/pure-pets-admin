// Campaign Studio • management models and wire contract
import Foundation

typealias BannerDocument = [String: Any]

func bc(_ key: String) -> String {
    Language.get("CampaignStudio_" + key, alter: key)
}

extension String {
    var bcTrim: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var bcList: [String] {
        components(separatedBy: CharacterSet(charactersIn: ",،\n"))
            .map(\.bcTrim).filter { !$0.isEmpty }
    }
    func bcMatches(_ pattern: String) -> Bool { range(of: pattern, options: .regularExpression) != nil }
    var bcHTTPS: Bool {
        guard utf16.count <= 2048, !contains(" "), let parts = URLComponents(string: self),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty else { return false }
        return parts.user == nil && parts.password == nil
    }
    var bcNormalized: String { bcTrim.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ") }
    func bcText(_ max: Int, required: Bool = false) -> Bool {
        let normalized = bcNormalized
        return (!required || !normalized.isEmpty) && normalized.utf16.count <= max &&
            !normalized.contains("<") && !normalized.contains(">") &&
            !normalized.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}

extension Dictionary where Key == String, Value == Any {
    func bcString(_ key: String) -> String { self[key] as? String ?? "" }
    func bcMap(_ key: String) -> BannerDocument { self[key] as? BannerDocument ?? [:] }
    func bcStrings(_ key: String) -> [String] { self[key] as? [String] ?? [] }
    func bcInt(_ key: String, _ fallback: Int = 0) -> Int { (self[key] as? NSNumber)?.intValue ?? fallback }
    func bcDate(_ key: String) -> Date? {
        let raw = bcString(key)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = formatter.date(from: raw) { return value }
        if let value = ISO8601DateFormatter().date(from: raw) { return value }
        let stamp = bcMap(key)
        if let seconds = (stamp["_seconds"] ?? stamp["seconds"]) as? NSNumber {
            return Date(timeIntervalSince1970: seconds.doubleValue)
        }
        return nil
    }
}

enum BannerPhase: String, CaseIterable, Identifiable {
    case draft, scheduled, live, paused, expired, archived
    var id: String { rawValue }
    var title: String { bc(rawValue) }
    var symbol: String {
        switch self {
        case .draft: "doc"
        case .scheduled: "calendar"
        case .live: "dot.radiowaves.left.and.right"
        case .paused: "pause.circle"
        case .expired: "clock.badge.xmark"
        case .archived: "archivebox"
        }
    }
}

enum BannerDestination: String, CaseIterable, Identifiable {
    case ad, product, accessory, category, collection, service, screen, whatsapp, web, appLink
    var id: String { rawValue }
    var title: String { bc(rawValue) }
    static let screens = ["pureLens", "marketplace", "offers", "services", "petProfiles", "savedItems"]
}

struct BannerAction: Equatable {
    var kind: BannerDestination = .screen
    var target = ""
    var screen = "marketplace"
    var phone = ""
    var template = ""
    var url = ""
    var backupURL = ""
    init() {}
    init(_ map: BannerDocument) {
        kind = BannerDestination(rawValue: map.bcString("type")) ?? .screen
        target = map.bcString("targetId")
        screen = map.bcString("screenKey")
        phone = map.bcString("phoneNumber")
        template = map.bcString("messageTemplateKey")
        url = map.bcString(kind == .web ? "url" : "universalLink")
        backupURL = map.bcString("fallbackUrl")
    }
    var summary: String {
        switch kind {
        case .screen: bc(screen)
        case .web, .appLink: url
        case .whatsapp: phone + " · " + template
        default: target
        }
    }
    var isValid: Bool {
        switch kind {
        case .screen: BannerDestination.screens.contains(screen)
        case .whatsapp: phone.bcTrim.bcMatches(#"^\+[1-9][0-9]{7,14}$"#) &&
            template.bcMatches(#"^[a-z][a-z0-9._-]{2,79}$"#)
        case .web: url.bcTrim.bcHTTPS
        case .appLink: url.bcTrim.bcHTTPS && backupURL.bcTrim.bcHTTPS
        default: (kind == .category && target.bcTrim.bcMatches(#"^[0-9]{1,2}$"#)) || target.bcTrim.bcMatches(#"^[A-Za-z0-9][A-Za-z0-9:_-]{2,127}$"#)
        }
    }
    var payload: BannerDocument {
        var out: BannerDocument = ["type": kind.rawValue]
        switch kind {
        case .screen: out["screenKey"] = screen
        case .whatsapp:
            out["phoneNumber"] = phone.bcTrim
            out["messageTemplateKey"] = template
        case .web: out["url"] = url.bcTrim
        case .appLink:
            out["universalLink"] = url.bcTrim
            out["fallbackUrl"] = backupURL.bcTrim
        default: out["targetId"] = target.bcTrim
        }
        return out
    }
}

struct BannerCopy: Equatable {
    var eyebrow = ""
    var title = ""
    var subtitle = ""
    var cta = ""
    var accessibility = ""
    var alt = ""
    init() {}
    init(_ map: BannerDocument, alt: String) {
        eyebrow = map.bcString("eyebrow")
        title = map.bcString("title")
        subtitle = map.bcString("subtitle")
        cta = map.bcString("cta")
        accessibility = map.bcString("accessibilityLabel")
        self.alt = alt
    }
    var payload: BannerDocument {
        ["eyebrow": eyebrow.bcTrim, "title": title.bcTrim, "subtitle": subtitle.bcTrim,
         "cta": cta.bcTrim, "accessibilityLabel": accessibility.bcTrim]
    }
    var spokenSummary: String {
        let primary = accessibility.bcTrim.isEmpty ? [title, subtitle] : [accessibility]
        var lines: [String] = []
        for line in (primary + [alt, cta]).map(\.bcTrim) where !line.isEmpty && !lines.contains(line) {
            lines.append(line)
        }
        return lines.joined(separator: ". ")
    }
    // The save guard, first-error shortcut and field hints share the same limits.
    enum Field: String, CaseIterable {
        case title, cta, accessibility, alt, eyebrow, subtitle

        var path: WritableKeyPath<BannerCopy, String> {
            switch self {
            case .title: \.title
            case .cta: \.cta
            case .accessibility: \.accessibility
            case .alt: \.alt
            case .eyebrow: \.eyebrow
            case .subtitle: \.subtitle
            }
        }

        var limit: Int {
            switch self {
            case .title: 110
            case .cta: 48
            case .accessibility, .alt: 180
            case .eyebrow: 72
            case .subtitle: 220
            }
        }

        var isRequired: Bool { self != .eyebrow && self != .subtitle }
    }

    func firstIssue(required: Bool) -> Field? {
        Field.allCases.first { field in
            !self[keyPath: field.path].bcText(field.limit, required: required && field.isRequired)
        }
    }

    func valid(required: Bool) -> Bool { firstIssue(required: required) == nil }
}

// An older listCampaignCards endpoint returns a library. Never interpret that
// response, a missing field, or a different language as zero eligible banners.
struct HomeCampaignPreview {
    struct Item: Identifiable {
        let id: String
        let copy: BannerCopy
        let image: URL
    }

    let placement: String
    let items: [Item]
    let exclusions: [String]
    let revalidateAt: Date?

    init(_ response: BannerDocument, arabic: Bool) throws {
        let placement = response.bcString("homePlacement")
        guard response["homePreviewVersion"] as? Int == 1,
              response.bcString("locale") == (arabic ? "ar" : "en"),
              ["visible", "hidden", "unknown"].contains(placement),
              let rows = response["items"] as? [BannerDocument], rows.count <= 10,
              response["eligibleCount"] as? Int == rows.count,
              response["visibleCount"] as? Int == (placement == "visible" ? rows.count : 0),
              let reasons = response["exclusions"] as? [String],
              Set(reasons).count == reasons.count, Set(reasons).isSubset(of: CampaignAudienceSample.reasons),
              rows.isEmpty || reasons.isEmpty
        else { throw CampaignProblem.rejected }

        var seen = Set<String>()
        var boundary = response.bcDate("revalidateAt")
        if let raw = response["revalidateAt"], !(raw is NSNull), boundary == nil { throw CampaignProblem.rejected }
        items = try rows.map { row in
            let id = row.bcString("id")
            let url = row.bcString("imageUrl")
            let copy = BannerCopy(row, alt: row.bcString("alt"))
            guard !id.isEmpty, seen.insert(id).inserted, url.bcHTTPS, let image = URL(string: url),
                  !copy.title.bcTrim.isEmpty else { throw CampaignProblem.rejected }
            if let end = row.bcDate("endsAt") {
                boundary = min(boundary ?? end, end)
            } else if let raw = row["endsAt"], !(raw is NSNull) { throw CampaignProblem.rejected }
            return Item(id: id, copy: copy, image: image)
        }
        self.placement = placement
        exclusions = reasons
        revalidateAt = boundary
    }
}

// Keep legacy visibility, artwork URLs, schedules and publication identity out
// of new drafts. A phone call has no Campaign Studio equivalent.
struct CampaignImportCandidate: Identifiable {
    let groupID: String
    let sourceID: String
    let draft: BannerCampaign
    let hasSourceArtwork: Bool
    var id: String { draft.id }

    init(_ item: BannerDocument, groupID: String, position: Int) {
        self.groupID = groupID
        sourceID = item.bcString("ChildsPannerID").isEmpty ? item.bcString("ChildBannerID") : item.bcString("ChildsPannerID")
        hasSourceArtwork = item.bcString("backgroundImageURL").bcHTTPS || item.bcString("sampleImageURL").bcHTTPS
        var copy = BannerCampaign()
        copy.ar.title = item.bcString("titleTextAr")
        copy.ar.subtitle = item.bcString("descTextAr")
        copy.en.title = item.bcString("titleTextEn")
        copy.en.subtitle = item.bcString("descTextEn")
        copy.position = position
        copy.action.screen = ""
        let target = item.bcString("pannerOnTapValue").bcTrim
        if let code = item["pannerOnTapAction"] as? NSNumber, CFGetTypeID(code) != CFBooleanGetTypeID() {
            switch code.doubleValue {
            case 0: copy.action.kind = .accessory; copy.action.target = target
            case 1: copy.action.kind = .ad; copy.action.target = target
            case 2: copy.action.kind = .web; copy.action.url = target
            case 4: copy.action.kind = .whatsapp; copy.action.phone = target
            default: break
            }
        }
        draft = copy
    }
}

enum CampaignDraftIssue: Equatable {
    case artwork, languages, copy(arabic: Bool, field: BannerCopy.Field)
    case destination, fallback, dates, versions, audience

    var message: String {
        switch self {
        case .artwork: bc("needArt")
        case .languages: bc("languageRequired")
        case .copy(let arabic, _): bc(arabic ? "checkAR" : "checkEN")
        case .destination, .fallback: bc("checkDestination")
        case .dates: bc("checkDates")
        case .versions: bc("checkVersion")
        case .audience: bc("checkAudience")
        }
    }
}

struct BannerCampaign: Identifiable, Equatable {
    var id = "campaign_" + UUID().uuidString.replacingOccurrences(of: "-", with: "")
    var status: BannerPhase = .draft
    var revision = 0
    var editor = ""
    var position = 1
    var priority = 100
    var ar = BannerCopy()
    var en = BannerCopy()
    var assetID = ""
    var imageURL: URL?
    var action = BannerAction()
    var fallback: BannerAction?
    var starts: Date?
    var ends: Date?
    var minVersion = ""
    var maxVersion = ""
    var arabic = true
    var english = true
    var pets = ""
    var cities = ""
    var segments = ""
    var newOnly = false

    init() {}
    init?(_ doc: BannerDocument) {
        guard !doc.bcString("id").isEmpty,
              let phase = BannerPhase(rawValue: doc.bcString("status")),
              phase != .expired, doc.bcString("surfaceKey") == "marketplace.promoRail",
              BannerDestination(rawValue: doc.bcMap("action").bcString("type")) != nil else { return nil }
        id = doc.bcString("id")
        status = phase
        revision = max(1, doc.bcInt("revision"))
        editor = doc.bcString("draftEditedBy").bcTrim
        if editor.isEmpty { editor = doc.bcString("updatedBy").bcTrim }
        position = doc.bcInt("position", 1)
        priority = doc.bcInt("priority", 100)
        let content = doc.bcMap("content"), media = doc.bcMap("media"), alt = media.bcMap("alt")
        ar = BannerCopy(content.bcMap("ar"), alt: alt.bcString("ar"))
        en = BannerCopy(content.bcMap("en"), alt: alt.bcString("en"))
        assetID = media.bcString("assetId")
        if media.bcString("imageUrl").bcHTTPS { imageURL = URL(string: media.bcString("imageUrl")) }
        action = BannerAction(doc.bcMap("action"))
        if let backup = doc.bcMap("action")["fallback"] as? BannerDocument {
            guard BannerDestination(rawValue: backup.bcString("type")) != nil else { return nil }
            fallback = BannerAction(backup)
        }
        let period = doc.bcMap("availability")
        starts = period.bcDate("startsAt")
        ends = period.bcDate("endsAt")
        minVersion = period.bcString("minAppVersion")
        maxVersion = period.bcString("maxAppVersion")
        let target = doc.bcMap("targeting"), languages = target.bcStrings("locales")
        arabic = languages.isEmpty || languages.contains("ar")
        english = languages.isEmpty || languages.contains("en")
        pets = target.bcStrings("petTypes").joined(separator: ", ")
        cities = target.bcStrings("cities").joined(separator: ", ")
        segments = target.bcStrings("userSegments").joined(separator: ", ")
        newOnly = target["newUsersOnly"] as? Bool == true
    }
    func phase(at now: Date) -> BannerPhase {
        if status == .archived { return .archived }
        if let ends, ends <= now { return .expired }
        if status == .draft || status == .paused { return status }
        if let starts, starts > now { return .scheduled }
        return .live
    }
    var title: String {
        let values = Language.isRTL() ? [ar.title, en.title] : [en.title, ar.title]
        return values.first(where: { !$0.bcTrim.isEmpty }) ?? id
    }
    var locales: [String] { (arabic ? ["ar"] : []) + (english ? ["en"] : []) }
    var editable: Bool { [.draft, .paused].contains(status) || (status == .scheduled && starts.map { $0 > Date() } == true) }
    func duplicate(position: Int) -> Self {
        var copy = self
        copy.id = BannerCampaign().id
        copy.revision = 0
        copy.status = .draft
        copy.editor = ""
        copy.position = position
        if let ends, ends <= Date() { copy.starts = nil; copy.ends = nil }
        return copy
    }
    func issue(hasPhoto: Bool) -> String? { firstIssue(hasPhoto: hasPhoto)?.message }

    func firstIssue(hasPhoto: Bool, prefersArabic: Bool = true) -> CampaignDraftIssue? {
        if !hasPhoto && assetID.isEmpty { return .artwork }
        if !arabic && !english { return .languages }
        for isArabic in [prefersArabic, !prefersArabic] {
            let copy = isArabic ? ar : en
            if let field = copy.firstIssue(required: isArabic ? arabic : english) {
                return .copy(arabic: isArabic, field: field)
            }
        }
        if !action.isValid { return .destination }
        if fallback?.isValid == false { return .fallback }
        if let ends, ends <= (starts ?? Date()) || ends <= Date() { return .dates }
        let pattern = #"^[0-9]+(?:\.[0-9]+){0,3}(?:-[0-9A-Za-z.-]+)?$"#
        for version in [minVersion.bcTrim, maxVersion.bcTrim] where !version.isEmpty {
            if version.utf16.count > 40 || !version.bcMatches(pattern) { return .versions }
        }
        func parts(_ value: String) -> [Int] {
            let base = value.bcTrim.prefix { $0 != "-" }
            let values = base.split(separator: ".").map { Int($0) ?? Int.max }
            return values + Array(repeating: 0, count: max(0, 4 - values.count))
        }
        if !minVersion.bcTrim.isEmpty && !maxVersion.bcTrim.isEmpty &&
            parts(maxVersion).lexicographicallyPrecedes(parts(minVersion)) { return .versions }
        for (items, count, size) in [(pets.bcList,20,80), (cities.bcList,50,120), (segments.bcList,20,80)] {
            if items.count > count || items.contains(where: { !$0.bcText(size) }) { return .audience }
        }
        return nil
    }
    var payload: BannerDocument {
        var destination = action.payload
        if let fallback { destination["fallback"] = fallback.payload }
        var availability: BannerDocument = ["platforms": ["ios"], "minAppVersion": minVersion.bcTrim,
                                             "maxAppVersion": maxVersion.bcTrim]
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        availability["startsAt"] = starts.map { formatter.string(from: $0) }
        availability["endsAt"] = ends.map { formatter.string(from: $0) }
        let audience: BannerDocument = ["locales": locales, "cities": cities.bcList, "petTypes": pets.bcList,
                                         "userSegments": segments.bcList, "newUsersOnly": newOnly]
        return ["id": id, "surfaceKey": "marketplace.promoRail", "position": position, "priority": priority,
                "content": ["ar": ar.payload, "en": en.payload],
                "media": ["assetId": assetID, "alt": ["ar": ar.alt.bcTrim, "en": en.alt.bcTrim]] as BannerDocument,
                "action": destination, "availability": availability, "targeting": audience]
    }
}

struct CampaignTemplate: Identifiable, Equatable {
    let id = UUID()
    var key = ""
    var text = ""
}

struct BannerSettings: Equatable {
    var revision = 0
    var enabled = true
    var limit = 10
    var interval = 6
    var loops = true
    var arabic = true
    var english = true
    var domains = ""
    var templates: [CampaignTemplate] = []
    init() {}
    init(_ doc: BannerDocument) {
        let surface = doc.bcMap("surface"), settings = doc.bcMap("settings")
        revision = settings.bcInt("revision")
        enabled = surface["enabled"] as? Bool ?? true
        limit = surface.bcInt("maxItems", 10)
        interval = surface.bcInt("autoAdvanceSeconds", 6)
        loops = surface["loopEnabled"] as? Bool ?? true
        let locales = surface.bcStrings("supportedLocales")
        arabic = locales.isEmpty || locales.contains("ar")
        english = locales.isEmpty || locales.contains("en")
        domains = settings.bcStrings("approvedExternalDomains").joined(separator: ", ")
        let all = settings.bcMap("whatsappMessageTemplates")
        templates = all.keys.sorted().map { CampaignTemplate(key: $0, text: all.bcString($0)) }
    }
    var valid: Bool {
        (arabic || english) && domains.bcList.allSatisfy { $0.utf16.count <= 255 && $0.lowercased().bcMatches(#"^[a-z0-9.-]+\.[a-z]{2,63}$"#) } &&
        Set(templates.map(\.key)).count == templates.count &&
        templates.allSatisfy { $0.key.bcMatches(#"^[a-z][a-z0-9._-]{2,79}$"#) && $0.text.bcText(400, required: true) }
    }
    var payload: BannerDocument {
        let locales = (arabic ? ["ar"] : []) + (english ? ["en"] : [])
        let surface: BannerDocument = ["enabled": enabled, "maxItems": limit, "autoAdvanceSeconds": interval,
                                       "loopEnabled": loops, "supportedLocales": locales, "supportedPlatforms": ["ios"]]
        return ["expectedRevision": revision, "surface": surface, "approvedExternalDomains": domains.bcList,
                "whatsappMessageTemplates": Dictionary(templates.map { ($0.key, $0.text.bcTrim) },
                                                       uniquingKeysWith: { first, _ in first })]
    }
}
