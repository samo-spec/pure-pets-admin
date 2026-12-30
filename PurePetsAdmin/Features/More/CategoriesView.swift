//
//  CategoriesView.swift
//  PurePetsAdmin
//
//  - Tier 1: MainKindsCollection/{mainKindDocID} (Species / Root Categories)
//  - Tier 2: SubKinds/{subKindDocID} (Breeds & SubKinds) + synced to SubKindsArray
//  - Tier 3: SubSubKinds/{subSubDocID} (Sub-Varieties & Precision Strains)
//  - Tier 4: Items/{itemDocID} (Specifications, Traits & Gender Characteristics)
//

import SwiftUI
import FirebaseFirestore
import FirebaseFunctions
import FirebaseAuth
import FirebaseStorage
import PhotosUI

// MARK: - 1. Domain Models

/// Level 1: MainKind (Species / Category)
struct AdminCategoryItem: Identifiable, Equatable, Sendable {
    var id: String { documentID.isEmpty ? "\(numericID)" : documentID }
    var documentID: String
    var numericID: Int
    var sortingKey: Int
    var nameAr: String
    var nameEn: String
    var iconName: String
    var imageName: String
    var imageUrl: String
    var lightenAmount: Double
    var professionalAngle: Double
    var isVisible: Bool
    var isEligibleForAdoption: Bool = false
    var subKinds: [AdminSubKindItem]
    var colorHex: String

    var localizedName: String {
        if Language.isRTL() {
            return !nameAr.isEmpty ? nameAr : nameEn
        } else {
            return !nameEn.isEmpty ? nameEn : nameAr
        }
    }

    var secondaryName: String {
        if Language.isRTL() {
            return !nameEn.isEmpty ? nameEn : ""
        } else {
            return !nameAr.isEmpty ? nameAr : ""
        }
    }

    var accentColor: Color {
        if !colorHex.isEmpty {
            return Color(hex: colorHex)
        }
        let palette: [Color] = [
            Color(red: 0.94, green: 0.44, blue: 0.28), // Coral orange
            Color(red: 0.25, green: 0.65, blue: 0.85), // Cyan azure
            Color(red: 0.48, green: 0.78, blue: 0.35), // Emerald green
            Color(red: 0.88, green: 0.62, blue: 0.22), // Golden amber
            Color(red: 0.60, green: 0.45, blue: 0.88), // Royal violet
            Color(red: 0.92, green: 0.38, blue: 0.55), // Rose ruby
            Color(red: 0.30, green: 0.75, blue: 0.65), // Teal mint
            Color(red: 0.75, green: 0.50, blue: 0.35)  // Desert sand
        ]
        let idx = abs(numericID % palette.count)
        return palette[idx]
    }

    var resolvedIconName: String {
        let lower = "\(nameAr) \(nameEn) \(localizedName)".lowercased()
        if lower.contains("كلب") || lower.contains("كلاب") || lower.contains("dog") || numericID == 6 {
            return "dog.fill"
        }
        if lower.contains("قط") || lower.contains("قطط") || lower.contains("cat") || numericID == 5 {
            return "cat.fill"
        }
        if lower.contains("طير") || lower.contains("طيور") || lower.contains("bird") || numericID == 1 || numericID == 11 {
            return "bird.fill"
        }
        if lower.contains("سمك") || lower.contains("أسماك") || lower.contains("fish") || numericID == 7 {
            return "fish.fill"
        }
        if lower.contains("أرنب") || lower.contains("ارنب") || lower.contains("rabbit") || lower.contains("hare") {
            return "hare.fill"
        }
        if lower.contains("سلحفاة") || lower.contains("turtle") || lower.contains("tortoise") {
            return "tortoise.fill"
        }
        if lower.contains("خيل") || lower.contains("حصان") || lower.contains("horse") || numericID == 3 {
            return "figure.equestrian.sports"
        }
        // Fallback: preserve currently configured SF Symbol if valid
        if !iconName.isEmpty, UIImage(systemName: iconName) != nil {
            return iconName
        }
        return "pawprint.fill"
    }

    static func fromSnapshot(_ doc: DocumentSnapshot) -> AdminCategoryItem? {
        guard let data = doc.data() else { return nil }
        return fromDictionary(data, documentID: doc.documentID)
    }

    static func fromDictionary(_ data: [String: Any], documentID: String) -> AdminCategoryItem {
        let numID = (data["ID"] as? NSNumber)?.intValue ?? 0
        let sortKey = (data["sortingKey"] as? NSNumber)?.intValue ?? numID
        let ar = data["KindNameAr"] as? String ?? ""
        let en = data["KindNameEn"] as? String ?? (data["KindName"] as? String ?? "")
        let icon = data["KindIconName"] as? String ?? ""
        let imgName = data["KindImageNamed"] as? String ?? ""
        let imgUrl = data["KindImageUrl"] as? String ?? ""
        let lighten = (data["LightenAmount"] as? NSNumber)?.doubleValue ?? 0.25
        let angle = (data["professionalAngle"] as? NSNumber)?.doubleValue ?? 0.0
        let visible = (data["is_visible_in_user_app"] as? Bool) ?? true
        let adoptionEligible = (data["is_eligible_for_adoption"] as? Bool) ?? false
        let petColor = data["PetColor"] as? String ?? ""

        var subKinds: [AdminSubKindItem] = []
        if let rawSub = data["SubKindsArray"] as? [[String: Any]] {
            subKinds = rawSub.compactMap { AdminSubKindItem.fromDictionary($0) }
        }

        return AdminCategoryItem(
            documentID: documentID,
            numericID: numID,
            sortingKey: sortKey,
            nameAr: ar,
            nameEn: en,
            iconName: icon,
            imageName: imgName,
            imageUrl: imgUrl,
            lightenAmount: lighten,
            professionalAngle: angle,
            isVisible: visible,
            isEligibleForAdoption: adoptionEligible,
            subKinds: subKinds,
            colorHex: petColor
        )
    }

    func toFirestoreDictionary() -> [String: Any] {
        return [
            "ID": numericID,
            "sortingKey": sortingKey,
            "KindNameAr": nameAr,
            "KindNameEn": nameEn,
            "KindName": !nameEn.isEmpty ? nameEn : nameAr,
            "KindIconName": iconName,
            "KindImageNamed": imageName,
            "KindImageUrl": imageUrl,
            "LightenAmount": lightenAmount,
            "professionalAngle": professionalAngle,
            "is_visible_in_user_app": isVisible,
            "is_eligible_for_adoption": isEligibleForAdoption,
            "PetColor": colorHex,
            "SubKindsArray": subKinds.map { $0.toDictionary() }
        ]
    }
}

/// Level 2: SubKind (Breed / Variety)
struct AdminSubKindItem: Identifiable, Equatable, Sendable {
    var id: String
    var numericID: Int
    var mainKindID: Int
    var nameAr: String
    var nameEn: String
    var iconUrl: String
    var iconName: String
    var imageName: String
    var adultHood: Int
    var haveSubSub: Int
    var haveItems: Int

    var localizedName: String {
        if Language.isRTL() {
            return !nameAr.isEmpty ? nameAr : nameEn
        } else {
            return !nameEn.isEmpty ? nameEn : nameAr
        }
    }

    var secondaryName: String {
        if Language.isRTL() {
            return !nameEn.isEmpty ? nameEn : ""
        } else {
            return !nameAr.isEmpty ? nameAr : ""
        }
    }

    static func fromSnapshot(_ doc: DocumentSnapshot) -> AdminSubKindItem? {
        guard let dict = doc.data() else { return nil }
        var item = fromDictionary(dict)
        item.id = doc.documentID
        return item
    }

    static func fromDictionary(_ dict: [String: Any]) -> AdminSubKindItem {
        let numID = (dict["ID"] as? NSNumber)?.intValue ?? 0
        let mainID = (dict["MainKindID"] as? NSNumber)?.intValue ?? 0
        let ar = dict["SubKindNameAr"] as? String ?? ""
        let en = dict["SubKindNameEn"] as? String ?? ""
        let iconUrl = dict["subKindIconUrl"] as? String ?? (dict["SubKindIconUrl"] as? String ?? "")
        let iconName = dict["subKindIcon"] as? String ?? ""
        let imgName = dict["SubKindImageName"] as? String ?? ""
        let adult = (dict["adultHood"] as? NSNumber)?.intValue ?? 12
        let subSub = (dict["have_subSub"] as? NSNumber)?.intValue ?? 0
        let items = (dict["have_items"] as? NSNumber)?.intValue ?? 0

        return AdminSubKindItem(
            id: "\(numID)",
            numericID: numID,
            mainKindID: mainID,
            nameAr: ar,
            nameEn: en,
            iconUrl: iconUrl,
            iconName: iconName,
            imageName: imgName,
            adultHood: adult,
            haveSubSub: subSub,
            haveItems: items
        )
    }

    func toDictionary() -> [String: Any] {
        return [
            "ID": numericID,
            "MainKindID": mainKindID,
            "SubKindNameAr": nameAr,
            "SubKindNameEn": nameEn,
            "subKindIconUrl": iconUrl,
            "subKindIcon": iconName,
            "SubKindImageName": imageName,
            "adultHood": adultHood,
            "have_subSub": haveSubSub,
            "have_items": haveItems
        ]
    }
}

/// Level 3: SubSubKind (Sub-Variety / Strain)
struct AdminSubSubKindItem: Identifiable, Equatable, Sendable {
    var id: String
    var numericID: Int
    var subKindID: Int
    var nameAr: String
    var nameEn: String
    var imageUrl: String = ""

    var localizedName: String {
        if Language.isRTL() {
            return !nameAr.isEmpty ? nameAr : nameEn
        } else {
            return !nameEn.isEmpty ? nameEn : nameAr
        }
    }

    var secondaryName: String {
        if Language.isRTL() {
            return !nameEn.isEmpty ? nameEn : ""
        } else {
            return !nameAr.isEmpty ? nameAr : ""
        }
    }

    static func fromSnapshot(_ doc: DocumentSnapshot) -> AdminSubSubKindItem? {
        guard let data = doc.data() else { return nil }
        let numID = (data["ID"] as? NSNumber)?.intValue ?? 0
        let sID = (data["subKindID"] as? NSNumber)?.intValue ?? 0
        let ar = data["nameAr"] as? String ?? ""
        let en = data["nameEn"] as? String ?? ""
        let img = data["imageUrl"] as? String ?? (data["iconUrl"] as? String ?? "")

        return AdminSubSubKindItem(
            id: doc.documentID,
            numericID: numID,
            subKindID: sID,
            nameAr: ar,
            nameEn: en,
            imageUrl: img
        )
    }

    func toDictionary() -> [String: Any] {
        return [
            "ID": numericID,
            "subKindID": subKindID,
            "nameAr": nameAr,
            "nameEn": nameEn,
            "imageUrl": imageUrl
        ]
    }
}

/// Level 4: SubKindItemDetail (Item / Specification & Gender Traits)
struct AdminSubKindItemDetail: Identifiable, Equatable, Sendable {
    var id: String
    var numericID: Int
    var subSubKindID: Int
    var itemNameAr: String
    var itemNameEn: String
    var male: String
    var female: String
    var imageUrl: String = ""

    var localizedName: String {
        if Language.isRTL() {
            return !itemNameAr.isEmpty ? itemNameAr : itemNameEn
        } else {
            return !itemNameEn.isEmpty ? itemNameEn : itemNameAr
        }
    }

    var secondaryName: String {
        if Language.isRTL() {
            return !itemNameEn.isEmpty ? itemNameEn : ""
        } else {
            return !itemNameAr.isEmpty ? itemNameAr : ""
        }
    }

    static func fromSnapshot(_ doc: DocumentSnapshot) -> AdminSubKindItemDetail? {
        guard let data = doc.data() else { return nil }
        let numID = (data["ID"] as? NSNumber)?.intValue ?? 0
        let sID = (data["subSubKindID"] as? NSNumber)?.intValue ?? 0
        let ar = data["itemNameAr"] as? String ?? ""
        let en = data["itemNameEn"] as? String ?? ""
        let m = data["Male"] as? String ?? ""
        let f = data["Female"] as? String ?? ""
        let img = data["imageUrl"] as? String ?? (data["iconUrl"] as? String ?? "")

        return AdminSubKindItemDetail(
            id: doc.documentID,
            numericID: numID,
            subSubKindID: sID,
            itemNameAr: ar,
            itemNameEn: en,
            male: m,
            female: f,
            imageUrl: img
        )
    }

    func toDictionary() -> [String: Any] {
        return [
            "ID": numericID,
            "subSubKindID": subSubKindID,
            "itemNameAr": itemNameAr,
            "itemNameEn": itemNameEn,
            "Male": male,
            "Female": female,
            "imageUrl": imageUrl
        ]
    }
}

// MARK: - 2. Enums & Helpers

enum CategoryFilter: String, CaseIterable, Identifiable {
    case all = "all"
    case visible = "visible"
    case hidden = "hidden"
    case adoptionEligible = "adoption_eligible"
    case withSubKinds = "with_sub_kinds"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return Language.get("Categories_Filter_All", alter: "الكل")
        case .visible: return Language.get("Categories_Filter_Visible", alter: "ظاهر بالمتجر")
        case .hidden: return Language.get("Categories_Filter_Hidden", alter: "مخفي")
        case .adoptionEligible: return Language.get("Categories_Filter_Adoption", alter: "مؤهل للتبني")
        case .withSubKinds: return Language.get("Categories_Filter_WithSubKinds", alter: "مع سلالات")
        }
    }
}

