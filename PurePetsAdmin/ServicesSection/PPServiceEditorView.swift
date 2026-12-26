//
//  PPServiceEditorView.swift
//  PurePetsAdmin
//
//  Created by Antigravity on 11/09/2026.
//  First-Principles Category-Defining Service Creative Studio & Campaign Command Center.
//  Tailored separately for iPhone (Mobile Tactile Studio) and iPad (Desktop-Class Split Studio).
//

import SwiftUI
import PhotosUI
import UIKit
import Firebase
import FirebaseAuth
import FirebaseFirestore

// MARK: - Species Preset Model

public struct PPServiceSpeciesPreset: Identifiable, Hashable, Sendable {
    public let id: Int
    public let nameAr: String
    public let nameEn: String
    public let iconName: String
    public let badgeColor: Color

    public static let canonicalPresets: [PPServiceSpeciesPreset] = [
        PPServiceSpeciesPreset(id: 6, nameAr: "كلاب", nameEn: "Dogs", iconName: "dog.fill", badgeColor: Color.orange),
        PPServiceSpeciesPreset(id: 5, nameAr: "قطط", nameEn: "Cats", iconName: "cat.fill", badgeColor: Color.purple),
        PPServiceSpeciesPreset(id: 1, nameAr: "طيور", nameEn: "Birds", iconName: "bird.fill", badgeColor: Color.blue),
        PPServiceSpeciesPreset(id: 3, nameAr: "خيول", nameEn: "Horses", iconName: "hare.fill", badgeColor: Color.brown),
        PPServiceSpeciesPreset(id: 11, nameAr: "صقور", nameEn: "Falcons", iconName: "shield.fill", badgeColor: Color.teal),
        PPServiceSpeciesPreset(id: 2, nameAr: "إبل", nameEn: "Camels", iconName: "sun.max.fill", badgeColor: Color(red: 0.85, green: 0.55, blue: 0.2)),
        PPServiceSpeciesPreset(id: 4, nameAr: "أغنام", nameEn: "Sheep", iconName: "leaf.fill", badgeColor: Color.green),
        PPServiceSpeciesPreset(id: 7, nameAr: "أسماك", nameEn: "Fish", iconName: "fish.fill", badgeColor: Color.cyan),
        PPServiceSpeciesPreset(id: 8, nameAr: "أرانب", nameEn: "Rabbits", iconName: "pawprint.fill", badgeColor: Color.pink),
        PPServiceSpeciesPreset(id: 13, nameAr: "قوارض", nameEn: "Rodents", iconName: "circle.grid.2x1.fill", badgeColor: Color.indigo),
        PPServiceSpeciesPreset(id: 10, nameAr: "غزلان", nameEn: "Gazelles", iconName: "sparkles", badgeColor: Color.mint),
        PPServiceSpeciesPreset(id: 9, nameAr: "قرود", nameEn: "Monkeys", iconName: "face.smiling", badgeColor: Color.yellow)
    ]

    public static var presets: [PPServiceSpeciesPreset] {
        return [
            PPServiceSpeciesPreset(id: 0, nameAr: "جميع الحيوانات", nameEn: "All Animals", iconName: "pawprint.fill", badgeColor: Color(uiColor: .ppPrimary))
        ] + canonicalPresets
    }

    public func localizedName() -> String {
        return Language.isRTL() ? nameAr : nameEn
    }
}

// MARK: - Curated Service Specialty Preset

public struct PPServiceSpecialtyPreset: Identifiable, Hashable, Sendable {
    public let id: String
    public let nameAr: String
    public let nameEn: String
    public let iconName: String
    public let color: Color

    public static let curated: [PPServiceSpecialtyPreset] = [
        PPServiceSpecialtyPreset(id: "training", nameAr: "تدريب وتعديل سلوك", nameEn: "Training & Behavior", iconName: "graduationcap.fill", color: .indigo),
        PPServiceSpecialtyPreset(id: "grooming", nameAr: "حلاقة وعناية متكاملة", nameEn: "Full Grooming & Spa", iconName: "scissors", color: .purple),
        PPServiceSpecialtyPreset(id: "bathing", nameAr: "استحمام وتنظيف", nameEn: "Bathing & Hygiene", iconName: "drop.fill", color: .cyan),
        PPServiceSpecialtyPreset(id: "hotel", nameAr: "فندقة واستضافة", nameEn: "Boarding & Hotel", iconName: "house.fill", color: .orange),
        PPServiceSpecialtyPreset(id: "walking", nameAr: "مشاوير وتمشية", nameEn: "Walking & Exercise", iconName: "figure.walk", color: .green),
        PPServiceSpecialtyPreset(id: "vet_care", nameAr: "رعاية وفحص صحي", nameEn: "Health Check & Care", iconName: "cross.case.fill", color: .red),
        PPServiceSpecialtyPreset(id: "nails_ears", nameAr: "قص أظافر وتنظيف أذن", nameEn: "Nails & Ear Cleaning", iconName: "hand.raised.fill", color: .pink),
        PPServiceSpecialtyPreset(id: "taxi", nameAr: "توصيل واستلام", nameEn: "Pet Taxi & Transport", iconName: "car.fill", color: .blue),
        PPServiceSpecialtyPreset(id: "nutrition", nameAr: "تغذية واستشارات", nameEn: "Diet & Nutrition", iconName: "leaf.fill", color: .mint)
    ]

    public func localizedName() -> String {
        return Language.isRTL() ? nameAr : nameEn
    }
}

// MARK: - PPServiceType Extension

extension PPServiceType {
    public var localizedTitle: String {
        switch self {
        case .training:
            return Language.get("Service_Type_Training", alter: "تدريب الحيوانات")
        case .grooming:
            return Language.get("Service_Type_Grooming", alter: "حلاقة وعناية")
        @unknown default:
            return Language.get("Service_Field_Type", alter: "خدمة")
        }
    }
}

// MARK: - Public listing information

// This nested map passes through adminServiceCommand's existing extras field.
// Missing keys mean unspecified. Do not derive package contents from discovery tags.
private struct PPServiceDetailsDraft {
    static let key = "serviceDetailsV1"
    static let units = ["session", "animal", "package"]
    static let modes = ["home", "onsite", "online"]
    static let days = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]

    struct Question: Identifiable {
        let id = UUID()
        var question = ""
        var answer = ""
    }

    var duration = ""
    var unit = ""
    var modes: [String] = []
    var area = ""
    var included = ""
    var days: [String] = []
    var hours = ""
    var ages = ""
    var sizes = ""
    var preparation = ""
    var experience = ""
    var cancellation = ""
    var faqs: [Question] = []
    var photos: [String] = []
    private var preserved: [String: Any]

    init(_ source: [String: Any] = [:]) {
        preserved = source
        if let number = source["durationMinutes"] as? NSNumber,
           CFGetTypeID(number) != CFBooleanGetTypeID(),
           let minutes = source["durationMinutes"] as? Int, minutes > 0 {
            duration = String(minutes)
        }
        unit = source["unit"] as? String ?? ""
        modes = source["modes"] as? [String] ?? []
        area = source["area"] as? String ?? ""
        included = (source["included"] as? [String] ?? []).joined(separator: "\n")
        days = source["days"] as? [String] ?? []
        hours = source["hours"] as? String ?? ""
        ages = source["ages"] as? String ?? ""
        sizes = source["sizes"] as? String ?? ""
        preparation = source["preparation"] as? String ?? ""
        experience = source["experience"] as? String ?? ""
        cancellation = source["cancellation"] as? String ?? ""
        photos = source["photos"] as? [String] ?? []
        faqs = (source["faqs"] as? [[String: Any]] ?? []).map {
            Question(question: $0["question"] as? String ?? "", answer: $0["answer"] as? String ?? "")
        }
    }

    private func clean(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var minutes: Int? {
        let raw = clean(duration)
        guard !raw.isEmpty, raw.allSatisfy({ $0.isNumber && ($0.wholeNumberValue ?? 10) < 10 }) else { return nil }
        return Int(raw.compactMap(\.wholeNumberValue).map(String.init).joined())
    }

    var problem: String? {
        if !clean(duration).isEmpty && (minutes ?? 0) <= 0 { return "ppsvc_bad_duration" }
        let values = [area, hours, ages, sizes, preparation, experience, cancellation]
            + faqs.flatMap { [$0.question, $0.answer] } + included.components(separatedBy: .newlines)
        if values.contains(where: { $0.utf16.count > 8000 }) { return "ppsvc_data_limit" }
        if faqs.contains(where: { clean($0.question).isEmpty != clean($0.answer).isEmpty }) {
            return "ppsvc_bad_faq"
        }
        if included.components(separatedBy: .newlines).map(clean).filter({ !$0.isEmpty }).count > 100 {
            return "ppsvc_too_many"
        }
        return nil
    }

    var fields: [String: Any] {
        var result = preserved
        for key in ["durationMinutes", "unit", "modes", "area", "included", "days", "hours",
                    "ages", "sizes", "preparation", "experience", "cancellation", "faqs", "photos"] {
            result.removeValue(forKey: key)
        }
        if let minutes { result["durationMinutes"] = minutes }
        for (key, raw) in ["unit": unit, "area": area, "hours": hours, "ages": ages, "sizes": sizes,
                          "preparation": preparation, "experience": experience, "cancellation": cancellation] {
            let value = clean(raw)
            if !value.isEmpty { result[key] = value }
        }
        let items = included.components(separatedBy: .newlines).map(clean).filter { !$0.isEmpty }
        for (key, values) in ["modes": modes, "days": days, "included": items, "photos": photos] where !values.isEmpty {
            result[key] = values
        }
        let pairs = faqs.filter { !clean($0.question).isEmpty && !clean($0.answer).isEmpty }
            .map { ["question": clean($0.question), "answer": clean($0.answer)] }
        if !pairs.isEmpty { result["faqs"] = pairs }
        return result
    }
}

// MARK: - View Model

@MainActor
public final class PPServiceEditorViewModel: ObservableObject {
    public let originalService: PPServiceModel?
    public let isEditing: Bool
    private let submissionServiceID = UUID().uuidString
    public let onDismiss: @Sendable () -> Void
    public let onSuccess: @Sendable () -> Void

    // Core Proposition Fields
    @Published public var title: String = ""
    @Published public var serviceDescription: String = ""
    @Published public var priceText: String = ""
    @Published public var serviceType: PPServiceType = .training