enum CategoryViewMode: String, CaseIterable, Identifiable {
    case cards = "cards"
    case tree = "tree"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cards: return Language.get("Categories_ViewMode_Cards", alter: "بطاقات الفصائل")
        case .tree: return Language.get("Categories_ViewMode_Tree", alter: "الهيكل الشجري")
        }
    }

    var icon: String {
        switch self {
        case .cards: return "square.grid.2x2.fill"
        case .tree: return "list.bullet.indent"
        }
    }
}

private extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 128, 128, 128)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

// MARK: - 3. Master ViewModel

@MainActor
final class AdminCategoriesViewModel: ObservableObject {
    @Published private(set) var categories: [AdminCategoryItem] = []
    @Published private(set) var filteredCategories: [AdminCategoryItem] = []
    @Published var searchText: String = ""
    @Published var selectedFilter: CategoryFilter = .all
    @Published var viewMode: CategoryViewMode = .cards
    @Published private(set) var pendingCategories: Set<String> = []
    @Published private(set) var hasServerSnapshot = false
    private var generation = UUID()
    private var notice = UUID()
    @Published private(set) var isLoading: Bool = true
    @Published private(set) var errorMessage: String? = nil
    @Published private(set) var canManage: Bool = false
    @Published var toastMessage: String? = nil
    @Published var isErrorToast: Bool = false

    private nonisolated(unsafe) var listener: (any ListenerRegistration)?

    var totalCount: Int { categories.count }
    var visibleCount: Int { categories.filter { $0.isVisible }.count }
    var hiddenCount: Int { categories.filter { !$0.isVisible }.count }
    var adoptionEligibleCount: Int { categories.filter { $0.isEligibleForAdoption }.count }
    var totalBreedsCount: Int { categories.reduce(0) { $0 + $1.subKinds.count } }

    init() {
        evaluatePermissions()
    }

    deinit {
        listener?.remove()
    }

    func evaluatePermissions() {
        let staff = PPStaffAuth.shared().cachedCurrentStaff
        let hasManage = staff?.hasPermission(kStaffPermCategoriesManage) ?? false
        self.canManage = hasManage
    }

    // MARK: - Level 1: MainKinds Real-time Stream

    func ensureListening() {
        evaluatePermissions()
        if listener == nil { startListening() }
    }

    func startListening() {
        stopListening()
        let subscription = generation
        evaluatePermissions()
        isLoading = true
        hasServerSnapshot = false
        errorMessage = nil

        let query = Firestore.firestore().collection("MainKindsCollection").order(by: "sortingKey", descending: false)
        listener = query.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            Task { @MainActor in
                guard let self, self.generation == subscription else { return }
                self.isLoading = false
                if let error {
                    self.hasServerSnapshot = false
                    self.errorMessage = error.localizedDescription
                    return
                }
                guard let snapshot else { return }
                self.errorMessage = nil
                self.hasServerSnapshot = !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites
                let values = snapshot.documents.compactMap { AdminCategoryItem.fromSnapshot($0) }
                guard self.categories != values else { return }
                self.categories = values
                self.applyFilter()
            }
        }
    }

    func stopListening() {
        generation = UUID()
        listener?.remove()
        listener = nil
    }

    func applyFilter() {
        let query = taxonomyQuery(searchText)

        var list = categories

        switch selectedFilter {
        case .all:
            break
        case .visible:
            list = list.filter { $0.isVisible }
        case .hidden:
            list = list.filter { !$0.isVisible }
        case .adoptionEligible:
            list = list.filter { $0.isEligibleForAdoption }
        case .withSubKinds:
            list = list.filter { !$0.subKinds.isEmpty }
        }

        if !query.isEmpty {
            list = list.filter { item in
                Taxon.category(item).matches(query) || item.subKinds.contains { Taxon.breed($0).matches(query) }
            }
        }

        filteredCategories = list
    }

    func showToast(_ message: String, isError: Bool = false) {
        notice = UUID()
        let current = notice
        toastMessage = message
        UIAccessibility.post(notification: .announcement, argument: message)
        isErrorToast = isError
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) { [weak self] in
            if self?.notice == current {
                self?.toastMessage = nil
            }
        }
    }

    // MARK: - MainKind Actions

    func toggleVisibility(for item: AdminCategoryItem) {
        evaluatePermissions()
        guard canManage, hasServerSnapshot, categories.contains(item),
              pendingCategories.insert(item.id).inserted else { return }
        let newVisible = !item.isVisible
        let docID = item.documentID.isEmpty ? "\(item.numericID)" : item.documentID
        let itemID = item.id

        if let idx = categories.firstIndex(where: { $0.id == itemID }) {
            categories[idx].isVisible = newVisible
            applyFilter()
        }

        let payload: [String: Any] = [
            "commandId": UUID().uuidString,
            "categoryId": docID,
            "is_visible_in_user_app": newVisible
        ]
        Functions.functions(region: "us-central1")
            .httpsCallable("adminCategoryGovernanceCommand")
            .call(payload) { [weak self] _, error in
                Task { @MainActor in
                    self?.pendingCategories.remove(itemID)
                    if let error {
                        if let idx = self?.categories.firstIndex(where: { $0.id == itemID }) {
                            self?.categories[idx].isVisible = !newVisible
                            self?.applyFilter()
                        }
                        self?.showToast(error.localizedDescription, isError: true)
                    } else {
                        NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                        let msg = newVisible
                            ? Language.get("Categories_Toggled_Visible", alter: "تم تفعيل ظهور التصنيف بالمتجر")
                            : Language.get("Categories_Toggled_Hidden", alter: "تم إخفاء التصنيف من المتجر")
                        self?.showToast(msg)
                    }
                }
            }
    }

    func toggleAdoptionEligibility(for item: AdminCategoryItem) {
        evaluatePermissions()
        guard canManage, hasServerSnapshot, categories.contains(item),
              pendingCategories.insert(item.id).inserted else { return }
        let newEligible = !item.isEligibleForAdoption
        let docID = item.documentID.isEmpty ? "\(item.numericID)" : item.documentID
        let itemID = item.id

        if let idx = categories.firstIndex(where: { $0.id == itemID }) {
            categories[idx].isEligibleForAdoption = newEligible
            applyFilter()
        }

        let payload: [String: Any] = [
            "commandId": UUID().uuidString,
            "categoryId": docID,
            "is_eligible_for_adoption": newEligible
        ]
        Functions.functions(region: "us-central1")
            .httpsCallable("adminCategoryGovernanceCommand")
            .call(payload) { [weak self] _, error in
                Task { @MainActor in
                    self?.pendingCategories.remove(itemID)
                    if let error {
                        if let idx = self?.categories.firstIndex(where: { $0.id == itemID }) {
                            self?.categories[idx].isEligibleForAdoption = !newEligible
                            self?.applyFilter()
                        }
                        self?.showToast(error.localizedDescription, isError: true)
                    } else {
                        NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                        let msg = newEligible
                            ? Language.get("Categories_Adoption_Enabled", alter: "تم تفعيل أهلية التصنيف للتبني")
                            : Language.get("Categories_Adoption_Disabled", alter: "تم تعطيل أهلية التصنيف للتبني")
                        self?.showToast(msg)
                    }
                }
            }
    }

    // Reorder always operates on the full collection. A live change invalidates the draft.
    func commitOrder(_ reordered: [AdminCategoryItem], baseline: [AdminCategoryItem],
                     completion: @escaping @MainActor @Sendable (String?) -> Void) {
        evaluatePermissions()
        guard canManage, hasServerSnapshot, pendingCategories.isEmpty, categories == baseline,
              reordered.count == categories.count, Set(reordered.map(\.id)) == Set(categories.map(\.id)) else {
            completion(taxText("Tax_Changed"))
            return
        }

        let batch = Firestore.firestore().batch()
        for (index, item) in reordered.enumerated() {
            let docID = item.documentID.isEmpty ? "\(item.numericID)" : item.documentID
            let ref = Firestore.firestore().collection("MainKindsCollection").document(docID)
            batch.updateData(["sortingKey": index + 1], forDocument: ref)
        }

        let count = reordered.count
        batch.commit { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(error.localizedDescription)
                } else {
                    self?.showToast(Language.get("Categories_Reordered_Success", alter: "تم حفظ الترتيب الجديد بنجاح"))
                    self?.writeAuditLog(action: "reorder_categories", targetID: "batch", before: nil, after: ["count": count])
                    completion(nil)
                }
            }
        }
    }

    // The next numeric ID is a proposal. Check the document and its parent chain
    // in the same operation so an old sheet cannot replace a concurrent creation
    // or add a child beneath a deleted breed or variety.
    private func writeRecord(_ node: Taxon, at reference: DocumentReference, isNew: Bool = false,
                             deleting: Bool = false, completion: @escaping @Sendable (Error?) -> Void) {
        let conflict = NSError(domain: "AdminCategories", code: 409,
                               userInfo: [NSLocalizedDescriptionKey: taxText("Tax_Changed")])
        Firestore.firestore().runTransaction({ transaction, errorPointer -> Any? in
            do {
                var ancestor = reference.parent.parent
                while let parent = ancestor {
                    guard try transaction.getDocument(parent).exists else { throw conflict }
                    ancestor = parent.parent.parent
                }
                let current = try transaction.getDocument(reference)
                guard current.exists != isNew else { throw conflict }
                if !isNew, let number = current.data()?["ID"] as? NSNumber, number.intValue != node.number {
                    throw conflict
                }
                if deleting {
                    transaction.deleteDocument(reference)
                } else {
                    let fields: [String: Any]
                    switch node {
                    case .category(let item): fields = item.toFirestoreDictionary()
                    case .breed(let item): fields = item.toDictionary()
                    case .variety(let item): fields = item.toDictionary()
                    case .item(let item): fields = item.toDictionary()
                    }
                    transaction.setData(fields, forDocument: reference, merge: true)
                }
                return true
            } catch {
                errorPointer?.pointee = error as NSError
                return nil
            }
        }) { _, error in completion(error) }
    }

    func saveCategory(_ item: AdminCategoryItem, isNew: Bool, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية التعديل"))
            return
        }

        let docID = item.documentID.isEmpty ? "\(item.numericID)" : item.documentID
        guard !docID.isEmpty, item.numericID > 0 else {
            completion(false, Language.get("Category_Error_ID", alter: "يرجى إدخال معرف تصنيف صالح"))
            return
        }

        let payload = item.toFirestoreDictionary()
        let ref = Firestore.firestore().collection("MainKindsCollection").document(docID)

        if isNew {
            writeRecord(.category(item), at: ref, isNew: true) { [weak self] error in
                Task { @MainActor in
                    if let error {
                        completion(false, error.localizedDescription)
                    } else {
                        NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                        self?.writeAuditLog(action: "create_category", targetID: docID, before: nil, after: ["numericID": item.numericID, "nameAr": item.nameAr, "nameEn": item.nameEn, "is_visible_in_user_app": item.isVisible, "is_eligible_for_adoption": item.isEligibleForAdoption])
                        completion(true, Language.get("Category_Saved", alter: "تم حفظ التصنيف بنجاح"))
                    }
                }
            }
            return
        }

        // Server-authoritative governance + identity update via FIRECORE callable, paired with visual metadata sync
        var governancePayload: [String: Any] = [
            "commandId": UUID().uuidString,
            "categoryId": docID,
            "is_visible_in_user_app": item.isVisible,
            "is_eligible_for_adoption": item.isEligibleForAdoption,
            "sortingKey": item.sortingKey
        ]
        if !item.nameAr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            governancePayload["KindNameAr"] = item.nameAr.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if !item.nameEn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            governancePayload["KindNameEn"] = item.nameEn.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        Functions.functions(region: "us-central1")
            .httpsCallable("adminCategoryGovernanceCommand")
            .call(governancePayload) { _, govError in
                if let govError {
                    Task { @MainActor in
                        completion(false, govError.localizedDescription)
                    }
                    return
                }
                // The breed writer owns this projection, including edits from another device.
                var visualPayload = payload
                visualPayload.removeValue(forKey: "SubKindsArray")
                visualPayload.removeValue(forKey: "is_visible_in_user_app")
                visualPayload.removeValue(forKey: "is_eligible_for_adoption")
                ref.updateData(visualPayload) { error in
                    Task { @MainActor in
                        if error != nil {
                            completion(false, taxText("Tax_Partial"))
                        } else {
                            NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                            completion(true, Language.get("Category_Saved", alter: "تم حفظ التصنيف بنجاح"))
                        }
                    }
                }
            }
    }

    func deleteCategory(_ item: AdminCategoryItem, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية الحذف"))
            return
        }
        let docID = item.documentID.isEmpty ? "\(item.numericID)" : item.documentID

        let ref = Firestore.firestore().collection("MainKindsCollection").document(docID)
        writeRecord(.category(item), at: ref, deleting: true) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                    self?.writeAuditLog(action: "delete_category", targetID: docID, before: ["nameAr": item.nameAr, "nameEn": item.nameEn], after: nil)
                    completion(true, Language.get("Category_Deleted", alter: "تم حذف التصنيف بنجاح"))
                }
            }
        }
    }

    // MARK: - Level 2: SubKinds Subcollection Stream & Sync

    func listenToSubKinds(for mainKindDocID: String, onUpdate: @escaping @MainActor ([AdminSubKindItem], Bool, String?) -> Void) -> any ListenerRegistration {
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection").document(mainKindDocID).collection("SubKinds").order(by: "ID", descending: false)
        return ref.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
            Task { @MainActor in
                guard let snapshot, error == nil else {
                    onUpdate([], false, error?.localizedDescription ?? taxText("Tax_LoadError"))
                    return
                }
                let items = snapshot.documents.compactMap { AdminSubKindItem.fromSnapshot($0) }
                onUpdate(items, !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites, nil)
            }
        }
    }

    func saveSubKind(mainKindDocID: String, subKind: AdminSubKindItem, isNew: Bool, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية التعديل"))
            return
        }

        let docID = subKind.id.isEmpty ? "\(subKind.numericID)" : subKind.id
        let db = Firestore.firestore()
        let mainRef = db.collection("MainKindsCollection").document(mainKindDocID)
        let subRef = mainRef.collection("SubKinds").document(docID)

        let action = isNew ? "create_subkind" : "update_subkind"
        let target = "\(mainKindDocID)/\(docID)"

        writeRecord(.breed(subKind), at: subRef, isNew: isNew) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    // Sync with parent document SubKindsArray for consumer app parity
                    self?.syncParentSubKindsArray(mainKindDocID: mainKindDocID)
                    NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                    self?.writeAuditLog(action: action, targetID: target, before: nil, after: ["ID": subKind.numericID, "nameAr": subKind.nameAr, "nameEn": subKind.nameEn])
                    completion(true, Language.get("SubKind_Saved", alter: "تم حفظ السلالة بنجاح"))
                }
            }
        }
    }

    func deleteSubKind(mainKindDocID: String, subKind: AdminSubKindItem, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية الحذف"))
            return
        }

        let docID = subKind.id.isEmpty ? "\(subKind.numericID)" : subKind.id
        let db = Firestore.firestore()
        let mainRef = db.collection("MainKindsCollection").document(mainKindDocID)
        let subRef = mainRef.collection("SubKinds").document(docID)
        let target = "\(mainKindDocID)/\(docID)"

        writeRecord(.breed(subKind), at: subRef, deleting: true) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    self?.syncParentSubKindsArray(mainKindDocID: mainKindDocID)
                    NotificationCenter.default.post(name: NSNotification.Name("MainKindsUpdatedNotification"), object: nil)
                    self?.writeAuditLog(action: "delete_subkind", targetID: target, before: ["ID": subKind.numericID, "nameAr": subKind.nameAr, "nameEn": subKind.nameEn], after: nil)
                    completion(true, Language.get("SubKind_Deleted", alter: "تم حذف السلالة بنجاح"))
                }
            }
        }
    }

    private func syncParentSubKindsArray(mainKindDocID: String) {
        let db = Firestore.firestore()
        let mainRef = db.collection("MainKindsCollection").document(mainKindDocID)
        mainRef.collection("SubKinds").order(by: "ID", descending: false).getDocuments { snapshot, _ in
            guard let docs = snapshot?.documents else { return }
            let arr = docs.compactMap { AdminSubKindItem.fromSnapshot($0)?.toDictionary() }
            mainRef.updateData(["SubKindsArray": arr])
        }
    }

    // MARK: - Level 3: SubSubKinds Subcollection Stream

    func listenToSubSubKinds(mainKindDocID: String, subKindDocID: String, onUpdate: @escaping @MainActor ([AdminSubSubKindItem], Bool, String?) -> Void) -> any ListenerRegistration {
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .order(by: "ID", descending: false)

        return ref.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
            Task { @MainActor in
                guard let snapshot, error == nil else {
                    onUpdate([], false, error?.localizedDescription ?? taxText("Tax_LoadError"))
                    return
                }
                let items = snapshot.documents.compactMap { AdminSubSubKindItem.fromSnapshot($0) }
                onUpdate(items, !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites, nil)
            }
        }
    }

    func saveSubSubKind(mainKindDocID: String, subKindDocID: String, subSub: AdminSubSubKindItem, isNew: Bool, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية التعديل"))
            return
        }

        let docID = subSub.id.isEmpty ? "\(subSub.numericID)" : subSub.id
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .document(docID)

        let action = isNew ? "create_subsubkind" : "update_subsubkind"
        let target = "\(mainKindDocID)/\(subKindDocID)/\(docID)"

        writeRecord(.variety(subSub), at: ref, isNew: isNew) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    self?.writeAuditLog(action: action, targetID: target, before: nil, after: ["ID": subSub.numericID, "nameAr": subSub.nameAr, "nameEn": subSub.nameEn])
                    completion(true, Language.get("SubSubKind_Saved", alter: "تم حفظ التفريع بنجاح"))
                }
            }
        }
    }

    func deleteSubSubKind(mainKindDocID: String, subKindDocID: String, subSub: AdminSubSubKindItem, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية الحذف"))
            return
        }

        let docID = subSub.id.isEmpty ? "\(subSub.numericID)" : subSub.id
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .document(docID)
        let target = "\(mainKindDocID)/\(subKindDocID)/\(docID)"

        writeRecord(.variety(subSub), at: ref, deleting: true) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    self?.writeAuditLog(action: "delete_subsubkind", targetID: target, before: ["ID": subSub.numericID, "nameAr": subSub.nameAr, "nameEn": subSub.nameEn], after: nil)
                    completion(true, Language.get("SubSubKind_Deleted", alter: "تم حذف التفريع بنجاح"))
                }
            }
        }
    }

    // MARK: - Level 4: Items Subcollection Stream

    func listenToItems(mainKindDocID: String, subKindDocID: String, subSubDocID: String, onUpdate: @escaping @MainActor ([AdminSubKindItemDetail], Bool, String?) -> Void) -> any ListenerRegistration {
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .document(subSubDocID)
            .collection("Items")
            .order(by: "ID", descending: false)

        return ref.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
            Task { @MainActor in
                guard let snapshot, error == nil else {
                    onUpdate([], false, error?.localizedDescription ?? taxText("Tax_LoadError"))
                    return
                }
                let items = snapshot.documents.compactMap { AdminSubKindItemDetail.fromSnapshot($0) }
                onUpdate(items, !snapshot.metadata.isFromCache && !snapshot.metadata.hasPendingWrites, nil)
            }
        }
    }

    func saveItem(mainKindDocID: String, subKindDocID: String, subSubDocID: String, item: AdminSubKindItemDetail, isNew: Bool, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية التعديل"))
            return
        }

        let docID = item.id.isEmpty ? "\(item.numericID)" : item.id
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .document(subSubDocID)
            .collection("Items")
            .document(docID)

        let action = isNew ? "create_kind_item" : "update_kind_item"
        let target = "\(mainKindDocID)/\(subKindDocID)/\(subSubDocID)/\(docID)"

        writeRecord(.item(item), at: ref, isNew: isNew) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    self?.writeAuditLog(action: action, targetID: target, before: nil, after: ["ID": item.numericID, "itemNameAr": item.itemNameAr, "itemNameEn": item.itemNameEn])
                    completion(true, Language.get("KindItem_Saved", alter: "تم حفظ العنصر بنجاح"))
                }
            }
        }
    }

    func deleteItem(mainKindDocID: String, subKindDocID: String, subSubDocID: String, item: AdminSubKindItemDetail, completion: @escaping @MainActor @Sendable (Bool, String?) -> Void) {
        evaluatePermissions()
        guard canManage else {
            completion(false, Language.get("Permission_Denied", alter: "ليس لديك صلاحية الحذف"))
            return
        }

        let docID = item.id.isEmpty ? "\(item.numericID)" : item.id
        let db = Firestore.firestore()
        let ref = db.collection("MainKindsCollection")
            .document(mainKindDocID)
            .collection("SubKinds")
            .document(subKindDocID)
            .collection("SubSubKinds")
            .document(subSubDocID)
            .collection("Items")
            .document(docID)
        let target = "\(mainKindDocID)/\(subKindDocID)/\(subSubDocID)/\(docID)"

        writeRecord(.item(item), at: ref, deleting: true) { [weak self] error in
            Task { @MainActor in
                if let error {
                    completion(false, error.localizedDescription)
                } else {
                    self?.writeAuditLog(action: "delete_kind_item", targetID: target, before: ["ID": item.numericID, "itemNameAr": item.itemNameAr, "itemNameEn": item.itemNameEn], after: nil)
                    completion(true, Language.get("KindItem_Deleted", alter: "تم حذف العنصر بنجاح"))
                }
            }
        }
    }

    // MARK: - Audit Log Helper

    private func writeAuditLog(action: String, targetID: String, before: [String: Any]?, after: [String: Any]?) {
        let uid = Auth.auth().currentUser?.uid ?? ""
        var payload: [String: Any] = [
            "action": action,
            "targetCollection": "MainKindsCollection",
            "targetId": targetID,
            "adminUid": uid,
            "timestamp": FieldValue.serverTimestamp()
        ]
        if let before { payload["before"] = before }
        if let after { payload["after"] = after }

        Firestore.firestore().collection("AdminAuditLogs").document().setData(payload)
    }
}

// MARK: - One browsing path for the four existing document types

private func taxText(_ key: String) -> String {
    Language.get(key, alter: key)
}

private func taxonomyQuery(_ input: String) -> String {
    input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().map {
        $0.wholeNumberValue.map { String($0) } ?? String($0)
    }.joined()
}

private enum Taxon: Identifiable, Equatable, Sendable {
    case category(AdminCategoryItem)
    case breed(AdminSubKindItem)
    case variety(AdminSubSubKindItem)
    case item(AdminSubKindItemDetail)

    var id: String {
        switch self {
        case .category(let value): value.id
        case .breed(let value): value.id
        case .variety(let value): value.id
        case .item(let value): value.id
        }
    }

    var number: Int {
        switch self {
        case .category(let value): value.numericID
        case .breed(let value): value.numericID
        case .variety(let value): value.numericID
        case .item(let value): value.numericID
        }
    }

    var name: String {
        let text: String
        switch self {
        case .category(let value): text = value.localizedName
        case .breed(let value): text = value.localizedName
        case .variety(let value): text = value.localizedName
        case .item(let value): text = value.localizedName
        }
        return text.isEmpty ? "#\(number)" : text
    }

    var secondary: String {
        let text: String
        switch self {
        case .category(let value): text = value.secondaryName
        case .breed(let value): text = value.secondaryName
        case .variety(let value): text = value.secondaryName
        case .item(let value): text = value.secondaryName
        }
        return text == name ? "" : text
    }

    var photo: String {
        switch self {
        case .category(let value): value.imageUrl
        case .breed(let value): value.iconUrl
        case .variety(let value): value.imageUrl
        case .item(let value): value.imageUrl
        }
    }

    var symbol: String {
        switch self {
        case .category(let value):
            if !value.iconName.isEmpty, UIImage(systemName: value.iconName) != nil { return value.iconName }
            return value.resolvedIconName
        case .breed(let value):
            return UIImage(systemName: value.iconName) == nil ? "pawprint.fill" : value.iconName
        case .variety: return "leaf.fill"
        case .item: return "tag.fill"
        }
    }

    var tint: Color {
        if case .category(let value) = self { return value.accentColor }
        return AdminSurface.primary
    }

    var kind: String {
        switch self {
        case .category: taxText("Tax_Category")
        case .breed: taxText("Tax_Breed")
        case .variety: taxText("Tax_Variety")
        case .item: taxText("Tax_Item")
        }
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
            || secondary.localizedCaseInsensitiveContains(query)
            || String(number).contains(query) || id.lowercased().contains(query)
    }

    var summary: String {
        switch self {
        case .category(let value):
            var parts = [taxText(value.isVisible ? "Tax_Visible" : "Tax_Hidden")]
            if value.isEligibleForAdoption { parts.append(taxText("Tax_Adoption")) }
            parts.append(String(format: taxText("Tax_Order"), value.sortingKey))
            return parts.joined(separator: " · ")
        case .breed(let value):
            var parts: [String] = []
            if value.adultHood > 0 { parts.append(String(format: taxText("Tax_Maturity"), value.adultHood)) }
            if value.haveSubSub == 1 { parts.append(taxText("Tax_Varieties")) }
            if value.haveItems == 1 { parts.append(taxText("Tax_Items")) }
            return parts.joined(separator: " · ")
        case .variety:
            return ""
        case .item(let value):
            return [(value.male, "Tax_Male"), (value.female, "Tax_Female")].compactMap { text, key in
                text.isEmpty ? nil : String(format: taxText(key), text)
            }.joined(separator: "\n")
        }
    }
}

private typealias TaxonomyCompletion = @MainActor @Sendable (Bool, String?) -> Void

/// The path keeps Firestore document IDs separate from the numeric IDs stored in child fields.
private struct TaxonomyPath {
    var category: AdminCategoryItem
    var breed: AdminSubKindItem?
    var variety: AdminSubSubKindItem?

    var nodes: [Taxon] {
        [Taxon.category(category), breed.map(Taxon.breed), variety.map(Taxon.variety)].compactMap { $0 }
    }

    var title: String { nodes.map(\.name).joined(separator: "  /  ") }

    var childrenTitle: String {
        taxText(variety != nil ? "Tax_Items" : breed != nil ? "Tax_Varieties" : "Tax_Breeds")
    }

    var addTitle: String {
        taxText(variety != nil ? "Tax_AddItem" : breed != nil ? "Tax_AddVariety" : "Tax_AddBreed")
    }

    func child(_ node: Taxon) -> Self? {
        switch node {
        case .breed(let value): Self(category: category, breed: value)
        case .variety(let value): Self(category: category, breed: breed, variety: value)
        default: nil
        }
    }

    func newChild(_ number: Int) -> Taxon {
        if let variety {
            return .item(.init(id: String(number), numericID: number, subSubKindID: variety.numericID,
                               itemNameAr: "", itemNameEn: "", male: "", female: ""))
        }
        if let breed {
            return .variety(.init(id: String(number), numericID: number, subKindID: breed.numericID,
                                  nameAr: "", nameEn: ""))
        }
        return .breed(.init(id: String(number), numericID: number, mainKindID: category.numericID,
                            nameAr: "", nameEn: "", iconUrl: "", iconName: "", imageName: "",
                            adultHood: 12, haveSubSub: 0, haveItems: 0))
    }
}