    // Classification & Taxonomy (Apex Multi-Category Engine)
    @Published public var isAllCategories: Bool = false
    @Published public var selectedSpeciesIDs: Set<Int> = []
    @Published public var selectedCategories: [String] = []
    @Published public var customCategoryInput: String = ""
    @Published public var selectedSpeciesID: Int = 0 // backward compatibility
    @Published public var category: String = ""
    @Published public var categoryID: String = ""

    // Availability & Scheduling
    @Published public var hasAvailableDate: Bool = false
    @Published public var availableDate: Date = Date()
    @Published public var creationDate: Date = Date()

    // Media
    @Published public var existingImageURL: String = ""
    @Published public var selectedImage: UIImage? = nil
    @Published public var blurHash: String = ""

    @Published fileprivate var customerDetails = PPServiceDetailsDraft()
    @Published fileprivate var galleryImages: [UIImage] = []
    @Published fileprivate var isPreparingPhoto = false

    fileprivate func addGalleryPhoto(_ image: UIImage) {
        guard !isSubmitting, customerDetails.photos.count + galleryImages.count < 5 else { return }
        galleryImages.append(image)
    }

    // Governance & Advanced
    @Published public var ownerID: String = ""
    @Published public var auditNote: String = ""
    @Published public var extraJSONText: String = ""

    // UI & Validation States
    @Published public var isSubmitting: Bool = false
    @Published public var errorMessage: String? = nil
    @Published public var showImagePicker: Bool = false
    @Published public var isCamera: Bool = false
    @Published public var previewDeviceMode: Int = 0 // 0: iPhone Card, 1: iPad Sheet
    @Published public var isGovernanceDrawerExpanded: Bool = false

    public init(
        service: PPServiceModel?,
        onDismiss: @escaping @Sendable () -> Void,
        onSuccess: @escaping @Sendable () -> Void
    ) {
        self.originalService = service
        self.isEditing = (service != nil)
        self.onDismiss = onDismiss
        self.onSuccess = onSuccess

        if let s = service {
            self.title = s.title ?? ""
            self.serviceDescription = s.serviceDescriptionText ?? ""
            self.priceText = s.price > 0 ? String(format: "%.2f", s.price) : ""
            self.serviceType = s.type
            
            // Decode multi-category species
            self.isAllCategories = s.isAllCategories || (s.petMainKindID == 0 && (s.petMainCategoryIDs == nil || s.petMainCategoryIDs?.isEmpty == true))
            var speciesSet = Set<Int>()
            if let ids = s.petMainCategoryIDs, !ids.isEmpty {
                for idNum in ids {
                    let val = idNum.intValue
                    if val > 0 { speciesSet.insert(val) }
                }
            } else if s.petMainKindID > 0 {
                speciesSet.insert(Int(s.petMainKindID))
            }
            self.selectedSpeciesIDs = speciesSet
            self.selectedSpeciesID = speciesSet.sorted().first ?? Int(s.petMainKindID)

            // Decode multi-category specialties
            var cats: [String] = []
            if let targetCats = s.targetCategories {
                for cat in targetCats {
                    let trimmed = cat.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { cats.append(trimmed) }
                }
            }
            if cats.isEmpty, let modelCats = s.categories {
                for cat in modelCats {
                    let trimmed = cat.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { cats.append(trimmed) }
                }
            }
            if cats.isEmpty {
                let trimmed = s.category.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { cats.append(trimmed) }
            }
            self.selectedCategories = cats
            self.category = cats.first ?? s.category
            self.categoryID = s.categoryID

            if let ad = s.availableDate {
                self.hasAvailableDate = true
                self.availableDate = ad
            }
            self.creationDate = s.timestamp ?? s.createdAt ?? Date()
            self.existingImageURL = s.imageURL
            self.blurHash = s.blurHash
            self.ownerID = s.serviceOwnerID
            var extras = s.extraFields
            if let details = extras.removeValue(forKey: PPServiceDetailsDraft.key) as? [String: Any] {
                self.customerDetails = PPServiceDetailsDraft(details)
            }
            self.extraJSONText = PPServiceEditorViewModel.prettyJSON(from: extras)
        } else {
            self.ownerID = PPServiceOfficialOwnerID
            self.creationDate = Date()
            self.isAllCategories = true
            self.selectedSpeciesIDs = []
            self.selectedSpeciesID = 0
            self.selectedCategories = [Language.isRTL() ? "تدريب وتعديل سلوك" : "Training & Behavior"]
            self.category = self.selectedCategories.first ?? ""
            self.categoryID = "training"
        }
    }

    public var targetSpeciesSummary: String {
        if isAllCategories {
            return Language.isRTL() ? "جميع أنواع الحيوانات (شامل)" : "All Animals (Universal Scope)"
        }
        let matched = PPServiceSpeciesPreset.canonicalPresets.filter { selectedSpeciesIDs.contains($0.id) }
        if matched.isEmpty {
            return Language.isRTL() ? "جميع الحيوانات" : "All Animals"
        }
        return matched.map { $0.localizedName() }.joined(separator: " • ")
    }

    public var targetCategoriesSummary: String {
        let clean = selectedCategories.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        if clean.isEmpty {
            return category.isEmpty ? (Language.isRTL() ? "خدمات عامة" : "General Services") : category
        }
        return clean.joined(separator: " • ")
    }

    public func toggleAllCategories() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            isAllCategories.toggle()
            if isAllCategories {
                // In universal mode, specific species are covered globally
            } else if selectedSpeciesIDs.isEmpty {
                selectedSpeciesIDs = [6, 5] // default dogs and cats
                selectedSpeciesID = 6
            }
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    public func toggleSpecies(_ id: Int) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            if isAllCategories {
                isAllCategories = false
            }
            if selectedSpeciesIDs.contains(id) {
                selectedSpeciesIDs.remove(id)
                if selectedSpeciesIDs.isEmpty {
                    isAllCategories = true
                }
            } else {
                selectedSpeciesIDs.insert(id)
            }
            selectedSpeciesID = selectedSpeciesIDs.sorted().first ?? 0
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func selectAllSpecies() {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            isAllCategories = true
            selectedSpeciesIDs.removeAll()
            selectedSpeciesID = 0
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    public func toggleCategory(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            if let idx = selectedCategories.firstIndex(of: trimmed) {
                if selectedCategories.count > 1 {
                    selectedCategories.remove(at: idx)
                }
            } else {
                selectedCategories.append(trimmed)
            }
            category = selectedCategories.first ?? (Language.isRTL() ? "خدمات عامة" : "General Services")
            categoryID = category.lowercased().replacingOccurrences(of: " ", with: "_")
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func addCustomCategory() {
        let trimmed = customCategoryInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !selectedCategories.contains(trimmed) {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                selectedCategories.append(trimmed)
                category = selectedCategories.first ?? trimmed
                categoryID = category.lowercased().replacingOccurrences(of: " ", with: "_")
                customCategoryInput = ""
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } else {
            customCategoryInput = ""
        }
    }

    public func removeCategory(_ name: String) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
            selectedCategories.removeAll(where: { $0 == name })
            if selectedCategories.isEmpty {
                let fallback = Language.isRTL() ? "خدمات عامة" : "General Services"
                selectedCategories.append(fallback)
            }
            category = selectedCategories.first ?? ""
            categoryID = category.lowercased().replacingOccurrences(of: " ", with: "_")
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public var parsedPrice: Double {
        let cleaned = priceText.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespacesAndNewlines)
        return Double(cleaned) ?? 0.0
    }

    public var validationErrors: [String] {
        var errors: [String] = []
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(Language.get("Service_Error_TitleRequired", alter: "عنوان الخدمة مطلوب"))
        }
        if serviceDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(Language.get("Service_Error_DescriptionRequired", alter: "وصف الخدمة مطلوب"))
        }
        if !parsedPrice.isFinite || parsedPrice <= 0 {
            errors.append(Language.get("Service_Error_InvalidPrice", alter: "السعر يجب أن يكون أكبر من صفر"))
        }
        if ownerID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(Language.get("Service_Error_OwnerRequired", alter: "معرّف المالك مطلوب"))
        }
        if let problem = customerDetails.problem {
            errors.append(Language.get(problem, alter: ""))
        }
        if isPreparingPhoto {
            errors.append(Language.get("ppsvc_preparing", alter: ""))
        }
        return errors
    }

    public var isValid: Bool {
        return validationErrors.isEmpty
    }

    public func adjustPrice(by delta: Double) {
        let current = parsedPrice
        let newPrice = max(0, current + delta)
        priceText = String(format: "%.2f", newPrice)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    public func setPrice(_ value: Double) {
        priceText = value > 0 ? String(format: "%.2f", value) : ""
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    public func save() {
        guard !isSubmitting else { return }
        guard isValid else {
            errorMessage = validationErrors.first
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            return
        }

        // Validate JSON if provided
        var parsedExtras: [String: Any]? = nil
        let trimmedJSON = extraJSONText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedJSON.isEmpty {
            guard let data = trimmedJSON.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data, options: []),
                  let dict = obj as? [String: Any] else {
                errorMessage = Language.get("Service_Error_ExtraJSONInvalid", alter: "يجب أن تكون الحقول الإضافية نص JSON صالحاً")
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                return
            }
            parsedExtras = dict
        }

        isSubmitting = true
        errorMessage = nil

        let model = originalService?.copy() as? PPServiceModel ?? PPServiceModel()
        if !isEditing { model.serviceID = submissionServiceID }
        model.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        model.serviceDescriptionText = serviceDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        model.price = parsedPrice
        model.type = serviceType
        model.isAllCategories = isAllCategories
        if isAllCategories {
            model.petMainCategoryIDs = [0]
            model.petMainKindID = 0
            selectedSpeciesID = 0
        } else {
            let sortedSpecies = Array(selectedSpeciesIDs).sorted()
            model.petMainCategoryIDs = sortedSpecies.map { NSNumber(value: $0) }
            model.petMainKindID = sortedSpecies.first ?? 0
            selectedSpeciesID = model.petMainKindID
        }

        let cleanCats = selectedCategories.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        let primaryCat = cleanCats.first ?? (Language.isRTL() ? "خدمات عامة" : "General Services")
        model.categories = cleanCats
        model.targetCategories = cleanCats
        model.category = primaryCat
        model.categoryID = primaryCat.lowercased().replacingOccurrences(of: " ", with: "_")
        model.categoryIDs = cleanCats.map { $0.lowercased().replacingOccurrences(of: " ", with: "_") }
        model.availableDate = hasAvailableDate ? availableDate : nil
        model.timestamp = creationDate
        model.serviceOwnerID = ownerID.trimmingCharacters(in: .whitespacesAndNewlines)
        model.imageURL = existingImageURL
        model.blurHash = blurHash
        var extras = parsedExtras ?? originalService?.extraFields ?? [:]
        // The form owns this key. Revision checks always use the original record.
        extras["adminRevision"] = originalService?.extraFields["adminRevision"]
        let fields = customerDetails.fields
        if !fields.isEmpty || originalService?.extraFields[PPServiceDetailsDraft.key] != nil {
            // An explicit empty map clears previously saved details on merge.
            extras[PPServiceDetailsDraft.key] = fields
        } else {
            extras.removeValue(forKey: PPServiceDetailsDraft.key)
        }
        model.extraFields = extras

        let note = auditNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let noteToPass = note.isEmpty ? nil : note

        let completion: @Sendable (Error?) -> Void = { [weak self] error in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.isSubmitting = false
                if let error = error {
                    self.errorMessage = error.localizedDescription
                    UINotificationFeedbackGenerator().notificationOccurred(.error)
                } else {
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                    self.onSuccess()
                }
            }
        }

        PPServiceManager.shared().saveService(
            model, editing: isEditing, image: selectedImage, galleryImages: galleryImages,
            auditNote: noteToPass, completion: completion
        )
    }

    private static func sanitizeValueForJSON(_ value: Any) -> Any {
        if let dict = value as? [String: Any] {
            var sanitized: [String: Any] = [:]
            for (k, v) in dict {
                sanitized[k] = sanitizeValueForJSON(v)
            }
            return sanitized
        } else if let arr = value as? [Any] {
            return arr.map { sanitizeValueForJSON($0) }
        } else if let date = value as? Date {
            return ISO8601DateFormatter().string(from: date)
        } else if let timestamp = value as? Timestamp {
            return ISO8601DateFormatter().string(from: timestamp.dateValue())
        } else if let geopoint = value as? GeoPoint {
            return ["latitude": geopoint.latitude, "longitude": geopoint.longitude]
        } else if let docRef = value as? DocumentReference {
            return docRef.path
        } else if let num = value as? NSNumber {
            return num
        } else if let str = value as? String {
            return str
        } else if let boolVal = value as? Bool {
            return boolVal
        } else if value is NSNull {
            return NSNull()
        } else {
            let obj = value as AnyObject
            if obj.responds(to: Selector(("dateValue"))),
               let date = obj.perform(Selector(("dateValue")))?.takeUnretainedValue() as? Date {
                return ISO8601DateFormatter().string(from: date)
            }
            if obj.responds(to: Selector(("path"))),
               let path = obj.perform(Selector(("path")))?.takeUnretainedValue() as? String {
                return path
            }
            return String(describing: value)
        }
    }

    private static func prettyJSON(from dict: [String: Any]?) -> String {
        guard let dict = dict, !dict.isEmpty else { return "" }
        let sanitized = sanitizeValueForJSON(dict)
        guard JSONSerialization.isValidJSONObject(sanitized) else {
            if let sanitizedDict = sanitized as? [String: Any] {
                var safeDict: [String: Any] = [:]
                for (k, v) in sanitizedDict {
                    if JSONSerialization.isValidJSONObject([k: v]) {
                        safeDict[k] = v
                    } else {
                        safeDict[k] = String(describing: v)
                    }
                }
                if JSONSerialization.isValidJSONObject(safeDict),
                   let data = try? JSONSerialization.data(withJSONObject: safeDict, options: [.prettyPrinted, .sortedKeys]),
                   let str = String(data: data, encoding: .utf8) {
                    return str
                }
            }
            return ""
        }
        guard let data = try? JSONSerialization.data(withJSONObject: sanitized, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }
}