/// Only expanded branches and open pages own a subscription. Ignore any callback
/// queued before a retry, collapse or change of parent.
@MainActor
private final class TaxonomyFeed: ObservableObject {
    @Published private(set) var rows: [Taxon] = []
    @Published private(set) var loading = true
    @Published private(set) var error: String?
    @Published private(set) var confirmed = false
    private nonisolated(unsafe) var listener: (any ListenerRegistration)?
    private var token = UUID()

    deinit { listener?.remove() }

    func stop() {
        token = UUID()
        listener?.remove()
        listener = nil
        confirmed = false
    }

    func listen(_ path: TaxonomyPath, using model: AdminCategoriesViewModel) {
        stop()
        loading = true
        error = nil
        let current = token
        let update: @MainActor ([Taxon], Bool, String?) -> Void = { [weak self] rows, live, failure in
            guard let self, current == self.token else { return }
            self.loading = false
            self.error = failure
            self.confirmed = live
            if failure == nil { self.rows = rows }
        }
        if let breed = path.breed, let variety = path.variety {
            listener = model.listenToItems(mainKindDocID: path.category.id, subKindDocID: breed.id,
                                            subSubDocID: variety.id) { update($0.map(Taxon.item), $1, $2) }
        } else if let breed = path.breed {
            listener = model.listenToSubSubKinds(mainKindDocID: path.category.id, subKindDocID: breed.id) {
                update($0.map(Taxon.variety), $1, $2)
            }
        } else {
            listener = model.listenToSubKinds(for: path.category.id) {
                update($0.map(Taxon.breed), $1, $2)
            }
        }
    }
}

private struct TaxonomyTarget: Identifiable {
    let id = UUID()
    let node: Taxon
    let parent: TaxonomyPath?
    var source: TaxonomyFeed? = nil
    var isNew = false
}

private func nextTaxonomyNumber(_ rows: [Taxon]) -> Int? {
    // A nonnumeric document ID can have a numeric field and vice versa.
    let last = rows.reduce(0) { max($0, $1.number, Int($1.id) ?? 0) }
    return last < Int.max ? last + 1 : nil
}

private extension AdminCategoriesViewModel {
    func persist(_ value: Taxon, under parent: TaxonomyPath?, isNew: Bool,
                 completion: @escaping TaxonomyCompletion) {
        switch value {
        case .category(let category):
            saveCategory(category, isNew: isNew, completion: completion)
        case .breed(let breed):
            guard let parent else { completion(false, taxText("Tax_Changed")); return }
            saveSubKind(mainKindDocID: parent.category.id, subKind: breed, isNew: isNew, completion: completion)
        case .variety(let variety):
            guard let parent, let breed = parent.breed else { completion(false, taxText("Tax_Changed")); return }
            saveSubSubKind(mainKindDocID: parent.category.id, subKindDocID: breed.id, subSub: variety,
                           isNew: isNew, completion: completion)
        case .item(let item):
            guard let parent, let breed = parent.breed, let variety = parent.variety else {
                completion(false, taxText("Tax_Changed"))
                return
            }
            saveItem(mainKindDocID: parent.category.id, subKindDocID: breed.id, subSubDocID: variety.id,
                     item: item, isNew: isNew, completion: completion)
        }
    }

    func remove(_ value: Taxon, under parent: TaxonomyPath?, completion: @escaping TaxonomyCompletion) {
        switch value {
        case .category(let category):
            deleteCategory(category, completion: completion)
        case .breed(let breed):
            guard let parent else { completion(false, taxText("Tax_Changed")); return }
            deleteSubKind(mainKindDocID: parent.category.id, subKind: breed, completion: completion)
        case .variety(let variety):
            guard let parent, let breed = parent.breed else { completion(false, taxText("Tax_Changed")); return }
            deleteSubSubKind(mainKindDocID: parent.category.id, subKindDocID: breed.id, subSub: variety, completion: completion)
        case .item(let item):
            guard let parent, let breed = parent.breed, let variety = parent.variety else {
                completion(false, taxText("Tax_Changed"))
                return
            }
            deleteItem(mainKindDocID: parent.category.id, subKindDocID: breed.id,
                       subSubDocID: variety.id, item: item, completion: completion)
        }
    }
}

// MARK: - Draft and destructive action boundaries

@MainActor
private final class TaxonomyActions: ObservableObject {
    @Published var draft: TaxonomyTarget?
    @Published var removal: TaxonomyTarget?
    @Published var deleting = false
    @Published var failure: String?

    func current(_ target: TaxonomyTarget, in viewModel: AdminCategoriesViewModel) -> Bool {
        guard viewModel.hasServerSnapshot, viewModel.canManage, !deleting else { return false }
        let rows: [Taxon]
        if let parent = target.parent {
            guard viewModel.categories.contains(where: { $0.id == parent.category.id }),
                  let source = target.source, source.confirmed else { return false }
            rows = source.rows
        } else {
            guard !viewModel.pendingCategories.contains(target.node.id) else { return false }
            rows = viewModel.categories.map(Taxon.category)
        }
        if target.isNew {
            return !rows.contains { $0.id == target.node.id || $0.number == target.node.number }
        }
        if case .category(var original) = target.node,
           let current = viewModel.categories.first(where: { $0.id == original.id }) {
            original.subKinds = current.subKinds
            return original == current
        }
        return rows.contains(target.node)
    }

    func delete(_ target: TaxonomyTarget, using viewModel: AdminCategoriesViewModel) {
        viewModel.evaluatePermissions()
        guard current(target, in: viewModel) else { failure = taxText("Tax_Changed"); return }
        deleting = true
        viewModel.remove(target.node, under: target.parent) { [weak self] success, message in
            self?.deleting = false
            if success { viewModel.showToast(taxText("Tax_Deleted")) }
            else { self?.failure = message ?? taxText("Tax_Changed") }
        }
    }
}

private struct TaxonomyPresentations: ViewModifier {
    @ObservedObject var actions: TaxonomyActions
    @ObservedObject var viewModel: AdminCategoriesViewModel

    func body(content: Content) -> some View {
        content
            .disabled(actions.deleting)
            .sheet(item: $actions.draft) { target in
                TaxonomyEditor(original: target.node, isNew: target.isNew,
                               ancestry: target.parent?.title ?? "", viewModel: viewModel) { value, completion in
                    viewModel.evaluatePermissions()
                    guard value.id == target.node.id, actions.current(target, in: viewModel) else {
                        completion(false, taxText("Tax_Changed"))
                        return
                    }
                    if case .category(let newCat) = value, target.isNew {
                        viewModel.saveCategory(newCat, isNew: true) { success, message in
                            completion(success, message)
                        }
                    } else {
                        viewModel.persist(value, under: target.parent, isNew: target.isNew, completion: completion)
                    }
                }
                .id(target.id)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            }
            .alert(taxText("Tax_DeleteTitle"), isPresented: Binding(
                get: { actions.removal != nil },
                set: { if !$0 { actions.removal = nil } }
            ), presenting: actions.removal) { target in
                Button(taxText("Tax_Delete"), role: .destructive) { actions.delete(target, using: viewModel) }
                Button(taxText("Tax_Cancel"), role: .cancel) {}
            } message: { target in
                let trail = (target.parent?.nodes ?? []) + [target.node]
                Text(String(format: taxText("Tax_DeleteBody"), trail.map(\.name).joined(separator: " / ")))
            }
            .alert(taxText("Tax_ActionFailed"), isPresented: Binding(
                get: { actions.failure != nil }, set: { if !$0 { actions.failure = nil } }
            )) {
                Button(taxText("Tax_OK"), role: .cancel) {}
            } message: {
                Text(actions.failure ?? "")
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if actions.deleting {
                    ProgressView(taxText("Tax_Deleting")).padding().frame(maxWidth: .infinity).background(.regularMaterial)
                } else if let message = viewModel.toastMessage {
                    HStack(spacing: 12) {
                        Image(systemName: viewModel.isErrorToast ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(viewModel.isErrorToast ? AdminSurface.danger : AdminSurface.emerald)
                        Text(message).font(AdminType.headline).frame(maxWidth: .infinity, alignment: .leading)
                        Button { viewModel.toastMessage = nil } label: {
                            Image(systemName: "xmark").frame(width: 44, height: 44)
                        }.accessibilityLabel(taxText("Tax_Close"))
                    }
                    .padding(.leading, 16).padding(.vertical, 6)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal, 16).padding(.bottom, 8)
                }
            }
    }
}

// MARK: - Shared visual language

private struct TaxonomyPortrait: View {
    let node: Taxon
    let side: CGFloat

    private var angle: Double {
        if case .category(let category) = node { return category.professionalAngle }
        return 0
    }

    private var lightness: Double {
        if case .category(let category) = node { return min(0.60, max(0.05, category.lightenAmount)) }
        return 0.09
    }

    var body: some View {
        let outline = UnevenRoundedRectangle(topLeadingRadius: side * 0.48, bottomLeadingRadius: side * 0.23,
                                             bottomTrailingRadius: side * 0.48, topTrailingRadius: side * 0.23)
        ZStack {
            outline.fill(node.tint.opacity(lightness))
            Group {
                if node.photo.isEmpty {
                    fallback
                } else {
                    AdminRemoteImage(urlString: node.photo, contentMode: .fit,
                                     targetSize: CGSize(width: side * 3, height: side * 3)) { fallback }
                }
            }
            .frame(width: side * 0.86, height: side * 0.86)
            .rotationEffect(.degrees(angle))
        }
        .frame(width: side, height: side)
        .clipShape(outline)
        .accessibilityHidden(true)
    }

    private var fallback: some View {
        Image(systemName: node.symbol)
            .font(.system(size: side * 0.43, weight: .medium))
            .foregroundStyle(AdminSurface.primaryText)
    }
}

private struct TaxonomyIdentity: View {
    let node: Taxon
    var compact = false
    var detailed = false
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 14))
        layout {
            TaxonomyPortrait(node: node, side: detailed ? 88 : compact ? 48 : 72)
            VStack(alignment: .leading, spacing: 3) {
                if detailed {
                    Text("\(node.kind)  ·  #\(node.number)")
                        .font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
                }
                Text(node.name).font(detailed ? AdminType.title : compact ? AdminType.title3 : AdminType.title2)
                    .foregroundStyle(AdminSurface.primaryText)
                if !node.secondary.isEmpty {
                    Text(node.secondary).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                }
                if !node.summary.isEmpty {
                    Text(node.summary).font(AdminType.footnoteBold).foregroundStyle(AdminSurface.secondaryText)
                        .padding(.top, 2)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct TaxonomySearch: View {
    @Binding var text: String
    let prompt: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").accessibilityHidden(true)
            TextField(prompt, text: $text)
                .focused($focused)
                .font(AdminType.body)
                .foregroundStyle(AdminSurface.primaryText)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .onSubmit { focused = false }
            if !text.isEmpty {
                Button { text = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 44, height: 44)
                }
                .accessibilityLabel(taxText("Tax_ClearSearch"))
            }
        }
        .padding(.leading, 14).padding(.trailing, text.isEmpty ? 14 : 2)
        .frame(minHeight: 48)
        .foregroundStyle(AdminSurface.secondaryText)
        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 15))
    }
}

private struct TaxonomyMessage: View {
    let symbol: String
    let title: String
    var action: String? = nil
    var retry: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            if let action, let retry {
                Button(action, action: retry).font(AdminType.headline).frame(minHeight: 44)
            }
        }
        .padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Pet Categories

private struct TaxonomyDestination: Identifiable {
    let id = UUID()
    let path: TaxonomyPath
    let source: TaxonomyFeed
}

@MainActor
public struct AdminCategoriesView: View {
    private let onDismiss: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var phase
    @StateObject private var model = AdminCategoriesViewModel()
    @StateObject private var actions = TaxonomyActions()
    @State private var destination: TaxonomyDestination?
    @State private var sorting = false
    @State private var expanded = Set<String>()

    public init(onDismiss: (() -> Void)? = nil) { self.onDismiss = onDismiss }

    private var canChange: Bool {
        model.hasServerSnapshot && model.pendingCategories.isEmpty && model.canManage
    }