// MARK: - Master Container Screen

public struct PPServiceEditorScreen: View {
    @StateObject public var viewModel: PPServiceEditorViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    public init(viewModel: PPServiceEditorViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    public var body: some View {
        ZStack {
            AdminSurface.background
                .ignoresSafeArea()

            VStack(spacing: 0) {
                // Custom Sovereign Navigation Bar
                PPServiceEditorNavigationBar(viewModel: viewModel)
                    .zIndex(10)

                // Adaptive Branch: iPhone vs iPad
                if horizontalSizeClass == .regular {
                    PPServiceEditorIPadView(viewModel: viewModel)
                } else {
                    PPServiceEditorIPhoneView(viewModel: viewModel)
                }
            }

            // Global Loading HUD
            if viewModel.isSubmitting {
                ZStack {
                    Color.black.opacity(0.35)
                        .ignoresSafeArea()

                    VStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.3)
                            .tint(Color.white)
                        Text(Language.get("Service_Saving", alter: "جارٍ حفظ الخدمة واعتمادها..."))
                            .font(AdminType.headline)
                            .foregroundColor(.white)
                    }
                    .padding(28)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .shadow(color: .black.opacity(0.2), radius: 16, y: 8)
                }
                .transition(.opacity)
                .zIndex(100)
            }
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $viewModel.showImagePicker) {
            PPServicePhotoPickerSheet(
                isCamera: viewModel.isCamera,
                onImageSelected: { img in viewModel.selectedImage = img },
                onLoading: { busy in viewModel.isPreparingPhoto = busy },
                onFailure: { viewModel.errorMessage = Language.get("Service_Error_ImageUpload", alter: "") }
            )
        }
        .alert(item: Binding<AlertItem?>(
            get: { viewModel.errorMessage.map { AlertItem(message: $0) } },
            set: { _ in viewModel.errorMessage = nil }
        )) { item in
            Alert(
                title: Text(Language.get("Error", alter: "تنبيه")),
                message: Text(item.message),
                dismissButton: .default(Text(Language.get("OK", alter: "حسناً")))
            )
        }
    }
}

public struct AlertItem: Identifiable {
    public let id = UUID()
    public let message: String
}

// MARK: - Custom Sovereign Navigation Bar

public struct PPServiceEditorNavigationBar: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @State private var showValidationSheet: Bool = false

    public var body: some View {
        HStack(spacing: 12) {
            // Dismiss Button (Studio-Crafted Tactile Back Squircle)
            Button(action: {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                viewModel.onDismiss()
            }) {
                Image(systemName: Language.isRTL() ? "chevron.right" : "chevron.left")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(AdminSurface.primaryText)
                    .frame(width: 40, height: 40)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(AdminSurface.hairline, lineWidth: 0.8)
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.04), radius: 5, y: 2)
            }
            .accessibilityLabel(Language.get("Back", alter: "رجوع"))

            // Title & Breadcrumb Block
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(viewModel.isEditing
                         ? Language.get("Service_Edit_Title", alter: "تعديل الخدمة")
                         : Language.get("Service_Add_Title", alter: "إضافة خدمة جديدة"))
                        .font(Font.custom("Beiruti-Bold", size: 19, relativeTo: .title3))
                        .foregroundColor(AdminSurface.primaryText)

                    // Type Micro-Jewel Pip
                    HStack(spacing: 4) {
                        Image(systemName: viewModel.serviceType == .grooming ? "scissors" : "graduationcap.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(viewModel.serviceType == .grooming
                             ? Language.get("Service_Type_Grooming", alter: "عناية وتنظيف")
                             : Language.get("Service_Type_Training", alter: "تدريب"))
                            .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                    }
                    .foregroundColor(viewModel.serviceType == .grooming ? Color.teal : AdminSurface.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        (viewModel.serviceType == .grooming ? Color.teal : AdminSurface.primary).opacity(0.12),
                        in: Capsule()
                    )
                    .overlay(
                        Capsule()
                            .stroke((viewModel.serviceType == .grooming ? Color.teal : AdminSurface.primary).opacity(0.25), lineWidth: 0.5)
                    )
                }

                // Dynamic Breadcrumb / Entity Tracker
                if !viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(viewModel.title)
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                } else {
                    Text(Language.get("Service_Creative_Studio_Sub", alter: "استوديو الخدمات السيادي • إدارة العروض والتسعير"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            // Live Validation Telemetry Pill (Interactive Guide)
            Button(action: {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if !viewModel.isValid {
                    showValidationSheet = true
                }
            }) {
                HStack(spacing: 5) {
                    if viewModel.isValid {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(AdminSurface.emerald)

                        Text(Language.get("Service_Status_Ready", alter: "جاهز للاعتماد"))
                            .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                            .foregroundColor(AdminSurface.emerald)
                    } else {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundColor(AdminSurface.amber)

                        Text(String(format: Language.get("Service_Status_Incomplete_Format", alter: "%d حقول مطلوبة"), viewModel.validationErrors.count))
                            .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                            .foregroundColor(AdminSurface.amber)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    (viewModel.isValid ? AdminSurface.emerald : AdminSurface.amber).opacity(0.10),
                    in: Capsule()
                )
                .overlay(
                    Capsule()
                        .stroke((viewModel.isValid ? AdminSurface.emerald : AdminSurface.amber).opacity(0.28), lineWidth: 0.75)
                )
            }
            .buttonStyle(.plain)

            // Primary Save Button: Adaptive between iPad (Full CTA) and iPhone (Tactile Jewel Quick Save)
            if horizontalSizeClass == .regular {
                Button(action: {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    viewModel.save()
                }) {
                    HStack(spacing: 6) {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white)
                        } else {
                            Image(systemName: "checkmark.seal.fill")
                                .font(.system(size: 14, weight: .bold))
                        }

                        Text(Language.get("Save", alter: "حفظ واعتماد"))
                            .font(AdminType.subheadlineBold)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .frame(height: 40)
                    .background {
                        if viewModel.isValid {
                            LinearGradient(colors: [AdminSurface.primary, Color(red: 0.96, green: 0.26, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        } else {
                            AdminSurface.control
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(viewModel.isValid ? Color.clear : AdminSurface.hairline, lineWidth: 0.8)
                    )
                    .shadow(color: viewModel.isValid ? AdminSurface.primary.opacity(0.32) : Color.clear, radius: 8, y: 3)
                }
                .disabled(!viewModel.isValid || viewModel.isSubmitting)
                .keyboardShortcut("s", modifiers: .command)
            } else {
                // iPhone Tactile Quick Save Icon
                Button(action: {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    if viewModel.isValid {
                        viewModel.save()
                    } else {
                        showValidationSheet = true
                    }
                }) {
                    ZStack {
                        if viewModel.isSubmitting {
                            ProgressView()
                                .scaleEffect(0.8)
                                .tint(.white)
                        } else {
                            Image(systemName: viewModel.isValid ? "checkmark.seal.fill" : "checkmark.seal")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(viewModel.isValid ? .white : AdminSurface.secondaryText.opacity(0.7))
                        }
                    }
                    .frame(width: 40, height: 40)
                    .background {
                        if viewModel.isValid {
                            LinearGradient(colors: [AdminSurface.primary, Color(red: 0.96, green: 0.26, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        } else {
                            AdminSurface.control
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(viewModel.isValid ? Color.white.opacity(0.25) : AdminSurface.hairline, lineWidth: 0.8)
                    )
                    .shadow(color: viewModel.isValid ? AdminSurface.primary.opacity(0.35) : Color.clear, radius: 6, y: 2)
                }
                .disabled(viewModel.isSubmitting)
                .accessibilityLabel(Language.get("Save", alter: "حفظ واعتماد"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            AdminSurface.surface
                .overlay(
                    Rectangle()
                        .fill(AdminSurface.hairline)
                        .frame(height: 1),
                    alignment: .bottom
                )
        )
        .alert(isPresented: $showValidationSheet) {
            Alert(
                title: Text(Language.get("Service_Requirements_Title", alter: "الحقول المطلوبة للاعتماد")),
                message: Text(viewModel.validationErrors.joined(separator: "\n• ")),
                dismissButton: .default(Text(Language.get("OK", alter: "حسناً")))
            )
        }
    }
}

// MARK: - iPhone Studio Layout (Mobile Tactile Studio)

public struct PPServiceEditorIPhoneView: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 14) {
                // 1. Fluid Media Hero Stage
                PPServiceHeroMediaCard(viewModel: viewModel)
                    .disabled(viewModel.isPreparingPhoto)

                // 2. Tactile Service Type Dial
                PPServiceTypeDial(viewModel: viewModel)

                // 3. Core Commercial Proposition (Title, Description, Price Stepper)
                PPServiceCorePropositionCard(viewModel: viewModel)

                // 4. Species & Taxonomy Grid
                PPServiceSpeciesCard(viewModel: viewModel)

                PPServiceCustomerDetailsCard(viewModel: viewModel)

                // 5. Booking Availability Card
                PPServiceAvailabilityCard(viewModel: viewModel)

                // 6. Enterprise Governance & Advanced Parameters
                PPServiceGovernanceCard(viewModel: viewModel)

                Spacer(minLength: 12)
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PPServiceFloatingActionDock(viewModel: viewModel)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

// MARK: - iPad Studio Layout (Desktop-Class Split Studio)

public struct PPServiceEditorIPadView: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        HStack(alignment: .top, spacing: 24) {
            // Left Column: Live Consumer Experience Simulator (~42% width)
            VStack(spacing: 16) {
                HStack {
                    Label(
                        Language.get("Service_Live_Preview_Title", alter: "معاينة العميل المباشرة"),
                        systemImage: "iphone.radiowaves.left.and.right"
                    )
                    .font(AdminType.headline)
                    .foregroundColor(AdminSurface.primaryText)

                    Spacer()

                    // Device Mode Toggle (Card vs Detail Sheet)
                    Picker("", selection: $viewModel.previewDeviceMode) {
                        Text(Language.get("Service_Preview_Card", alter: "بطاقة المتجر")).tag(0)
                        Text(Language.get("Service_Preview_Sheet", alter: "صفحة الخدمة")).tag(1)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 180)
                }
                .padding(.horizontal, 8)

                // Live Consumer Card Mockup
                PPServiceLiveConsumerCard(viewModel: viewModel)

                // Interactive Media Drop & Upload Zone
                PPServiceHeroMediaCard(viewModel: viewModel, compact: true)
                    .disabled(viewModel.isPreparingPhoto)

                Spacer()
            }
            .frame(minWidth: 380, maxWidth: 440)

            // Right Column: Configuration & Bento Matrix (~58% width)
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 20) {
                    // Type Switcher
                    PPServiceTypeDial(viewModel: viewModel)

                    // Core Specs Bento Card
                    PPServiceCorePropositionCard(viewModel: viewModel)

                    // Species & Category Bento Card
                    PPServiceSpeciesCard(viewModel: viewModel)

                    PPServiceCustomerDetailsCard(viewModel: viewModel)

                    // Availability & Scheduling Card
                    PPServiceAvailabilityCard(viewModel: viewModel)

                    // Governance, Schema & Audit Card
                    PPServiceGovernanceCard(viewModel: viewModel)

                    Spacer().frame(height: 40)
                }
                .padding(.trailing, 8)
            }
        }
        .padding(.horizontal, 24)
        .padding(.top, 18)
    }
}

// MARK: - Hero Media Card (Alive & Interactive)

public struct PPServiceHeroMediaCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel
    var compact: Bool = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                // Background Frame
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(AdminSurface.control)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(AdminSurface.hairline, lineWidth: 1)
                    )

                if let img = viewModel.selectedImage {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(maxHeight: compact ? 180 : 220)
                        .clipped()
                        .cornerRadius(22)
                } else if !viewModel.existingImageURL.isEmpty, let url = URL(string: viewModel.existingImageURL) {
                    AdminRemoteImage(url: url, contentMode: .fill) {
                        ProgressView().tint(AdminSurface.primary)
                    }
                    .frame(maxHeight: compact ? 180 : 220)
                    .clipped()
                    .cornerRadius(22)
                } else {
                    // Empty State Graphic
                    VStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(AdminSurface.primary.opacity(0.12))
                                .frame(width: 58, height: 58)

                            Image(systemName: "camera.fill")
                                .font(.system(size: 24, weight: .semibold))
                                .foregroundColor(AdminSurface.primary)
                        }

                        Text(Language.get("Service_Form_ImageHint", alter: "اضغط لاختيار صورة للخدمة"))
                            .font(AdminType.subheadlineBold)
                            .foregroundColor(AdminSurface.primaryText)

                        Text(Language.get("Service_Form_ImageSub", alter: "يُفضل صورة مربعة أو أفقية بنسبة 16:9 فائقة الوضوح"))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                    .padding(24)
                }

                // Top Floating Badge Overlays
                VStack {
                    HStack {
                        // Category Chip
                        Text(viewModel.serviceType == .grooming
                             ? Language.get("Service_Type_Grooming", alter: "عناية وتنظيف")
                             : Language.get("Service_Type_Training", alter: "تدريب"))
                            .font(AdminType.caption2Bold)
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(.ultraThinMaterial, in: Capsule())

                        Spacer()

                        // Price Chip
                        if viewModel.parsedPrice > 0 {
                            Text(String(format: "%.2f %@", viewModel.parsedPrice, Language.isRTL() ? "ر.ق" : "QAR"))
                                .font(Font.custom("Beiruti-Bold", size: 15, relativeTo: .subheadline))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(AdminSurface.primary, in: Capsule())
                                .shadow(color: AdminSurface.primary.opacity(0.4), radius: 6, y: 2)
                        }
                    }
                    .padding(14)

                    Spacer()

                    // Bottom Image Control Pill (When image exists)
                    if viewModel.selectedImage != nil || !viewModel.existingImageURL.isEmpty {
                        HStack(spacing: 10) {
                            Button(action: {
                                viewModel.isCamera = false
                                viewModel.showImagePicker = true
                            }) {
                                Label(Language.get("Change", alter: "تغيير الصورة"), systemImage: "photo")
                                    .font(AdminType.captionBold)
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(.ultraThinMaterial, in: Capsule())
                            }

                            Button(action: {
                                viewModel.selectedImage = nil
                                viewModel.existingImageURL = ""
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            }) {
                                Image(systemName: "trash.fill")
                                    .font(.system(size: 12))
                                    .foregroundColor(Color.red.opacity(0.9))
                                    .frame(width: 28, height: 28)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                        }
                        .padding(.bottom, 12)
                    }
                }
            }
            .frame(height: compact ? 180 : 220)
            .contentShape(Rectangle())
            .onTapGesture {
                if viewModel.selectedImage == nil && viewModel.existingImageURL.isEmpty {
                    viewModel.isCamera = false
                    viewModel.showImagePicker = true
                }
            }

            // Quick Photo Action Bar
            HStack(spacing: 12) {
                Button(action: {
                    viewModel.isCamera = false
                    viewModel.showImagePicker = true
                }) {
                    HStack(spacing: 6) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.system(size: 13, weight: .semibold))
                        Text(Language.get("Service_Action_Gallery", alter: "مكتبة الصور"))
                            .font(AdminType.captionBold)
                    }
                    .foregroundColor(AdminSurface.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 38)
                    .background(AdminSurface.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(action: {
                        viewModel.isCamera = true
                        viewModel.showImagePicker = true
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: "camera.viewfinder")
                                .font(.system(size: 13, weight: .semibold))
                            Text(Language.get("Service_Action_Camera", alter: "التقاط صورة"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundColor(AdminSurface.primaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 38)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
                    }
                }
            }
        }
    }
}

// MARK: - Tactile Service Type Dial

public struct PPServiceTypeDial: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Language.get("Service_Field_Type", alter: "تصنيف نوع الخدمة"))
                .font(AdminType.captionBold)
                .foregroundColor(AdminSurface.secondaryText)

            HStack(spacing: 10) {
                // Training Segment
                Button(action: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        viewModel.serviceType = .training
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "graduationcap.fill")
                            .font(.system(size: 15, weight: .bold))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(Language.get("Service_Type_Training", alter: "تدريب الحيوانات"))
                                .font(AdminType.subheadlineBold)
                            Text(Language.get("Service_Type_Training_Desc", alter: "طاعة، مهارات، وسلوكيات"))
                                .font(AdminType.caption2)
                                .opacity(0.8)
                        }
                        Spacer()
                    }
                    .foregroundColor(viewModel.serviceType == .training ? .white : AdminSurface.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background {
                        if viewModel.serviceType == .training {
                            LinearGradient(colors: [AdminSurface.primary, AdminSurface.primary.opacity(0.88)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        } else {
                            AdminSurface.surface
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(viewModel.serviceType == .training ? Color.clear : AdminSurface.hairline)
                    )
                    .shadow(color: viewModel.serviceType == .training ? AdminSurface.primary.opacity(0.25) : Color.clear, radius: 6, y: 3)
                }

                // Grooming Segment
                Button(action: {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) {
                        viewModel.serviceType = .grooming
                    }
                }) {
                    HStack(spacing: 8) {
                        Image(systemName: "sparkles.bubble.left.and.bubble.right.fill")
                            .font(.system(size: 15, weight: .bold))

                        VStack(alignment: .leading, spacing: 1) {
                            Text(Language.get("Service_Type_Grooming", alter: "تنظيف وعناية"))
                                .font(AdminType.subheadlineBold)
                            Text(Language.get("Service_Type_Grooming_Desc", alter: "استحمام، تمشيط، وقص أظافر"))
                                .font(AdminType.caption2)
                                .opacity(0.8)
                        }
                        Spacer()
                    }
                    .foregroundColor(viewModel.serviceType == .grooming ? .white : AdminSurface.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .background {
                        if viewModel.serviceType == .grooming {
                            LinearGradient(colors: [Color.teal, Color.teal.opacity(0.88)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        } else {
                            AdminSurface.surface
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(viewModel.serviceType == .grooming ? Color.clear : AdminSurface.hairline)
                    )
                    .shadow(color: viewModel.serviceType == .grooming ? Color.teal.opacity(0.25) : Color.clear, radius: 6, y: 3)
                }
            }
        }
    }
}

// MARK: - Core Proposition Bento Card

public struct PPServiceCorePropositionCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel
    @StateObject private var directory = PPServiceBusinessDirectory()
    @State private var isGeneratingDesc: Bool = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Header
            HStack {
                Label(
                    Language.get("Service_Form_BasicSection", alter: "المعلومات الأساسية والتسعير"),
                    systemImage: "tag.fill"
                )
                .font(AdminType.subheadlineBold)
                .foregroundColor(AdminSurface.primaryText)

                Spacer()

                Text(Language.get("Required_Pill", alter: "إلزامي"))
                    .font(AdminType.caption2Bold)
                    .foregroundColor(AdminSurface.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(AdminSurface.primary.opacity(0.09), in: Capsule())
            }

            if let service = viewModel.originalService {
                PPServiceOwnerLabel(service: service, directory: directory)
            }

            // 1. Service Title Input
            VStack(alignment: .leading, spacing: 6) {
                Text(Language.get("Service_Field_Title", alter: "عنوان الخدمة"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)

                HStack(spacing: 8) {
                    Image(systemName: "pencil.line")
                        .foregroundColor(AdminSurface.secondaryText)
                        .font(.system(size: 14))

                    TextField(
                        Language.get("Service_Field_Title_Placeholder", alter: "مثال: تدريب الطاعة الأساسي للكلاب الجرو"),
                        text: $viewModel.title
                    )
                    .font(AdminType.body)
                    .foregroundColor(AdminSurface.primaryText)

                    if !viewModel.title.isEmpty {
                        Button(action: { viewModel.title = "" }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(AdminSurface.secondaryText)
                                .font(.system(size: 14))
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
            }

            // 2. Service Description Input with Embedded Pury Writer
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(Language.get("Service_Field_Description", alter: "وصف الخدمة ومميزاتها"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.secondaryText)

                    Spacer()

                    Text("\(viewModel.serviceDescription.count) حرف")
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.7))
                }

                ZStack(alignment: .bottomTrailing) {
                    ZStack(alignment: .topLeading) {
                        if viewModel.serviceDescription.isEmpty {
                            Text(Language.get("Service_Field_Description_Placeholder", alter: "اكتب وصفاً جذاباً وشاملاً يتضمن مراحل الخدمة والفوائد التي يحصل عليها الحيوان الأليف..."))
                                .font(AdminType.callout)
                                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .padding(.bottom, 36)
                        }

                        TextEditor(text: $viewModel.serviceDescription)
                            .scrollContentBackground(.hidden)
                            .font(AdminType.callout)
                            .foregroundColor(AdminSurface.primaryText)
                            .frame(minHeight: 90)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .padding(.bottom, 36)
                            .background(Color.clear)
                    }

                    puryServiceDescWriterSubview
                        .padding(.trailing, 8)
                        .padding(.bottom, 8)
                }
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
            }

            // 3. Tactile Currency Price Matrix
            VStack(alignment: .leading, spacing: 8) {
                Text(Language.get("Service_Field_Price", alter: "السعر ورسوم الخدمة"))
                    .font(AdminType.captionBold)
                    .foregroundColor(AdminSurface.secondaryText)

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(Language.isRTL() ? "ر.ق" : "QAR")
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)
                        TextField("0.00", text: $viewModel.priceText)
                            .font(Font.custom("Beiruti-Bold", size: 30, relativeTo: .title2))
                            .monospacedDigit()
                            .foregroundColor(AdminSurface.primaryText)
                            .keyboardType(.decimalPad)
                            .accessibilityLabel(Language.get("Service_Field_Price", alter: "السعر ورسوم الخدمة"))
                            .accessibilityIdentifier("service.price")
                        if !viewModel.priceText.isEmpty {
                            Button { viewModel.priceText = "" } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(AdminSurface.secondaryText)
                                    .frame(width: 44, height: 44)
                            }.buttonStyle(.plain)
                                .accessibilityLabel(Language.isRTL() ? "مسح السعر" : "Clear price")
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 58)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 6)], spacing: 6) {
                        ForEach([80.0, 120, 150, 200, 250], id: \.self) { value in
                            let selected = viewModel.parsedPrice == value
                            Button { viewModel.setPrice(value) } label: {
                                Text(String(format: "%.0f", value))
                                    .font(AdminType.subheadlineBold)
                                    .monospacedDigit()
                                    .foregroundStyle(selected ? AdminSurface.primary : AdminSurface.primaryText)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .background(selected ? AdminSurface.primarySoft : AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
                            }.buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach([50.0, 100, 250], id: \.self) { value in
                            Button(String(format: "+%.0f", value)) { viewModel.adjustPrice(by: value) }
                                .buttonStyle(PPServiceStepperButtonStyle())
                        }
                    }
                }
            }
        }
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }

    private var puryServiceDescWriterSubview: some View {
        Button {
            generateServiceDescriptionWithPury()
        } label: {
            PuryAvatar(
                size: 24,
                isLiving: true,
                isThinking: isGeneratingDesc,
                showStatusRing: true,
                showAmbientAura: isGeneratingDesc
            )
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(PuryCompactPressStyle())
        .disabled(isGeneratingDesc)
        .accessibilityLabel(Language.get("Pury_Write_Description", alter: "صياغة وصف احترافي مع بيوري"))
    }

    private func generateServiceDescriptionWithPury() {
        guard !viewModel.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return
        }

        isGeneratingDesc = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()

        let speciesPreset = PPServiceSpeciesPreset.presets.first(where: { $0.id == viewModel.selectedSpeciesID })
        let speciesName = speciesPreset?.nameAr ?? ""

        var attrs: [String: String] = [
            "type": "service",
            "serviceType": viewModel.serviceType.localizedTitle,
            "category": viewModel.category,
            "species": speciesName
        ]
        if !viewModel.priceText.isEmpty {
            attrs["price"] = "\(viewModel.priceText) QAR"
        }
        if !viewModel.title.isEmpty {
            attrs["title"] = viewModel.title
        }

        Task { @MainActor in
            var targetDescAr = ""

            do {
                let response = try await PuryAdminService.shared.requestAuthoring(
                    task: .generateDescription,
                    itemType: "service",
                    sourceLanguage: "ar",
                    targetLanguage: "ar",
                    currentText: [
                        "nameAr": viewModel.title,
                        "descAr": viewModel.serviceDescription
                    ],
                    attributes: attrs
                )

                if let ar = response.descAr, !ar.isEmpty {
                    targetDescAr = ar
                }
            } catch {
                // Fallback locally
            }

            // GUARANTEE: Description typing NEVER fails if there is title/context
            if targetDescAr.isEmpty {
                let fallback = PuryDescriptionSynthesizer.synthesize(
                    itemType: "service",
                    nameAr: viewModel.title,
                    nameEn: "",
                    category: viewModel.category,
                    subcategory: viewModel.serviceType.localizedTitle,
                    brand: "", attributes: attrs
                )
                targetDescAr = fallback.descAr
            }

            if !targetDescAr.isEmpty {
                withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                    viewModel.serviceDescription = targetDescAr
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
            isGeneratingDesc = false
        }
    }
}