    public var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        TaxonomySearch(text: $model.searchText, prompt: taxText("Tax_Search"))
                            .id("taxonomy-search")
                        sovereignTaxonomyActions
                        catalog
                    }
                    .frame(maxWidth: 840, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await MainActor.run { model.startListening() } }
                .onChange(of: model.searchText) { _, _ in
                    model.applyFilter()
                    scroll.scrollTo("taxonomy-search", anchor: .top)
                }
                .onChange(of: model.selectedFilter) { _, _ in
                    model.applyFilter()
                    scroll.scrollTo("taxonomy-search", anchor: .top)
                }
            }
        }
        .background(AdminSurface.surface.ignoresSafeArea())
        .foregroundStyle(AdminSurface.primaryText)
        .tint(AdminSurface.primary)
        .modifier(TaxonomyPresentations(actions: actions, viewModel: model))
        .fullScreenCover(item: $destination) { target in
            // Both the dashboard host and the SwiftUI router enter the same native stack.
            NavigationStack {
                TaxonomyPage(path: target.path, source: target.source, model: model, isRoot: true)
            }
            .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
            .tint(AdminSurface.primary)
        }
        .sheet(isPresented: $sorting) {
            TaxonomyOrder(model: model)
                .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        }
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .onAppear { model.ensureListening() }
        .onDisappear {
            if destination == nil && actions.draft == nil && !sorting { model.stopListening() }
        }
        .onChange(of: phase) { _, value in
            if value == .active { model.evaluatePermissions() }
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 10))
        return layout {
            HStack {
                Button {
                    if let onDismiss { onDismiss() } else { dismiss() }
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.headline)
                        .frame(width: 44, height: 44).background(AdminSurface.control, in: Circle())
                }
                .accessibilityLabel(taxText("Tax_Back"))
                if typeSize.isAccessibilitySize { Spacer(); addButton }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(taxText("Categories_Title")).font(AdminType.title2).accessibilityAddTraits(.isHeader)
                if !model.categories.isEmpty && !typeSize.isAccessibilitySize {
                    Text(String(format: taxText("Tax_Summary"), model.totalCount, model.totalBreedsCount))
                        .font(AdminType.footnote).foregroundStyle(AdminSurface.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !typeSize.isAccessibilitySize { addButton }
        }
        .buttonStyle(.plain)
        .frame(maxWidth: 840)
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var addButton: some View {
        if model.canManage {
            Button {
                guard canChange, let next = nextTaxonomyNumber(model.categories.map(Taxon.category)) else {
                    actions.failure = taxText("Tax_Changed")
                    return
                }
                let new = AdminCategoryItem(documentID: String(next), numericID: next, sortingKey: next,
                                            nameAr: "", nameEn: "", iconName: "pawprint.fill", imageName: "",
                                            imageUrl: "", lightenAmount: 0.25, professionalAngle: 0,
                                            isVisible: true, subKinds: [], colorHex: "#4A90E2")
                actions.draft = TaxonomyTarget(node: .category(new), parent: nil, isNew: true)
            } label: {
                Image(systemName: "plus").font(.headline).foregroundStyle(.white)
                    .frame(width: 44, height: 44).background(AdminSurface.primary, in: Circle())
            }
            .disabled(!canChange)
            .accessibilityLabel(taxText("Category_New"))
        }
    }

    private var sovereignTaxonomyActions: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
            : AnyLayout(HStackLayout(spacing: 8))
        return VStack(alignment: .leading, spacing: 0) {
            if typeSize.isAccessibilitySize {
                Text(String(format: taxText("Tax_Summary"), model.totalCount, model.totalBreedsCount))
                    .font(AdminType.footnote).padding(.top, 8)
            }
            layout {
                Menu {
                    Picker(taxText("Tax_Filter"), selection: $model.selectedFilter) {
                        ForEach(CategoryFilter.allCases) { filter in
                            Text("\(filter.title) · \(count(filter))").tag(filter)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text("\(model.selectedFilter.title) · \(model.filteredCategories.count)")
                        Image(systemName: "chevron.down").font(.caption.bold())
                    }
                    .font(AdminType.headline)
                    .frame(minHeight: 44)
                    .foregroundStyle(model.selectedFilter == .all ? AdminSurface.primaryText : AdminSurface.primary)
                }
                .accessibilityLabel(taxText("Tax_Filter"))
                .accessibilityValue("\(model.selectedFilter.title) · \(model.filteredCategories.count)")
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                HStack(spacing: 0) {
                    ForEach(CategoryViewMode.allCases) { mode in
                        Button { model.viewMode = mode } label: {
                            Image(systemName: mode.icon).frame(width: 44, height: 44)
                                .foregroundStyle(model.viewMode == mode ? AdminSurface.primary : AdminSurface.secondaryText)
                                .background(model.viewMode == mode ? AdminSurface.primary.opacity(0.09) : .clear,
                                            in: RoundedRectangle(cornerRadius: 13))
                        }
                        .accessibilityLabel(mode.title)
                        .accessibilityAddTraits(model.viewMode == mode ? .isSelected : [])
                    }
                    if model.canManage {
                        Button { sorting = true } label: {
                            Image(systemName: "arrow.up.arrow.down").frame(width: 44, height: 44)
                        }
                        .accessibilityLabel(taxText("Categories_Reorder_Mode"))
                        .disabled(!canChange || model.totalCount < 2)
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 8)
            Divider()
        }
    }

    private func count(_ filter: CategoryFilter) -> Int {
        switch filter {
        case .all: model.totalCount
        case .visible: model.visibleCount
        case .hidden: model.hiddenCount
        case .adoptionEligible: model.adoptionEligibleCount
        case .withSubKinds: model.categories.lazy.filter { !$0.subKinds.isEmpty }.count
        }
    }

    @ViewBuilder private var catalog: some View {
        if model.isLoading {
            ProgressView(taxText("Tax_Loading")).frame(maxWidth: .infinity).padding()
        } else if let error = model.errorMessage {
            TaxonomyMessage(symbol: "exclamationmark.triangle", title: error,
                            action: taxText("Tax_TryAgain"), retry: model.startListening)
        } else if !model.hasServerSnapshot {
            TaxonomyMessage(symbol: "icloud.slash", title: taxText("Tax_Waiting"),
                            action: taxText("Tax_TryAgain"), retry: model.startListening)
        } else if !model.canManage {
            TaxonomyMessage(symbol: "lock", title: taxText("Tax_ViewOnly"))
        }
        if model.filteredCategories.isEmpty {
            if model.hasServerSnapshot && !model.isLoading {
                if model.categories.isEmpty {
                    TaxonomyMessage(symbol: "pawprint", title: taxText("Tax_Empty"))
                } else {
                    TaxonomyMessage(symbol: "magnifyingglass", title: taxText("Tax_NoResults"),
                                    action: taxText("Tax_Reset")) {
                        model.searchText = ""
                        model.selectedFilter = .all
                    }
                }
            }
        } else if model.viewMode == .cards && model.searchText.isEmpty && !typeSize.isAccessibilitySize {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 24)], alignment: .leading, spacing: 0) {
                ForEach(model.filteredCategories) { category in
                    entry(category)
                }
            }
        } else {
            ForEach(model.filteredCategories) { category in entry(category) }
        }
    }

    private func entry(_ category: AdminCategoryItem) -> some View {
        VStack(spacing: 0) {
            AdminCategoryCardView(category: category, model: model, actions: actions,
                                  expanded: expanded.contains(category.id), toggle: {
                if !expanded.insert(category.id).inserted { expanded.remove(category.id) }
            }, open: { destination = $0 })
            Divider()
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct AdminCategoryCardView: View {
    let category: AdminCategoryItem
    @ObservedObject var model: AdminCategoriesViewModel
    @ObservedObject var actions: TaxonomyActions
    let expanded: Bool
    let toggle: () -> Void
    let open: (TaxonomyDestination) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var breeds = TaxonomyFeed()

    private var path: TaxonomyPath { TaxonomyPath(category: category) }
    private var node: Taxon { .category(category) }
    private var search: String { taxonomyQuery(model.searchText) }
    private var matching: [AdminSubKindItem] {
        guard !search.isEmpty else { return [] }
        return category.subKinds.filter { Taxon.breed($0).matches(search) }
    }
    private var tree: Bool { model.viewMode == .tree }
    private var automaticMatch: Bool { !matching.isEmpty && model.filteredCategories.count == 1 }
    private var showsChildren: Bool { expanded || automaticMatch }
    private var pending: Bool { model.pendingCategories.contains(category.id) }
    private var branchQuery: String {
        if automaticMatch && expanded { return "" }
        return matching.isEmpty ? "" : search
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 6) {
                if tree && !typeSize.isAccessibilitySize {
                    disclosure
                }
                Button { open(.init(path: path, source: breeds)) } label: {
                    TaxonomyIdentity(node: node, compact: tree)
                }
                .buttonStyle(.plain)
                .accessibilityHint(taxText("Tax_OpenCategory"))
                if pending {
                    ProgressView().frame(width: 44, height: 44)
                } else if model.canManage {
                    controls
                } else {
                    Image(systemName: "chevron.forward").foregroundStyle(AdminSurface.secondaryText)
                        .frame(width: 32, height: 44).accessibilityHidden(true)
                }
            }
            if !search.isEmpty && !showsChildren && !matching.isEmpty {
                Text(matching.prefix(3).map(\.localizedName).joined(separator: " · "))
                    .font(AdminType.headline).foregroundStyle(AdminSurface.primary)
                    .padding(.top, 8)
            }
            if !tree || typeSize.isAccessibilitySize {
                let layout = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                    : AnyLayout(HStackLayout(spacing: 12))
                layout {
                    disclosure
                    if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                    Button { open(.init(path: path, source: breeds)) } label: {
                        HStack(spacing: 6) {
                            Text(taxText("Tax_Open"))
                            Image(systemName: "chevron.forward").font(.caption.bold())
                        }
                        .frame(minHeight: 44)
                    }
                    .accessibilityLabel(String(format: taxText("Tax_OpenName"), node.name))
                }
                .font(AdminType.headline)
                .padding(.top, 8)
            }
            if showsChildren {
                AdminCategoryTreeBranch(path: path, source: breeds, model: model, tree: tree,
                                        query: branchQuery, open: open)
                    .padding(.top, tree ? 12 : 0)
            }
        }
        .padding(.top, tree ? 12 : 20)
        .padding(.bottom, 6)
        .onChange(of: showsChildren) { _, showing in if !showing { breeds.stop() } }
    }

    private var disclosure: some View {
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { toggle() }
        } label: {
            if tree && !typeSize.isAccessibilitySize {
                VStack(spacing: 2) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.forward").font(.footnote.bold())
                    Text(String(category.subKinds.count)).font(AdminType.footnoteBold).monospacedDigit()
                }
                .frame(minWidth: 44, minHeight: 48)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 14))
            } else {
                HStack(spacing: 7) {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold())
                    Text(disclosureTitle)
                }
                .frame(minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
        }
        .accessibilityLabel("\(node.name) · \(disclosureTitle)")
        .accessibilityValue(taxText(expanded ? "Tax_Expanded" : "Tax_Collapsed"))
    }

    private var disclosureTitle: String {
        if expanded { return taxText(automaticMatch ? "Tax_MatchesOnly" : "Tax_Collapse") }
        if !matching.isEmpty && !automaticMatch { return taxText("Tax_ShowMatches") }
        return String(format: taxText(automaticMatch ? "Tax_AllBreeds" : "Tax_BreedCount"), category.subKinds.count)
    }

    private var controls: some View {
        Menu {
            Button {
                actions.draft = TaxonomyTarget(node: node, parent: nil)
            } label: { Label(taxText("Category_Edit"), systemImage: "pencil") }
            Button { model.toggleVisibility(for: category) } label: {
                Label(taxText(category.isVisible ? "Tax_Hide" : "Tax_Show"),
                      systemImage: category.isVisible ? "eye.slash" : "eye")
            }
            Button { model.toggleAdoptionEligibility(for: category) } label: {
                Label(taxText(category.isEligibleForAdoption ? "Tax_NoAdoption" : "Tax_AllowAdoption"),
                      systemImage: category.isEligibleForAdoption ? "heart.slash" : "heart")
            }
            Divider()
            Button(role: .destructive) {
                actions.removal = TaxonomyTarget(node: node, parent: nil)
            } label: { Label(taxText("Categories_Delete_Category"), systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis").frame(width: 44, height: 44)
                .background(AdminSurface.control, in: Circle())
        }
        .disabled(!model.hasServerSnapshot)
        .accessibilityLabel(String(format: taxText("Tax_Actions"), node.name))
    }
}

private struct AdminCategoryTreeBranch: View {
    let path: TaxonomyPath
    @ObservedObject var source: TaxonomyFeed
    @ObservedObject var model: AdminCategoriesViewModel
    let tree: Bool
    let query: String
    let open: (TaxonomyDestination) -> Void

    private var filtered: [Taxon] { source.rows.filter { $0.matches(query) } }
    private var displayed: [Taxon] { tree || !query.isEmpty ? filtered : Array(filtered.prefix(6)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if source.loading {
                ProgressView(taxText("Tax_Loading")).padding(.vertical, 10)
            } else if let error = source.error {
                TaxonomyMessage(symbol: "exclamationmark.triangle", title: error, action: taxText("Tax_TryAgain")) {
                    source.listen(path, using: model)
                }
            } else if filtered.isEmpty {
                Text(taxText(source.confirmed ? (query.isEmpty ? "Tax_NoBreeds" : "Tax_NoBreedMatch") : "Tax_Waiting"))
                    .font(AdminType.callout).padding(.vertical, 12)
            }
            if source.rows.isEmpty && !source.confirmed {
                // Array entries are previews. Their synthetic IDs must never address a document.
                ForEach(Array(path.category.subKinds.filter { Taxon.breed($0).matches(query) }.prefix(6).enumerated()),
                        id: \.offset) { _, value in
                    Text(value.localizedName).font(AdminType.body).foregroundStyle(AdminSurface.secondaryText)
                }
            }
            ForEach(displayed) { node in
                if case .breed(let breed) = node {
                    TaxonomyBreedBranch(path: .init(category: path.category, breed: breed), breed: breed,
                                        source: source, model: model, showTree: tree || !query.isEmpty,
                                        singleMatch: !query.isEmpty && filtered.count == 1, open: open)
                }
            }
            if displayed.count < filtered.count {
                Button(String(format: taxText("Tax_AllBreeds"), filtered.count)) {
                    open(.init(path: path, source: source))
                }
                .font(AdminType.headline).frame(minHeight: 44)
            }
        }
        .padding(.leading, 16)
        .overlay(alignment: .leading) { Capsule().fill(path.category.accentColor.opacity(0.48)).frame(width: 2) }
        .padding(.leading, 8)
        .padding(.bottom, 12)
        .onAppear { source.listen(path, using: model) }
    }
}

private struct TaxonomyBreedBranch: View {
    let path: TaxonomyPath
    let breed: AdminSubKindItem
    @ObservedObject var source: TaxonomyFeed
    @ObservedObject var model: AdminCategoriesViewModel
    let showTree: Bool
    let singleMatch: Bool
    let open: (TaxonomyDestination) -> Void
    @StateObject private var varieties = TaxonomyFeed()
    @State private var disclosure: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var expanded: Bool { showTree && (disclosure ?? singleMatch) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button { open(.init(path: path, source: source)) } label: {
                    TaxonomyIdentity(node: .breed(breed), compact: true)
                }
                .buttonStyle(.plain)
                if showTree {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { disclosure = !expanded }
                    } label: {
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(taxText("Tax_Varieties"))
                    .accessibilityValue(taxText(expanded ? "Tax_Expanded" : "Tax_Collapsed"))
                }
            }
            if expanded {
                VStack(alignment: .leading, spacing: 0) {
                    if varieties.loading {
                        ProgressView(taxText("Tax_Loading"))
                    } else if let error = varieties.error {
                        TaxonomyMessage(symbol: "exclamationmark.triangle", title: error, action: taxText("Tax_TryAgain")) {
                            varieties.listen(path, using: model)
                        }
                    } else if varieties.rows.isEmpty {
                        Text(taxText(varieties.confirmed ? "Tax_NoVarieties" : "Tax_Waiting"))
                            .font(AdminType.callout).padding(.vertical, 8)
                    }
                    ForEach(varieties.rows) { node in
                        if let child = path.child(node) {
                            Button { open(.init(path: child, source: varieties)) } label: {
                                HStack {
                                    Text(node.name).font(AdminType.headline)
                                    Spacer()
                                    Image(systemName: "chevron.forward").font(.footnote)
                                }
                                .frame(minHeight: 44).contentShape(Rectangle())
                            }
                        }
                    }
                }
                .padding(.leading, 18)
                .overlay(alignment: .leading) { Rectangle().fill(AdminSurface.hairline).frame(width: 1) }
                .onAppear { varieties.listen(path, using: model) }
            }
        }
        .padding(.vertical, 6)
        .onChange(of: expanded) { _, showing in if !showing { varieties.stop() } }
    }
}