public struct PPServiceStepperButtonStyle: ButtonStyle {
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AdminType.captionBold)
            .foregroundColor(AdminSurface.primaryText)
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(configuration.isPressed ? AdminSurface.hairline : AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
    }
}

// MARK: - Species & Taxonomy Grid

// MARK: - Apex Multi-Category & Species Taxonomy Studio

public struct PPServiceSpeciesCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            // Header: Title + Telemetry Badges
            HStack(alignment: .center, spacing: 10) {
                Label {
                    Text(Language.get("Service_Classification_Species", alter: "الاستهداف وتصنيف الخدمة"))
                        .font(AdminType.subheadlineBold)
                        .foregroundColor(AdminSurface.primaryText)
                } icon: {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [Color(uiColor: .ppPrimary), Color.teal],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }

                Spacer()

                // Live Telemetry Pill
                if viewModel.isAllCategories {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(AdminSurface.emerald)
                            .frame(width: 7, height: 7)
                        Text(Language.get("Service_Scope_Universal_Badge", alter: "شامل لكل الحيوانات"))
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.emerald)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AdminSurface.emerald.opacity(0.12), in: Capsule())
                    .overlay(Capsule().stroke(AdminSurface.emerald.opacity(0.3), lineWidth: 0.8))
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "checklist")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(AdminSurface.primary)
                        Text("\(viewModel.selectedSpeciesIDs.count) \(Language.get("Service_Scope_Species_Count", alter: "أنواع محددة"))")
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.primary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(AdminSurface.primary.opacity(0.10), in: Capsule())
                    .overlay(Capsule().stroke(AdminSurface.primary.opacity(0.25), lineWidth: 0.8))
                }
            }

            // 1. Master Scope Hero Card: Universal All-Animals Switch
            Button(action: {
                viewModel.toggleAllCategories()
            }) {
                HStack(spacing: 14) {
                    // Jewel Icon
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                viewModel.isAllCategories
                                    ? LinearGradient(colors: [AdminSurface.emerald, Color.teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : LinearGradient(colors: [AdminSurface.control, AdminSurface.control], startPoint: .topLeading, endPoint: .bottomTrailing)
                            )
                            .frame(width: 44, height: 44)
                            .shadow(color: viewModel.isAllCategories ? AdminSurface.emerald.opacity(0.3) : Color.clear, radius: 8, y: 3)

                        Image(systemName: viewModel.isAllCategories ? "sparkles" : "pawprint.fill")
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(viewModel.isAllCategories ? .white : AdminSurface.secondaryText)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(Language.get("Service_Scope_All_Title", alter: "استهداف شامل لجميع فئات الحيوانات"))
                                .font(AdminType.calloutBold)
                                .foregroundColor(AdminSurface.primaryText)

                            if viewModel.isAllCategories {
                                Text(Language.get("Universal", alter: "شامل"))
                                    .font(.system(size: 10, weight: .heavy))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(AdminSurface.emerald, in: Capsule())
                                    .foregroundColor(.white)
                            }
                        }

                        Text(Language.get("Service_Scope_All_Subtitle", alter: "تظهر الخدمة تلقائياً في المتجر العام، وكافة أقسام الحيوانات، وتصنيفات البحث."))
                            .font(AdminType.caption)
                            .foregroundColor(AdminSurface.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer()

                    // Tactile Toggle Indicator
                    ZStack(alignment: viewModel.isAllCategories ? (Language.isRTL() ? .leading : .trailing) : (Language.isRTL() ? .trailing : .leading)) {
                        Capsule()
                            .fill(viewModel.isAllCategories ? AdminSurface.emerald : AdminSurface.hairline)
                            .frame(width: 48, height: 28)

                        Circle()
                            .fill(Color.white)
                            .frame(width: 22, height: 22)
                            .padding(.horizontal, 3)
                            .shadow(color: Color.black.opacity(0.2), radius: 3, y: 1)
                    }
                    .animation(.spring(response: 0.28, dampingFraction: 0.75), value: viewModel.isAllCategories)
                }
                .padding(14)
                .background(
                    viewModel.isAllCategories
                        ? AdminSurface.emerald.opacity(0.08)
                        : AdminSurface.control.opacity(0.5),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(
                            viewModel.isAllCategories ? AdminSurface.emerald.opacity(0.4) : AdminSurface.hairline,
                            lineWidth: viewModel.isAllCategories ? 1.5 : 0.8
                        )
                )
            }
            .buttonStyle(PlainButtonStyle())

            // 2. Multi-Species Bento Ribbon / Grid
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(Language.get("Service_Target_Species_Select", alter: "فئات الحيوانات المستهدفة"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.secondaryText)

                    Spacer()

                    if viewModel.isAllCategories {
                        Button(action: {
                            viewModel.toggleAllCategories()
                        }) {
                            Text(Language.get("Service_Customize_Species", alter: "تخصيص فئات معينة"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(Color(uiColor: .ppPrimary))
                        }
                    } else {
                        Button(action: {
                            viewModel.selectAllSpecies()
                        }) {
                            Text(Language.get("Service_Select_All_Species", alter: "اختيار الكل (شامل)"))
                                .font(AdminType.caption2Bold)
                                .foregroundColor(Color(uiColor: .ppPrimary))
                        }
                    }
                }

                // Grid of Canonical Species
                LazyVGrid(
                    columns: [
                        GridItem(.adaptive(minimum: 140), spacing: 8)
                    ],
                    spacing: 8
                ) {
                    ForEach(PPServiceSpeciesPreset.canonicalPresets) { preset in
                        let isSelected = viewModel.isAllCategories || viewModel.selectedSpeciesIDs.contains(preset.id)
                        let isDirectlySelected = viewModel.selectedSpeciesIDs.contains(preset.id)

                        Button(action: {
                            viewModel.toggleSpecies(preset.id)
                        }) {
                            HStack(spacing: 8) {
                                ZStack {
                                    Circle()
                                        .fill(preset.badgeColor.opacity(isSelected ? 0.22 : 0.10))
                                        .frame(width: 26, height: 26)

                                    Image(systemName: preset.iconName)
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(preset.badgeColor)
                                }

                                Text(preset.localizedName())
                                    .font(AdminType.captionBold)
                                    .foregroundColor(isSelected ? AdminSurface.primaryText : AdminSurface.secondaryText)
                                    .lineLimit(1)

                                Spacer()

                                if viewModel.isAllCategories {
                                    Text("✓")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(AdminSurface.emerald)
                                } else if isDirectlySelected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 14, weight: .bold))
                                        .foregroundColor(preset.badgeColor)
                                }
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 40)
                            .background(
                                isDirectlySelected
                                    ? preset.badgeColor.opacity(0.12)
                                    : (viewModel.isAllCategories ? AdminSurface.emerald.opacity(0.04) : AdminSurface.control),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(
                                        isDirectlySelected
                                            ? preset.badgeColor
                                            : (viewModel.isAllCategories ? AdminSurface.emerald.opacity(0.2) : AdminSurface.hairline),
                                        lineWidth: isDirectlySelected ? 1.4 : 0.8
                                    )
                            )
                            .shadow(color: isDirectlySelected ? preset.badgeColor.opacity(0.2) : Color.clear, radius: 4, y: 2)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
            }

            // Divider
            Rectangle()
                .fill(AdminSurface.hairline)
                .frame(height: 0.8)

            // 3. Specialties & Sub-Categories Multi-Select
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Language.get("Service_Specialties_Title", alter: "تخصصات وتصنيفات الخدمة الدقيقة"))
                        .font(AdminType.captionBold)
                        .foregroundColor(AdminSurface.secondaryText)
                    Text(Language.get("Service_Specialties_Subtitle", alter: "حدد التخصصات المرتبطة أو أضف تصنيفاً مخصصاً ليظهر في تصفية المتجر."))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText.opacity(0.8))
                }

                // Curated Specialty Chips
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(PPServiceSpecialtyPreset.curated) { specialty in
                            let isPicked = viewModel.selectedCategories.contains(specialty.nameAr) ||
                                           viewModel.selectedCategories.contains(specialty.nameEn)

                            Button(action: {
                                viewModel.toggleCategory(Language.isRTL() ? specialty.nameAr : specialty.nameEn)
                            }) {
                                HStack(spacing: 6) {
                                    Image(systemName: specialty.iconName)
                                        .font(.system(size: 11, weight: .bold))
                                    Text(specialty.localizedName())
                                        .font(AdminType.captionBold)
                                    if isPicked {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 9, weight: .bold))
                                    }
                                }
                                .foregroundColor(isPicked ? .white : AdminSurface.primaryText)
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .background(
                                    isPicked ? specialty.color : AdminSurface.control,
                                    in: Capsule()
                                )
                                .overlay(Capsule().stroke(isPicked ? Color.clear : AdminSurface.hairline))
                                .shadow(color: isPicked ? specialty.color.opacity(0.3) : Color.clear, radius: 4, y: 2)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                // Selected Active Categories Flow Ribbon
                if !viewModel.selectedCategories.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Language.get("Service_Selected_Categories_Label", alter: "التصنيفات المعتمدة للخدمة:"))
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.secondaryText)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(viewModel.selectedCategories, id: \.self) { cat in
                                    HStack(spacing: 6) {
                                        Text(cat)
                                            .font(AdminType.captionBold)
                                            .foregroundColor(AdminSurface.primaryText)

                                        Button(action: {
                                            viewModel.removeCategory(cat)
                                        }) {
                                            Image(systemName: "xmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundColor(AdminSurface.secondaryText)
                                        }
                                    }
                                    .padding(.leading, 10)
                                    .padding(.trailing, 6)
                                    .frame(height: 30)
                                    .background(AdminSurface.control, in: Capsule())
                                    .overlay(Capsule().stroke(Color(uiColor: .ppPrimary).opacity(0.4), lineWidth: 1.0))
                                }
                            }
                        }
                    }
                }

                // Custom Specialty / Category Creator Field
                HStack(spacing: 8) {
                    TextField(
                        Language.get("Service_Add_Custom_Category_Prompt", alter: "أو اكتب تصنيفاً إضافياً هنا..."),
                        text: $viewModel.customCategoryInput
                    )
                    .font(AdminType.callout)
                    .foregroundColor(AdminSurface.primaryText)
                    .padding(.horizontal, 14)
                    .frame(height: 42)
                    .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
                    .submitLabel(.done)
                    .onSubmit {
                        viewModel.addCustomCategory()
                    }

                    Button(action: {
                        viewModel.addCustomCategory()
                    }) {
                        HStack(spacing: 5) {
                            Image(systemName: "plus")
                                .font(.system(size: 13, weight: .bold))
                            Text(Language.get("Add", alter: "إضافة"))
                                .font(AdminType.captionBold)
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 42)
                        .background(
                            LinearGradient(
                                colors: [Color(uiColor: .ppPrimary), Color.teal],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .shadow(color: Color(uiColor: .ppPrimary).opacity(0.3), radius: 4, y: 2)
                    }
                    .disabled(viewModel.customCategoryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(viewModel.customCategoryInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1.0)
                }
            }

            // 4. Live Consumer Store Feed Projection Pill
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "storefront.fill")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AdminSurface.emerald)

                    Text(Language.get("Service_Store_Projection_Title", alter: "محاكاة العرض في متجر وقوائم التطبيق"))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(AdminSurface.secondaryText)

                    Spacer()

                    Circle()
                        .fill(AdminSurface.emerald)
                        .frame(width: 6, height: 6)
                    Text(Language.get("Service_Store_Projection_Ready", alter: "مفعل للمتجر"))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(AdminSurface.emerald)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(Language.get("Service_Target_Animals_Label", alter: "الحيوانات المستهدفة:"))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(viewModel.targetSpeciesSummary)
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        Text(Language.get("Service_Specialties_Label", alter: "التصنيفات المطبقة:"))
                            .font(AdminType.caption2)
                            .foregroundColor(AdminSurface.secondaryText)
                        Text(viewModel.targetCategoriesSummary)
                            .font(AdminType.captionBold)
                            .foregroundColor(Color(uiColor: .ppPrimary))
                            .lineLimit(1)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AdminSurface.control.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(12)
            .background(AdminSurface.emerald.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(AdminSurface.emerald.opacity(0.2), lineWidth: 0.8))
        }
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }
}

private struct PPServiceCustomerDetailsCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel
    @State private var showGalleryPicker = false

    private func copy(_ key: String) -> String {
        Language.get("ppsvc_" + key, alter: "") ?? ""
    }

    private var draft: Binding<PPServiceDetailsDraft> { $viewModel.customerDetails }

    private func field(_ key: String, _ value: Binding<String>, multiline: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(copy(key))
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.secondaryText)
            TextField("", text: value, axis: multiline ? .vertical : .horizontal)
                .font(AdminType.body)
                .lineLimit(multiline ? 2...8 : 1...1)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 44)
                .background(AdminSurface.background, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityLabel(copy(key))
        }
    }

    private func choices(_ keys: [String], values: Binding<[String]>) -> some View {
        ForEach(keys, id: \.self) { key in
            Toggle(copy(key), isOn: Binding(
                get: { values.wrappedValue.contains(key) },
                set: { checked in
                    var selection = values.wrappedValue.filter { $0 != key }
                    if checked { selection.append(key) }
                    values.wrappedValue = selection
                }
            ))
            .font(AdminType.body)
            .frame(minHeight: 44)
        }
    }

    private func section<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        let sectionContent = VStack(alignment: .leading, spacing: 12, content: content)
        return DisclosureGroup {
            sectionContent.padding(.vertical, 12)
        } label: {
            Text(copy(key)).font(AdminType.calloutBold)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 44, alignment: .leading)
        }
        .tint(AdminSurface.primary)
    }

    private var basics: some View {
        section("offer") {
            field("duration", draft.duration).keyboardType(.numberPad)
            Text(copy("unit"))
                .font(AdminType.captionBold)
                .foregroundStyle(AdminSurface.secondaryText)
                .accessibilityHidden(true)
            Picker(copy("unit"), selection: draft.unit) {
                Text(copy("unspecified")).tag("")
                ForEach(PPServiceDetailsDraft.units, id: \.self) { unit in
                    Text(copy(unit)).tag(unit)
                }
            }
            .font(AdminType.body)
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .accessibilityLabel(copy("unit"))
            field("includedHint", draft.included, multiline: true)
        }
    }

    private var questions: some View {
        section("faq") {
            ForEach(draft.faqs) { $entry in
                field("question", $entry.question, multiline: true)
                field("answer", $entry.answer, multiline: true)
                Button(role: .destructive) {
                    let id = entry.id
                    viewModel.customerDetails.faqs.removeAll { $0.id == id }
                } label: {
                    Label(copy("removeQuestion"), systemImage: "trash").frame(minHeight: 44)
                }
                Divider()
            }
            Button {
                viewModel.customerDetails.faqs.append(.init())
            } label: {
                Label(copy("addQuestion"), systemImage: "plus").frame(minHeight: 44)
            }
            .disabled(viewModel.customerDetails.faqs.count >= 100)
        }
    }

    private func removePhoto(_ index: Int, perform: @escaping () -> Void) -> some View {
        Button(role: .destructive, action: perform) {
            Image(systemName: "trash")
                .frame(width: 44, height: 44)
                .background(AdminSurface.surface, in: Circle())
        }
        .accessibilityLabel(copy("removePhoto") + " \(index + 1)")
    }

    private var gallery: some View {
        section("gallery") {
            let old = viewModel.customerDetails.photos
            let pending = viewModel.galleryImages
            if !old.isEmpty || !pending.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 106), spacing: 10)], spacing: 10) {
                    ForEach(old.indices, id: \.self) { i in
                        ZStack(alignment: .bottomTrailing) {
                            if let url = URL(string: old[i]), url.scheme?.lowercased() == "https", url.host != nil,
                               url.user == nil, url.password == nil {
                                AdminRemoteImage(url: url, contentMode: .fill, targetSize: CGSize(width: 212, height: 212)) { ProgressView() }
                                    .frame(width: 106, height: 106).clipped()
                            } else {
                                Image(systemName: "photo").frame(width: 106, height: 106)
                            }
                            removePhoto(i) {
                                guard viewModel.customerDetails.photos.indices.contains(i) else { return }
                                viewModel.customerDetails.photos.remove(at: i)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    ForEach(pending.indices, id: \.self) { i in
                        ZStack(alignment: .bottomTrailing) {
                            Image(uiImage: pending[i]).resizable().scaledToFill()
                                .frame(width: 106, height: 106).clipped()
                            removePhoto(i + old.count) {
                                guard viewModel.galleryImages.indices.contains(i) else { return }
                                viewModel.galleryImages.remove(at: i)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
            Button { showGalleryPicker = true } label: {
                Label(copy("addPhoto"), systemImage: "photo.badge.plus").frame(minHeight: 44)
            }
            .disabled(old.count + pending.count >= 5 || viewModel.isPreparingPhoto)
            if viewModel.isPreparingPhoto { ProgressView() }
        }
        .sheet(isPresented: $showGalleryPicker) {
            PPServicePhotoPickerSheet(isCamera: false, onImageSelected: { image in
                viewModel.addGalleryPhoto(image)
            }, onLoading: { busy in viewModel.isPreparingPhoto = busy },
               onFailure: { viewModel.errorMessage = Language.get("Service_Error_ImageUpload", alter: "") },
               galleryThumbnail: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(copy("public")).font(AdminType.subheadlineBold).accessibilityAddTraits(.isHeader)
            Text(copy("publicHint")).font(AdminType.caption).foregroundStyle(AdminSurface.secondaryText)
            basics
            Divider()
            section("where") {
                choices(PPServiceDetailsDraft.modes, values: draft.modes)
                field("area", draft.area, multiline: true)
            }
            Divider()
            section("schedule") {
                choices(PPServiceDetailsDraft.days, values: draft.days)
                field("hours", draft.hours, multiline: true)
            }
            Divider()
            section("requirements") {
                field("ages", draft.ages)
                field("sizes", draft.sizes)
                field("preparation", draft.preparation, multiline: true)
            }
            Divider()
            section("providerPolicy") {
                field("experience", draft.experience, multiline: true)
                field("cancellation", draft.cancellation, multiline: true)
            }
            Divider()
            questions
            Divider()
            gallery
        }
        .font(AdminType.body)
        .foregroundStyle(AdminSurface.primaryText)
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }
}


// MARK: - Availability & Scheduling Card

public struct PPServiceAvailabilityCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(
                Language.get("Service_Field_AvailableDate", alter: "الجدولة وتاريخ التوفر"),
                systemImage: "calendar.badge.clock"
            )
            .font(AdminType.subheadlineBold)
            .foregroundColor(AdminSurface.primaryText)

            Toggle(isOn: $viewModel.hasAvailableDate.animation(.spring())) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Language.get("Service_Availability_Toggle", alter: "تحديد موعد بدء التوفر"))
                        .font(AdminType.calloutBold)
                        .foregroundColor(AdminSurface.primaryText)
                    Text(Language.get("Service_Availability_Toggle_Sub", alter: "تفعيل حجز الخدمة بدءاً من تاريخ ووقت محددين"))
                        .font(AdminType.caption2)
                        .foregroundColor(AdminSurface.secondaryText)
                }
            }
            .tint(AdminSurface.primary)

            if viewModel.hasAvailableDate {
                DatePicker(
                    Language.get("Service_Field_AvailableDate", alter: "تاريخ التوفر"),
                    selection: $viewModel.availableDate,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .datePickerStyle(.compact)
                .padding(.vertical, 4)
            }
        }
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Enterprise Governance & Parameters

public struct PPServiceGovernanceCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                    viewModel.isGovernanceDrawerExpanded.toggle()
                }
            }) {
                HStack {
                    Label(
                        Language.get("Service_Form_AdvancedSection", alter: "الحوكمة وسجل التدقيق والبيانات الفنية"),
                        systemImage: "shield.lefthalf.filled"
                    )
                    .font(AdminType.subheadlineBold)
                    .foregroundColor(AdminSurface.primaryText)

                    Spacer()

                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(AdminSurface.secondaryText)
                        .rotationEffect(.degrees(viewModel.isGovernanceDrawerExpanded ? 180 : 0))
                }
            }

            if viewModel.isGovernanceDrawerExpanded {
                VStack(alignment: .leading, spacing: 14) {
                    // Owner ID
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Language.get("Service_Field_OwnerID", alter: "معرّف المالك المسؤول (UID)"))
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)

                        TextField(Language.get("Service_Field_OwnerID", alter: "Owner UID"), text: $viewModel.ownerID)
                            .disabled(!(viewModel.originalService?.serviceOwnerID ?? "").isEmpty)
                            .font(AdminType.caption1.monospaced())
                            .foregroundColor(AdminSurface.primaryText)
                            .padding(.horizontal, 12)
                            .frame(height: 42)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
                    }

                    // Audit Trail Note
                    VStack(alignment: .leading, spacing: 6) {
                        Text(Language.get("Service_Field_AuditNote", alter: "ملاحظة سجل التدقيق الإداري"))
                            .font(AdminType.captionBold)
                            .foregroundColor(AdminSurface.secondaryText)

                        TextField(
                            Language.get("Service_Field_AuditNote_Placeholder", alter: "مثال: تحديث تسعيرة باقة التدريب المتقدم"),
                            text: $viewModel.auditNote
                        )
                        .font(AdminType.callout)
                        .foregroundColor(AdminSurface.primaryText)
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
                    }

                    // Extra JSON
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(Language.get("Service_Field_ExtraJSON", alter: "الحقول الإضافية (JSON)"))
                                .font(AdminType.captionBold)
                                .foregroundColor(AdminSurface.secondaryText)
                            Spacer()
                            Text(Language.get("Service_Field_ExtraJSON_Optional", alter: "اختياري"))
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText.opacity(0.6))
                        }

                        TextEditor(text: $viewModel.extraJSONText)
                            .font(Font.system(size: 13, design: .monospaced))
                            .foregroundColor(AdminSurface.primaryText)
                            .frame(height: 80)
                            .padding(8)
                            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(18)
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
    }
}

// MARK: - Live Consumer Card Simulator (iPad Live Canvas)

public struct PPServiceLiveConsumerCard: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Media Banner Container
            ZStack(alignment: .topTrailing) {
                if let img = viewModel.selectedImage {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(height: 210)
                        .clipped()
                } else if !viewModel.existingImageURL.isEmpty, let url = URL(string: viewModel.existingImageURL) {
                    AdminRemoteImage(url: url, contentMode: .fill) {
                        ProgressView().tint(AdminSurface.primary)
                    }
                    .frame(height: 210)
                    .clipped()
                } else {
                    ZStack {
                        LinearGradient(
                            colors: [AdminSurface.control, AdminSurface.control.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        VStack(spacing: 8) {
                            Image(systemName: viewModel.serviceType == .grooming ? "sparkles" : "graduationcap")
                                .font(.system(size: 36))
                                .foregroundColor(AdminSurface.primary.opacity(0.6))
                            Text(Language.get("Service_Preview_Placeholder", alter: "صورة الخدمة المباشرة"))
                                .font(AdminType.caption)
                                .foregroundColor(AdminSurface.secondaryText)
                        }
                    }
                    .frame(height: 210)
                }

                // Consumer Badge Overlays
                HStack {
                    Text(viewModel.serviceType == .grooming
                         ? Language.get("Service_Type_Grooming", alter: "عناية وتنظيف")
                         : Language.get("Service_Type_Training", alter: "تدريب"))
                        .font(AdminType.caption2Bold)
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())

                    Spacer()

                    // Rating Mockup
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.yellow)
                        Text("5.0")
                            .font(AdminType.caption2Bold)
                            .foregroundColor(.white)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.45), in: Capsule())
                }
                .padding(12)
            }

            // Card Body (Title, Price, Description, Booking Button)
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(viewModel.title.isEmpty ? Language.get("Service_Field_Title_Placeholder", alter: "عنوان الخدمة هنا...") : viewModel.title)
                            .font(AdminType.headline)
                            .foregroundColor(AdminSurface.primaryText)
                            .lineLimit(2)

                        HStack(spacing: 6) {
                            Image(systemName: "pawprint.fill")
                                .font(.system(size: 11))
                                .foregroundColor(AdminSurface.primary)

                            Text(viewModel.targetSpeciesSummary)
                                .font(AdminType.caption2)
                                .foregroundColor(AdminSurface.secondaryText)
                                .lineLimit(1)
                        }
                    }

                    Spacer()

                    // Price Tag
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(String(format: "%.2f", viewModel.parsedPrice))
                            .font(Font.custom("Beiruti-Bold", size: 22, relativeTo: .title3))
                            .foregroundColor(AdminSurface.primary)

                        Text(Language.isRTL() ? "ر.ق" : "QAR")
                            .font(AdminType.caption2Bold)
                            .foregroundColor(AdminSurface.secondaryText)
                    }
                }

                // Description Snippet
                Text(viewModel.serviceDescription.isEmpty ? Language.get("Service_Preview_Desc_Placeholder", alter: "وصف الخدمة ومميزاتها سيظهر للعميل في هذا المكان بدقة وأناقة...") : viewModel.serviceDescription)
                    .font(AdminType.caption)
                    .foregroundColor(AdminSurface.secondaryText)
                    .lineLimit(3)
                    .lineSpacing(3)

                Divider()
                    .padding(.vertical, 2)

                // Simulated Consumer Booking Button
                HStack {
                    Label(Language.get("Service_Book_Now", alter: "حجز موعد الخدمة"), systemImage: "calendar.badge.plus")
                        .font(AdminType.subheadlineBold)
                    Spacer()
                    Image(systemName: Language.isRTL() ? "arrow.left" : "arrow.right")
                        .font(.system(size: 12, weight: .bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .frame(height: 44)
                .background(
                    LinearGradient(colors: [AdminSurface.primary, AdminSurface.primary.opacity(0.85)], startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                )
            }
            .padding(16)
        }
        .background(AdminSurface.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(AdminSurface.hairline.opacity(0.35), lineWidth: 1))
        .shadow(color: Color.black.opacity(0.08), radius: 14, y: 6)
    }
}