// MARK: - Drill down without opening an editable draft

private struct TaxonomyPage: View {
    let path: TaxonomyPath
    @ObservedObject var source: TaxonomyFeed
    @ObservedObject var model: AdminCategoriesViewModel
    var isRoot = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @StateObject private var children = TaxonomyFeed()
    @StateObject private var actions = TaxonomyActions()
    @State private var search = ""

    private var parent: TaxonomyPath? {
        if path.variety != nil { return .init(category: path.category, breed: path.breed) }
        if path.breed != nil { return .init(category: path.category) }
        return nil
    }

    private var subject: Taxon? {
        guard let category = model.categories.first(where: { $0.id == path.category.id }) else { return nil }
        if let variety = path.variety { return source.rows.first { $0.id == variety.id } }
        if let breed = path.breed { return source.rows.first { $0.id == breed.id } }
        return .category(category)
    }

    private var canWrite: Bool {
        model.canManage && model.hasServerSnapshot && (parent == nil || source.confirmed)
            && !model.pendingCategories.contains(path.category.id)
    }

    private var results: [Taxon] {
        let term = taxonomyQuery(search)
        return children.rows.filter { $0.matches(term) }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let subject {
                    let livePath = refreshedPath(subject)
                    header(subject, path: livePath)
                    Divider().padding(.vertical, 18)
                    childList(livePath)
                } else {
                    TaxonomyMessage(symbol: "exclamationmark.circle", title: taxText("Tax_Changed"),
                                    action: taxText("Tax_Back")) { dismiss() }
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await MainActor.run { children.listen(path, using: model) } }
        .background(AdminSurface.surface.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(subject?.name ?? path.childrenTitle)
        .toolbar {
            if isRoot {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").frame(minWidth: 44, minHeight: 44)
                    }.accessibilityLabel(taxText("Tax_Close"))
                }
            }
            if let subject {
                ToolbarItem(placement: .primaryAction) {
                    Button(taxText(model.canManage ? "Tax_Edit" : "Tax_Open")) {
                        actions.draft = TaxonomyTarget(node: subject, parent: parent, source: source)
                    }
                    .disabled(model.canManage && !canWrite)
                    .accessibilityLabel(String(format: taxText(model.canManage ? "Tax_EditName" : "Tax_OpenName"), subject.name))
                }
            }
        }
        .modifier(TaxonomyPresentations(actions: actions, viewModel: model))
        .onAppear {
            model.evaluatePermissions()
            if children.loading && children.rows.isEmpty { children.listen(path, using: model) }
        }
    }

    private func refreshedPath(_ node: Taxon) -> TaxonomyPath {
        var result = path
        if let category = model.categories.first(where: { $0.id == path.category.id }) {
            result.category = category
        }
        switch node {
        case .breed(let breed): result.breed = breed
        case .variety(let variety): result.variety = variety
        default: break
        }
        return result
    }

    @ViewBuilder private func header(_ node: Taxon, path: TaxonomyPath) -> some View {
        let trail = path.nodes.dropLast().map(\.name).joined(separator: "  /  ")
        if !trail.isEmpty {
            Text(trail).font(AdminType.headline).foregroundStyle(AdminSurface.secondaryText)
                .fixedSize(horizontal: false, vertical: true).padding(.bottom, 10)
        }
        TaxonomyIdentity(node: node, detailed: true)
        if !model.canManage {
            TaxonomyMessage(symbol: "lock", title: taxText("Tax_ViewOnly"))
        } else if !canWrite {
            TaxonomyMessage(symbol: "icloud.slash", title: source.error ?? model.errorMessage ?? taxText("Tax_Waiting"),
                            action: taxText("Tax_TryAgain")) {
                if let parent { source.listen(parent, using: model) }
                model.startListening()
            }
        }
    }

    @ViewBuilder private func childList(_ livePath: TaxonomyPath) -> some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 10))
        layout {
            Text(livePath.childrenTitle)
                .font(AdminType.title2).accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            if model.canManage {
                Button {
                    guard let next = nextTaxonomyNumber(children.rows) else {
                        actions.failure = taxText("Tax_Changed")
                        return
                    }
                    actions.draft = TaxonomyTarget(node: livePath.newChild(next), parent: livePath,
                                                   source: children, isNew: true)
                } label: {
                    Label(livePath.addTitle, systemImage: "plus").font(AdminType.headline).frame(minHeight: 44)
                }
                .disabled(!canWrite || !children.confirmed)
            }
        }
        .padding(.bottom, 12)

        if !children.rows.isEmpty || !search.isEmpty {
            TaxonomySearch(text: $search, prompt: taxText("Tax_ChildSearch"))
                .padding(.bottom, 8)
        }
        if children.loading {
            ProgressView(taxText("Tax_Loading")).padding(.vertical, 20)
        } else if let error = children.error {
            TaxonomyMessage(symbol: "exclamationmark.triangle", title: error, action: taxText("Tax_TryAgain")) {
                children.listen(livePath, using: model)
            }
        } else if !children.confirmed {
            TaxonomyMessage(symbol: "icloud.slash", title: taxText("Tax_Waiting"),
                            action: taxText("Tax_TryAgain")) { children.listen(livePath, using: model) }
        } else if results.isEmpty {
            if search.isEmpty {
                TaxonomyMessage(symbol: "list.bullet.indent", title: taxText(
                    livePath.variety != nil ? "Tax_NoItems" : livePath.breed != nil ? "Tax_NoVarieties" : "Tax_NoBreeds"
                ))
            } else {
                TaxonomyMessage(symbol: "magnifyingglass", title: taxText("Tax_NoResults"),
                                action: taxText("Tax_ClearSearch")) { search = "" }
            }
        }
        ForEach(results) { child in
            row(child, path: livePath)
            Divider()
        }
    }

    private func row(_ child: Taxon, path: TaxonomyPath) -> some View {
        let target = TaxonomyTarget(node: child, parent: path, source: children)
        return HStack(alignment: .top, spacing: 6) {
            if let next = path.child(child) {
                NavigationLink {
                    TaxonomyPage(path: next, source: children, model: model)
                } label: {
                    HStack {
                        TaxonomyIdentity(node: child, compact: true)
                        Image(systemName: "chevron.forward").font(.footnote)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Button { actions.draft = target } label: { TaxonomyIdentity(node: child, compact: true) }
                    .buttonStyle(.plain).disabled(model.canManage && (!canWrite || !children.confirmed))
            }
            if model.canManage {
                Menu {
                    Button { actions.draft = target } label: { Label(taxText("Tax_Edit"), systemImage: "pencil") }
                    Button(role: .destructive) {
                        actions.removal = target
                    } label: { Label(taxText("Tax_Delete"), systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(String(format: taxText("Tax_Actions"), child.name))
                .disabled(!canWrite || !children.confirmed)
            }
        }
        .padding(.vertical, 14)
    }
}

// MARK: - Review a complete order before committing it

private struct TaxonomyOrder: View {
    @ObservedObject var model: AdminCategoriesViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var baseline: [AdminCategoryItem]
    @State private var rows: [AdminCategoryItem]
    @State private var saving = false
    @State private var failure: String?
    @State private var discard = false

    init(model: AdminCategoriesViewModel) {
        self.model = model
        _baseline = State(initialValue: model.categories)
        _rows = State(initialValue: model.categories)
    }

    private var changed: Bool { rows != baseline }
    private var stale: Bool { !saving && (baseline != model.categories || !model.hasServerSnapshot) }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if stale || failure != nil {
                        TaxonomyMessage(symbol: "exclamationmark.triangle", title: failure ?? taxText("Tax_Changed"),
                                        action: taxText("Tax_Reload")) {
                            baseline = model.categories
                            rows = baseline
                            failure = nil
                            if !model.hasServerSnapshot { model.startListening() }
                        }
                    }
                    ForEach(rows) { row in
                        let index = rows.firstIndex { $0.id == row.id } ?? 0
                        HStack(spacing: 14) {
                            Text(String(index + 1)).monospacedDigit().foregroundStyle(AdminSurface.secondaryText)
                            TaxonomyPortrait(node: .category(row), side: 40)
                            Text(row.localizedName).font(AdminType.headline)
                        }
                        .frame(minHeight: 44)
                        .accessibilityElement(children: .combine)
                        .accessibilityAdjustableAction { direction in
                            switch direction {
                            case .increment where index + 1 < rows.count:
                                move(IndexSet(integer: index), index + 2)
                            case .decrement where index > 0:
                                move(IndexSet(integer: index), index - 1)
                            default: break
                            }
                        }
                    }
                    .onMove(perform: move)
                    .moveDisabled(stale || saving)
                } header: {
                    Text(taxText("Tax_ReorderHelp")).font(AdminType.callout).textCase(nil)
                }
            }
            .environment(\.editMode, .constant(.active))
            .disabled(saving)
            .navigationTitle(taxText("Categories_Reorder_Mode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(taxText("Tax_Cancel")) {
                        if changed { discard = true } else { dismiss() }
                    }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if saving { ProgressView() }
                    else {
                        Button(taxText("Tax_Save")) {
                            saving = true
                            failure = nil
                            model.commitOrder(rows, baseline: baseline) { error in
                                saving = false
                                if let error { failure = error } else { dismiss() }
                            }
                        }
                        .disabled(!changed || stale || !model.canManage)
                    }
                }
            }
            .confirmationDialog(taxText("TaxEdit_Unsaved"), isPresented: $discard, titleVisibility: .visible) {
                Button(taxText("TaxEdit_Discard"), role: .destructive) { dismiss() }
                Button(taxText("Tax_Cancel"), role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(saving || changed)
        .tint(AdminSurface.primary)
    }

    private func move(_ offsets: IndexSet, _ destination: Int) {
        guard !saving, !stale else { return }
        failure = nil
        rows.move(fromOffsets: offsets, toOffset: destination)
    }
}

// MARK: - Category, breed, variety and trait editor

private struct TaxonomyDraft: Equatable {
    var arabic = ""
    var english = ""
    var photo = ""
    var order = ""
    var visible = true
    var adoption = false
    var symbol = ""
    var hex = ""
    var angle = 0.0
    var lightness = 0.25
    var months = 12
    var varieties = 0
    var traits = 0
    var male = ""
    var female = ""

    init(_ original: Taxon) {
        switch original {
        case .category(let category):
            arabic = category.nameAr
            english = category.nameEn
            photo = category.imageUrl
            order = String(category.sortingKey)
            visible = category.isVisible
            adoption = category.isEligibleForAdoption
            symbol = category.iconName
            hex = category.colorHex
            angle = category.professionalAngle
            lightness = category.lightenAmount
        case .breed(let breed):
            arabic = breed.nameAr
            english = breed.nameEn
            photo = breed.iconUrl
            months = breed.adultHood
            varieties = breed.haveSubSub
            traits = breed.haveItems
        case .variety(let variety):
            arabic = variety.nameAr
            english = variety.nameEn
            photo = variety.imageUrl
        case .item(let item):
            arabic = item.itemNameAr
            english = item.itemNameEn
            photo = item.imageUrl
            male = item.male
            female = item.female
        }
    }

    var nameAr: String { arabic.trimmingCharacters(in: .whitespacesAndNewlines) }
    var nameEn: String { english.trimmingCharacters(in: .whitespacesAndNewlines) }
    var icon: String { symbol.trimmingCharacters(in: .whitespacesAndNewlines) }
    var colorCode: String { hex.trimmingCharacters(in: .whitespacesAndNewlines) }

    // Keep the entered text intact until validation so an invalid paste cannot change the order.
    var sortingKey: Int? {
        let value = order.trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.unicodeScalars.allSatisfy({ CharacterSet.decimalDigits.contains($0) }) else { return nil }
        return Int(value.compactMap(\.wholeNumberValue).map(String.init).joined())
    }

    // Copy the original record, preserving document identity, parent IDs and legacy metadata.
    func applying(to original: Taxon) -> Taxon {
        let url = photo.trimmingCharacters(in: .whitespacesAndNewlines)
        switch original {
        case .category(var category):
            category.nameAr = nameAr
            category.nameEn = nameEn
            category.imageUrl = url
            category.sortingKey = sortingKey ?? category.sortingKey
            category.isVisible = visible
            category.isEligibleForAdoption = adoption
            category.iconName = icon
            category.colorHex = colorCode
            category.professionalAngle = angle
            category.lightenAmount = lightness
            return .category(category)
        case .breed(var breed):
            breed.nameAr = nameAr
            breed.nameEn = nameEn
            breed.iconUrl = url
            breed.adultHood = months
            breed.haveSubSub = varieties
            breed.haveItems = traits
            return .breed(breed)
        case .variety(var variety):
            variety.nameAr = nameAr
            variety.nameEn = nameEn
            variety.imageUrl = url
            return .variety(variety)
        case .item(var item):
            item.itemNameAr = nameAr
            item.itemNameEn = nameEn
            item.imageUrl = url
            item.male = male
            item.female = female
            return .item(item)
        }
    }
}

@MainActor
private struct TaxonomyEditor: View {
    let original: Taxon
    let isNew: Bool
    let ancestry: String
    @ObservedObject var viewModel: AdminCategoriesViewModel
    let onSave: (Taxon, @escaping @MainActor @Sendable (Bool, String?) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: TaxonomyDraft
    @State private var working = false
    @State private var saving = false
    @State private var confirmingClose = false
    @State private var failure: String?
    @State private var invalidField: Field?
    @FocusState private var focus: Field?
    private enum Field: Hashable { case arabic, english, order, male, female, hex, symbol }

    init(
        original: Taxon, isNew: Bool, ancestry: String, viewModel: AdminCategoriesViewModel,
        onSave: @escaping (Taxon, @escaping @MainActor @Sendable (Bool, String?) -> Void) -> Void
    ) {
        self.original = original
        self.isNew = isNew
        self.ancestry = ancestry
        self.viewModel = viewModel
        self.onSave = onSave
        _draft = State(initialValue: TaxonomyDraft(original))
    }

    private var dirty: Bool { draft != TaxonomyDraft(original) }
    private var busy: Bool { saving || working }
    private var locked: Bool { busy || !viewModel.canManage }
    private var needsArabic: Bool {
        if case .category = original { return !isNew }
        return false
    }

    private var folder: String {
        switch original {
        case .category: return "categories"
        case .breed: return "subkinds"
        case .variety: return "subsubkinds"
        case .item: return "subkind_items"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                actions(scroll)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let message = notice {
                            warning(message).id("editorNotice")
                        }
                        identity
                            .disabled(locked)
                            .id("identity")
                        attributes
                            .disabled(locked)
                        Divider()
                        appearance
                            .id("appearance")
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: notice) { _, message in
                    if message != nil { scroll.scrollTo("editorNotice", anchor: .top) }
                }
            }
        }
        .font(AdminType.callout)
        .foregroundStyle(AdminSurface.primaryText)
        .background(AdminSurface.surface.ignoresSafeArea())
        .tint(AdminSurface.primary)
        .environment(\.layoutDirection, Language.isRTL() ? .rightToLeft : .leftToRight)
        .interactiveDismissDisabled(dirty || busy)
        .onAppear { viewModel.evaluatePermissions() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { viewModel.evaluatePermissions() }
        }
        .onChange(of: draft) { _, _ in
            failure = nil
            invalidField = nil
        }
        .confirmationDialog(taxText("TaxEdit_Unsaved"), isPresented: $confirmingClose, titleVisibility: .visible) {
            if viewModel.canManage {
                Button(taxText("TaxEdit_SaveClose")) { save() }
                    .disabled(busy)
            }
            Button(taxText("TaxEdit_Discard"), role: .destructive) {
                if !busy { dismiss() }
            }
            Button(taxText("TaxEdit_Keep"), role: .cancel) {}
        } message: {
            Text(isNew ? original.kind : original.name)
        }
    }

    private func actions(_ scroll: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    guard !busy else { return }
                    focus = nil
                    if dirty { confirmingClose = true } else { dismiss() }
                } label: {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(taxText("TaxEdit_Close"))
                .disabled(busy)
                Menu {
                    Button {
                        jump(to: "identity", in: scroll)
                    } label: { Label(taxText("Category_Names"), systemImage: "textformat") }
                    Button {
                        jump(to: "appearance", in: scroll)
                    } label: { Label(taxText("TaxEdit_Appearance"), systemImage: "photo") }
                } label: {
                    HStack(spacing: 6) {
                        if typeSize.isAccessibilitySize {
                            Image(systemName: "list.bullet")
                        } else {
                            title
                            Image(systemName: "chevron.down").font(.caption.bold())
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(taxText("Tax_Sections"))
                .disabled(busy)
                Spacer(minLength: 0)
                if saving {
                    ProgressView()
                        .accessibilityLabel(taxText("TaxEdit_Saving"))
                } else if viewModel.canManage {
                    Button(taxText(isNew ? "TaxEdit_Create" : "TaxEdit_Save")) { save() }
                        .font(AdminType.calloutBold)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(locked || (!isNew && !dirty))
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func jump(to anchor: String, in scroll: ScrollViewProxy) {
        focus = nil
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            scroll.scrollTo(anchor, anchor: .top)
        }
    }

    private var notice: String? {
        guard viewModel.canManage else { return dirty ? taxText("TaxEdit_Permission") : nil }
        return invalidField == nil ? failure : nil
    }

    private var title: some View {
        Text(viewModel.canManage
             ? String(format: taxText(isNew ? "TaxEdit_New" : "TaxEdit_Edit"), original.kind)
             : original.kind)
            .font(AdminType.headline)
            .accessibilityAddTraits(.isHeader)
    }

    private func warning(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.circle")
            .font(AdminType.callout)
            .foregroundStyle(AdminSurface.danger)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: 14) {
            if typeSize.isAccessibilitySize { title }
            VStack(alignment: .leading, spacing: 4) {
                if !ancestry.isEmpty {
                    Text(ancestry).foregroundStyle(AdminSurface.secondaryText)
                }
                if !isNew {
                    Text(original.name)
                        .font(AdminType.title)
                        .accessibilityAddTraits(.isHeader)
                }
                Label(String(format: taxText("TaxEdit_ID"), original.number), systemImage: "lock")
                    .font(AdminType.captionBold)
                    .foregroundStyle(AdminSurface.secondaryText)
            }
            field(taxText(needsArabic ? "TaxEdit_ArabicRequired" : "TaxEdit_Arabic"), $draft.arabic, .arabic)
            field(taxText("TaxEdit_English"), $draft.english, .english)
            if case .category = original {
                field(taxText("TaxEdit_Order"), $draft.order, .order)
            }
        }
    }

    @ViewBuilder private var attributes: some View {
        switch original {
        case .category:
            Divider()
            heading(taxText("TaxEdit_Store"))
            toggle(taxText("TaxEdit_Visible"), taxText("TaxEdit_VisibleHelp"), $draft.visible)
            toggle(taxText("TaxEdit_Adoption"), taxText("TaxEdit_AdoptionHelp"), $draft.adoption)
        case .breed:
            Divider()
            heading(taxText("TaxEdit_Properties"))
            let maturity = String(format: taxText("TaxEdit_Months"), draft.months)
            VStack(alignment: .leading, spacing: 6) {
                if typeSize.isAccessibilitySize { Text(maturity).accessibilityHidden(true) }
                Stepper {
                    if !typeSize.isAccessibilitySize { Text(maturity).fixedSize(horizontal: false, vertical: true) }
                } onIncrement: {
                    if draft.months < Int.max { draft.months += 1 }
                } onDecrement: {
                    if draft.months > 1 { draft.months -= 1 }
                }
                .accessibilityLabel(maturity)
            }
            toggle(taxText("TaxEdit_Varieties"), taxText("TaxEdit_VarietiesHelp"), flag($draft.varieties))
            toggle(taxText("TaxEdit_Traits"), taxText("TaxEdit_TraitsHelp"), flag($draft.traits))
        case .variety:
            EmptyView()
        case .item:
            Divider()
            heading(taxText("TaxEdit_Values"))
            field(taxText("TaxEdit_Male"), $draft.male, .male)
            field(taxText("TaxEdit_Female"), $draft.female, .female)
        }
    }

    private func flag(_ value: Binding<Int>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue == 1 }, set: { value.wrappedValue = $0 ? 1 : 0 })
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(AdminType.headline).accessibilityAddTraits(.isHeader)
    }

    private func toggle(_ title: String, _ help: String, _ binding: Binding<Bool>) -> some View {
        Toggle(isOn: binding) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(AdminType.calloutBold)
                Text(help).font(AdminType.subheadline).foregroundStyle(AdminSurface.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func field(_ title: String, _ value: Binding<String>, _ key: Field) -> some View {
        let multiline = key == .male || key == .female
        let direction: LayoutDirection = multiline ? (Language.isRTL() ? .rightToLeft : .leftToRight)
            : (key == .arabic ? .rightToLeft : .leftToRight)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(AdminType.calloutBold).accessibilityHidden(true)
            TextField("", text: value, axis: multiline ? .vertical : .horizontal)
                .lineLimit(multiline ? 2...8 : 1...4)
                .environment(\.layoutDirection, direction)
                .focused($focus, equals: key)
                .keyboardType(key == .order ? .numberPad : .default)
                .textInputAutocapitalization(key == .english ? .words : .never)
                .autocorrectionDisabled(!multiline)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(minHeight: 48)
                .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(focus == key ? AdminSurface.primary : AdminSurface.hairline, lineWidth: 1)
                }
                .accessibilityLabel(title)
            if invalidField == key, let failure { warning(failure) }
        }
    }

    // Keep the uploader mounted while a URL or transfer needs attention.
    // It owns retry and undo. All competing actions stay locked until it finishes.
    private var appearance: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading(taxText("TaxEdit_Appearance"))
            if case .category = original {
                sovereignSpeciesPreview
                categoryStyle
                    .disabled(locked)
            } else {
                artwork
            }
        }
    }

    private var artwork: some View {
        TaxonomyArtwork(
            url: $draft.photo, working: $working, folder: folder, tint: accent,
            symbol: previewSymbol, angle: draft.angle, lightness: draft.lightness
        )
        .disabled(saving || !viewModel.canManage)
    }

    @ViewBuilder
    private var sovereignSpeciesPreview: some View {
        let primary = Language.isRTL() ? draft.nameAr : draft.nameEn
        let secondary = Language.isRTL() ? draft.nameEn : draft.nameAr
        VStack(alignment: .leading, spacing: 4) {
            Text(primary.isEmpty ? (secondary.isEmpty ? original.kind : secondary) : primary)
                .font(AdminType.headline)
                .foregroundStyle(AdminSurface.primaryText)
            if !primary.isEmpty && !secondary.isEmpty { Text(secondary) }
            Label(taxText(draft.visible ? "TaxEdit_Shown" : "TaxEdit_Hidden"),
                  systemImage: draft.visible ? "eye" : "eye.slash")
                .font(AdminType.captionBold)
            if case .category(let category) = original {
                Text(String(format: taxText("TaxEdit_Breeds"), category.subKinds.count))
                    .font(AdminType.caption)
            }
        }
        .foregroundStyle(AdminSurface.secondaryText)
        .accessibilityElement(children: .combine)
        artwork
    }

    private var previewSymbol: String {
        if !draft.icon.isEmpty, UIImage(systemName: draft.icon) != nil { return draft.icon }
        if case .category(var category) = original {
            category.iconName = ""
            return category.resolvedIconName
        }
        return original.symbol
    }

    private var defaultAccent: Color {
        guard case .category(var category) = original else { return original.tint }
        category.colorHex = ""
        return category.accentColor
    }

    private var validHex: Bool {
        let raw = draft.colorCode
        let digits = raw.hasPrefix("#") ? raw.dropFirst() : raw[...]
        return digits.count == 6 && digits.allSatisfy { $0.isHexDigit }
    }

    private var accent: Color {
        validHex ? Color(hex: draft.colorCode) : defaultAccent
    }

    private var categoryStyle: some View {
        VStack(alignment: .leading, spacing: 16) {
            Divider()
            heading(taxText("TaxEdit_Adjust"))
            adjustment(taxText("TaxEdit_Angle"), $draft.angle, -45...45, 1, draft.angle.formatted(.number.precision(.fractionLength(0))) + "°")
            adjustment(taxText("TaxEdit_Background"), $draft.lightness, 0.05...0.60, 0.01, draft.lightness.formatted(.percent.precision(.fractionLength(0))))
            Button(taxText("TaxEdit_Reset")) {
                draft.angle = 0
                draft.lightness = 0.25
            }
            .frame(minHeight: 44)
            .disabled(draft.angle == 0 && draft.lightness == 0.25)
            Divider()
            heading(taxText("TaxEdit_Color"))
            swatches
            field(taxText("TaxEdit_Hex"), $draft.hex, .hex)
            Divider()
            heading(taxText("TaxEdit_Icon"))
            symbols
            field(taxText("TaxEdit_Symbol"), $draft.symbol, .symbol)
        }
    }

    private func adjustment(
        _ title: String, _ value: Binding<Double>, _ range: ClosedRange<Double>,
        _ step: Double, _ description: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(description).monospacedDigit()
            }
            .accessibilityHidden(true)
            Slider(value: value, in: range, step: step)
                .frame(minHeight: 44)
                .accessibilityLabel(title)
                .accessibilityValue(description)
        }
    }

    private var swatches: some View {
        let options = [
            ("", "TaxEdit_Default"), ("#C4264F", "TaxEdit_Crimson"), ("#0EA5E9", "TaxEdit_Sky"),
            ("#10B981", "TaxEdit_Emerald"), ("#F59E0B", "TaxEdit_Amber"), ("#8B5CF6", "TaxEdit_Violet"),
            ("#EC4899", "TaxEdit_Rose"), ("#14B8A6", "TaxEdit_Teal")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 48), spacing: 6)], spacing: 6) {
            ForEach(options, id: \.0) { code, label in
                let selected = draft.colorCode.uppercased() == code
                Button {
                    draft.hex = code
                } label: {
                    Circle()
                        .fill(code.isEmpty ? defaultAccent : Color(hex: code))
                        .frame(width: 30, height: 30)
                        .padding(4)
                        .overlay { if selected { Circle().stroke(AdminSurface.primaryText, lineWidth: 2) } }
                        .frame(minWidth: 48, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(taxText(label))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private var symbols: some View {
        let options = [
            ("dog.fill", "TaxEdit_Dog"), ("cat.fill", "TaxEdit_Cat"), ("bird.fill", "TaxEdit_Bird"),
            ("fish.fill", "TaxEdit_Fish"), ("hare.fill", "TaxEdit_Rabbit"), ("tortoise.fill", "TaxEdit_Tortoise"),
            ("pawprint.fill", "TaxEdit_Paw"), ("lizard.fill", "TaxEdit_Lizard"), ("ant.fill", "TaxEdit_Ant"),
            ("ladybug.fill", "TaxEdit_Ladybug"), ("crown.fill", "TaxEdit_Crown"), ("heart.fill", "TaxEdit_Heart")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 62), spacing: 8)], spacing: 8) {
            ForEach(options, id: \.0) { symbol, label in
                let selected = previewSymbol == symbol
                Button {
                    draft.symbol = symbol
                } label: {
                    Image(systemName: symbol)
                        .font(AdminType.headline)
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12))
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 12).strokeBorder(AdminSurface.primaryText, lineWidth: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(taxText(label))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    private func report(_ message: String, field: Field? = nil) {
        invalidField = field
        failure = message
        focus = field
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    private func save() {
        guard !busy else { return }
        viewModel.evaluatePermissions()
        guard viewModel.canManage else { return }
        if needsArabic && draft.nameAr.isEmpty {
            report(taxText("TaxEdit_RequireArabic"), field: .arabic)
            return
        }
        guard !draft.nameAr.isEmpty || !draft.nameEn.isEmpty else {
            report(taxText("TaxEdit_RequireName"), field: .arabic)
            return
        }
        if case .category(let category) = original {
            if draft.nameAr.utf16.count > 120 || draft.nameEn.utf16.count > 120 {
                report(taxText("Tax_NameLength"), field: draft.nameAr.utf16.count > 120 ? .arabic : .english)
                return
            }
            guard let order = draft.sortingKey, (0...100000).contains(order) else {
                report(taxText("TaxEdit_InvalidOrder"), field: .order)
                return
            }
            if !draft.colorCode.isEmpty, draft.colorCode != category.colorHex, !validHex {
                report(taxText("TaxEdit_InvalidHex"), field: .hex)
                return
            }
            if !draft.icon.isEmpty, draft.icon != category.iconName, UIImage(systemName: draft.icon) == nil {
                report(taxText("TaxEdit_InvalidSymbol"), field: .symbol)
                return
            }
        }
        focus = nil
        failure = nil
        invalidField = nil
        saving = true
        onSave(draft.applying(to: original)) { success, message in
            saving = false
            if success {
                viewModel.showToast(taxText("TaxEdit_Saved"))
                dismiss()
            } else {
                report(message ?? taxText("TaxEdit_Failed"))
            }
        }
    }
}

// MARK: - Shared taxonomy artwork

@MainActor
private struct TaxonomyArtwork: View {
    @Binding var url: String
    @Binding var working: Bool
    let folder: String
    let tint: Color
    let symbol: String
    let angle: Double
    let lightness: Double

    private struct Selection {
        let item: PhotosPickerItem
        let owner: String?
        let path: String
        var uploaded = false
    }

    @Environment(\.isEnabled) private var enabled
    @State private var showingPicker = false
    @State private var pickerOwner: String?
    @State private var selection: Selection?
    @State private var attempt: UUID?
    @State private var reading: Task<Void, Never>?
    @State private var transfer: StorageUploadTask?
    @State private var preview: UIImage?
    @State private var failure: String?
    @State private var removedURL: String?
    @State private var manualURL: String?
    @State private var fit = true

    private var source: String { url.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var link: String { (manualURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
    private var photoAction: String { taxText(source.isEmpty ? "TaxPhoto_Choose" : "TaxPhoto_Replace") }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if enabled {
                Button(action: choose) { portrait }
                    .buttonStyle(.plain)
                    .disabled(working)
                    .accessibilityLabel(photoAction)
                    .accessibilityValue(taxText(source.isEmpty && preview == nil ? "TaxPhoto_NoPhoto" : "TaxPhoto_Preview"))
            } else {
                portrait
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(taxText(source.isEmpty ? "TaxPhoto_NoPhoto" : "TaxPhoto_Preview"))
            }

            if let failure {
                Text(failure)
                    .font(AdminType.callout)
                    .foregroundStyle(AdminSurface.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if selection != nil {
                if failure == nil {
                    HStack(spacing: 10) {
                        ProgressView().tint(AdminSurface.primary).accessibilityHidden(true)
                        Text(taxText(preview == nil ? "TaxPhoto_Preparing" : "TaxPhoto_Uploading"))
                            .font(AdminType.callout)
                            .foregroundStyle(AdminSurface.secondaryText)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { recovery }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) { recovery }
                }
            } else if manualURL != nil {
                linkEditor
            } else if enabled {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) { actions }.fixedSize(horizontal: true, vertical: false)
                    VStack(alignment: .leading, spacing: 0) { actions }
                }
                .disabled(working)
                if let removedURL, source.isEmpty {
                    action("TaxPhoto_Undo", "arrow.uturn.backward") {
                        url = removedURL
                        self.removedURL = nil
                    }
                    .disabled(working)
                }
                action("TaxPhoto_Link", "link") {
                    manualURL = source
                    working = true
                }
                .disabled(working)
            }
        }
        .photosPicker(isPresented: $showingPicker, selection: pickerItem, matching: .images)
        .onChange(of: showingPicker) { _, presented in
            if !presented && selection == nil && manualURL == nil { working = false }
        }
        .onChange(of: enabled) { _, allowed in
            if !allowed && working { discard() }
        }
        .onDisappear {
            if !showingPicker && working { discard() }
        }
    }

    private var portrait: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(tint.opacity(min(0.60, max(0.08, lightness))))
            .frame(maxWidth: .infinity)
            .frame(height: 168)
            .overlay {
                Group {
                    if let preview {
                        Image(uiImage: preview)
                            .resizable()
                            .aspectRatio(contentMode: fit ? .fit : .fill)
                    } else if !source.isEmpty {
                        AdminRemoteImage(
                            urlString: source,
                            contentMode: fit ? .fit : .fill,
                            targetSize: CGSize(width: 384, height: 384)
                        ) { fallback }
                        .id(source)
                    } else {
                        fallback
                    }
                }
                .frame(width: 128, height: 128)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .rotationEffect(.degrees(angle))
            }
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
    }

    private var fallback: some View {
        Image(systemName: symbol.isEmpty ? "pawprint.fill" : symbol)
            .font(.system(size: 54, weight: .medium))
            .foregroundStyle(tint)
    }

    @ViewBuilder private var actions: some View {
        action(source.isEmpty ? "TaxPhoto_Choose" : "TaxPhoto_Replace", "photo.badge.plus", perform: choose)
        if !source.isEmpty {
            action(fit ? "TaxPhoto_Fill" : "TaxPhoto_Fit", "aspectratio") { fit.toggle() }
            action("TaxPhoto_Remove", "trash", color: AdminSurface.danger) {
                removedURL = url
                url = ""
            }
        }
    }

    @ViewBuilder private var recovery: some View {
        if failure != nil {
            action("TaxPhoto_Retry", "arrow.clockwise", perform: start)
        }
        action("TaxPhoto_Discard", "xmark", color: AdminSurface.secondaryText, perform: discard)
    }

    private var linkEditor: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(taxText("TaxPhoto_Address"), text: Binding(
                get: { manualURL ?? "" },
                set: { manualURL = $0 }
            ))
            .font(AdminType.callout)
            .keyboardType(.URL)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .environment(\.layoutDirection, .leftToRight)
            .padding(.horizontal, 12)
            .frame(minHeight: 48)
            .background(AdminSurface.control, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .submitLabel(.done)
            .onSubmit { applyLink() }

            if !link.isEmpty && !Self.validLink(link) {
                Text(taxText("TaxPhoto_Invalid"))
                    .font(AdminType.caption)
                    .foregroundStyle(AdminSurface.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 18) { linkActions }.fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 0) { linkActions }
            }
        }
    }

    @ViewBuilder private var linkActions: some View {
        action("TaxPhoto_Apply", "checkmark", perform: applyLink)
            .disabled(!Self.validLink(link))
        action("TaxPhoto_Cancel", "xmark", color: AdminSurface.secondaryText, perform: discard)
    }

    private func action(_ key: String, _ icon: String, color: Color = AdminSurface.primary,
                        perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(taxText(key), systemImage: icon)
                .font(AdminType.calloutBold)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .tint(color)
    }

    private static func validLink(_ value: String) -> Bool {
        guard let address = URL(string: value, encodingInvalidCharacters: false),
              address.scheme?.lowercased() == "https",
              let host = address.host, !host.isEmpty,
              address.user == nil, address.password == nil else { return false }
        return true
    }

    private func applyLink() {
        guard enabled, Self.validLink(link) else { return }
        url = link
        removedURL = nil
        manualURL = nil
        working = false
    }

    private func choose() {
        guard enabled, !working else { return }
        pickerOwner = Auth.auth().currentUser?.uid
        working = true
        showingPicker = true
    }

    private var pickerItem: Binding<PhotosPickerItem?> {
        Binding(get: { selection?.item }, set: { item in
            guard enabled, let item, selection == nil else { return }
            working = true
            selection = Selection(
                item: item,
                owner: pickerOwner,
                path: "\(folder)/\(UUID().uuidString).png"
            )
            start()
        })
    }

    // Retain the previous draft URL until downloadURL succeeds. An unsuccessful
    // selection keeps Save locked until the user explicitly retries or discards.
    private func start() {
        guard enabled, let selection, attempt == nil else { return }
        let id = UUID()
        attempt = id
        failure = nil
        guard let owner = selection.owner, !owner.isEmpty, owner == Auth.auth().currentUser?.uid else {
            fail("TaxPhoto_Session")
            return
        }
        if selection.uploaded {
            resolveURL(id, path: selection.path)
            return
        }
        reading = Task { @MainActor in
            let bytes = await Self.png(from: selection.item)
            guard attempt == id, !Task.isCancelled else { return }
            reading = nil
            guard let bytes, let image = UIImage(data: bytes) else {
                fail("TaxPhoto_LoadError")
                return
            }
            guard owner == Auth.auth().currentUser?.uid else {
                fail("TaxPhoto_Session")
                return
            }
            guard bytes.count < 15 * 1024 * 1024 else {
                fail("Tax_PhotoSize")
                return
            }
            preview = image
            let metadata = StorageMetadata()
            metadata.contentType = "image/png"
            metadata.customMetadata = ["uploaded_by": owner, "folder": folder]
            let path = selection.path
            let reference = Storage.storage().reference().child(path)
            transfer = reference.putData(bytes, metadata: metadata) { _, error in
                let success = error == nil
                Task { @MainActor in
                    guard self.attempt == id else { return }
                    self.transfer = nil
                    guard success else {
                        self.fail("TaxPhoto_UploadError")
                        return
                    }
                    self.selection?.uploaded = true
                    self.resolveURL(id, path: path)
                }
            }
        }
    }

    nonisolated private static func png(from item: PhotosPickerItem) async -> Data? {
        guard let data = try? await item.loadTransferable(type: Data.self), !Task.isCancelled else { return nil }
        return autoreleasepool { UIImage(data: data)?.pngData() }
    }

    private func resolveURL(_ id: UUID, path: String) {
        Storage.storage().reference().child(path).downloadURL { location, error in
            let result = error == nil ? location?.absoluteString : nil
            Task { @MainActor in
                guard self.attempt == id else { return }
                guard let owner = self.selection?.owner, owner == Auth.auth().currentUser?.uid else {
                    self.fail("TaxPhoto_Session")
                    return
                }
                guard let result, Self.validLink(result) else {
                    self.fail("TaxPhoto_UploadError")
                    return
                }
                self.url = result
                self.removedURL = nil
                self.selection = nil
                self.attempt = nil
                self.preview = nil
                self.working = false
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }

    private func fail(_ key: String) {
        attempt = nil
        failure = taxText(key)
        UINotificationFeedbackGenerator().notificationOccurred(.error)
        UIAccessibility.post(notification: .announcement, argument: failure)
    }

    private func discard() {
        attempt = nil
        reading?.cancel()
        transfer?.cancel()
        reading = nil
        transfer = nil
        selection = nil
        pickerOwner = nil
        showingPicker = false
        manualURL = nil
        preview = nil
        failure = nil
        working = false
    }
}