// MARK: - Floating Action Dock (iPhone)

public struct PPServiceFloatingActionDock: View {
    @ObservedObject var viewModel: PPServiceEditorViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showRequirementsAlert: Bool = false

    public var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Financial & Live Status Module
            VStack(alignment: .leading, spacing: 3) {
                // Readiness / Requirement Pill
                HStack(spacing: 5) {
                    Circle()
                        .fill(viewModel.isValid ? AdminSurface.emerald : AdminSurface.amber)
                        .frame(width: 7, height: 7)

                    Text(viewModel.isValid
                         ? Language.get("Service_Ready_To_Save", alter: "مكتمل وجاهز للاعتماد")
                         : (viewModel.validationErrors.first ?? Language.get("Service_Needs_Completion", alter: "يرجى إكمال الحقول")))
                        .font(Font.custom("Beiruti-Bold", size: 12, relativeTo: .caption))
                        .foregroundColor(viewModel.isValid ? AdminSurface.emerald : AdminSurface.amber)
                        .fixedSize(horizontal: false, vertical: true)
                }

                // Price Master Display
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(String(format: "%.2f", viewModel.parsedPrice))
                        .font(Font.custom("Beiruti-Bold", size: 23, relativeTo: .title3))
                        .foregroundColor(AdminSurface.primaryText)

                    Text(Language.isRTL() ? "ر.ق" : "QAR")
                        .font(Font.custom("Beiruti-Bold", size: 11, relativeTo: .caption2))
                        .foregroundColor(AdminSurface.primary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AdminSurface.primary.opacity(0.12), in: Capsule())
                }
            }


            // Primary Action Button (Sovereign Tactile Engine)
            Button(action: {
                if viewModel.isValid {
                    UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
                    viewModel.save()
                } else {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    showRequirementsAlert = true
                }
            }) {
                HStack(spacing: 8) {
                    if viewModel.isSubmitting {
                        ProgressView()
                            .tint(.white)
                            .scaleEffect(0.85)
                    } else if viewModel.isValid {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 16, weight: .bold))
                    } else {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundColor(AdminSurface.amber)
                    }

                    Text(viewModel.isSubmitting
                         ? Language.get("Service_Saving", alter: "جارٍ الحفظ...")
                         : (viewModel.isValid
                            ? (viewModel.isEditing
                               ? Language.get("Service_Update_Action", alter: "تحديث الخدمة")
                               : Language.get("Service_Save_Action", alter: "حفظ واعتماد"))
                            : Language.get("Service_Needs_Completion", alter: "إكمال الحقول")))
                        .font(Font.custom("Beiruti-Bold", size: 16, relativeTo: .headline))
                }
                .foregroundColor(viewModel.isValid ? .white : AdminSurface.secondaryText)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(viewModel.isValid ? AdminSurface.primary : AdminSurface.control, in: RoundedRectangle(cornerRadius: 15))
            }
            .disabled(viewModel.isSubmitting)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(AdminSurface.surface)
        .overlay(alignment: .top) { Rectangle().fill(AdminSurface.hairline.opacity(0.5)).frame(height: 1) }
        .alert(isPresented: $showRequirementsAlert) {
            Alert(
                title: Text(Language.get("Service_Requirements_Title", alter: "الحقول المطلوبة للاعتماد")),
                message: Text(viewModel.validationErrors.joined(separator: "\n• ")),
                dismissButton: .default(Text(Language.get("OK", alter: "حسناً")))
            )
        }
    }
}

// MARK: - Photos & Camera Picker Sheet

public struct PPServicePhotoPickerSheet: UIViewControllerRepresentable {
    public let isCamera: Bool
    public let onImageSelected: @MainActor @Sendable (UIImage) -> Void
    var onLoading: (@MainActor @Sendable (Bool) -> Void)? = nil
    var onFailure: (@MainActor @Sendable () -> Void)? = nil
    var galleryThumbnail = false

    public func makeUIViewController(context: Context) -> UIViewController {
        if isCamera && UIImagePickerController.isSourceTypeAvailable(.camera) {
            let picker = UIImagePickerController()
            picker.sourceType = .camera
            picker.delegate = context.coordinator
            return picker
        } else {
            var config = PHPickerConfiguration()
            config.filter = .images
            config.selectionLimit = 1
            let picker = PHPickerViewController(configuration: config)
            picker.delegate = context.coordinator
            return picker
        }
    }

    public func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}

    public func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    @MainActor public class Coordinator: NSObject, PHPickerViewControllerDelegate, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: PPServicePhotoPickerSheet

        init(_ parent: PPServicePhotoPickerSheet) {
            self.parent = parent
        }

        public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            guard let provider = results.first?.itemProvider else { return }
            guard provider.canLoadObject(ofClass: UIImage.self) else {
                parent.onFailure?()
                return
            }
            let selected = parent.onImageSelected
            let loading = parent.onLoading
            let failure = parent.onFailure
            let thumbnail = parent.galleryThumbnail
            loading?(true)
            // Keep the callbacks alive after the picker dismisses its coordinator.
            provider.loadObject(ofClass: UIImage.self) { image, _ in
                let source = image as? UIImage
                let photo = thumbnail
                    ? source?.preparingThumbnail(of: CGSize(width: 1600, height: 1600)) ?? source
                    : source
                DispatchQueue.main.async {
                    if let photo { selected(photo) } else { failure?() }
                    loading?(false)
                }
            }
        }

        public func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey : Any]) {
            picker.dismiss(animated: true)
            if let img = info[.originalImage] as? UIImage {
                parent.onImageSelected(img)
            }
        }

        public func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            picker.dismiss(animated: true)
        }
    }
}

// MARK: - Objective-C Hosting Bridge

@objc @MainActor
public final class PPServiceEditorHostingBridge: NSObject {
    @objc public static func makeViewController(
        service: PPServiceModel?,
        onDismiss: @escaping @Sendable () -> Void,
        onSuccess: @escaping @Sendable () -> Void
    ) -> UIViewController {
        let viewModel = PPServiceEditorViewModel(
            service: service,
            onDismiss: onDismiss,
            onSuccess: onSuccess
        )
        let screen = PPServiceEditorScreen(viewModel: viewModel)
        let host = UIHostingController(rootView: screen)
        host.view.backgroundColor = .clear
        return host
    }
}
