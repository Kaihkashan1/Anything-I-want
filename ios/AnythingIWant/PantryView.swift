import SwiftUI

/// How the Cupboard orders rows inside each category — the same chip row as
/// the cookbook's Sort, with expiry in place of Recent.
enum CupboardOrder: String {
    case az
    case za
    case expiry
}

/// Soonest expiry first. A missing date sorts after every real one, and the
/// same date falls back to name. ISO `YYYY-MM-DD` compares in date order.
func isBeforeByExpiry(
    name lhsName: String,
    expiry lhsExpiry: String?,
    name rhsName: String,
    expiry rhsExpiry: String?
) -> Bool {
    let lhs = (lhsExpiry?.isEmpty == false) ? lhsExpiry : nil
    let rhs = (rhsExpiry?.isEmpty == false) ? rhsExpiry : nil
    if lhs != rhs {
        if lhs == nil { return false }
        if rhs == nil { return true }
        return lhs! < rhs!
    }
    return lhsName.localizedCaseInsensitiveCompare(rhsName) == .orderedAscending
}

func orderedCupboardItems<Item>(
    _ items: [Item],
    order: CupboardOrder,
    name: (Item) -> String,
    expiry: (Item) -> String?
) -> [Item] {
    switch order {
    case .az:
        return items.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    case .za:
        return items.sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedDescending }
    case .expiry:
        return items.sorted {
            isBeforeByExpiry(name: name($0), expiry: expiry($0), name: name($1), expiry: expiry($1))
        }
    }
}

/// The cookbook's filters control, used here for sort only. The three chips
/// stay in the sheet until this is tapped.
struct CupboardSortButton: View {
    @Binding var order: CupboardOrder
    @State private var showSort = false

    private var sorting: Bool { order != .az }

    var body: some View {
        Button {
            showSort = true
        } label: {
            LucideIcon(.sliders, size: 19)
                .foregroundStyle(sorting ? .white : Theme.neutral800)
                .frame(width: 46, height: 46)
                .background(sorting ? Theme.accent : Theme.surface)
                .overlay {
                    if !sorting {
                        Capsule().strokeBorder(Theme.divider, lineWidth: 1)
                    }
                }
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L("Sort"))
        .sheet(isPresented: $showSort) {
            CupboardSortSheet(order: $order)
                .presentationDetents([.height(260)])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(34)
        }
    }
}

private struct CupboardSortSheet: View {
    @Binding var order: CupboardOrder
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .font(Theme.body(14, weight: .bold))
                    .foregroundStyle(Theme.accent700)
                    .buttonStyle(.plain)
            }
            Text("Sort")
                .font(Theme.display(30))
                .foregroundStyle(Theme.ink)
            HStack(spacing: 7) {
                ChipButton(title: L("A–Z"), selected: order == .az, fillsWidth: true) {
                    order = .az
                }
                ChipButton(title: L("Z–A"), selected: order == .za, fillsWidth: true) {
                    order = .za
                }
                ChipButton(title: L("Expiry"), selected: order == .expiry, fillsWidth: true) {
                    order = .expiry
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Theme.screenPadding)
        .padding(.top, 16)
        .background(Theme.bg.ignoresSafeArea())
    }
}

/// Cupboard tab — groceries and medicines in one place. Shopping lives on
/// the Shop tab. Recipe fit % on the list screen stays on RecipeStore.have.
struct PantryView: View {
    @Environment(PantryStore.self) private var pantry
    @Environment(RecipeStore.self) private var recipes
    @Environment(MedicineStore.self) private var medicines

    var onOpenRecipe: (Int) -> Void = { _ in }
    @Binding var expiryFocus: ExpiryFocus?

    @State private var segment: CupboardSegment = .groceries
    @AppStorage("anythingIWant.cupboardSort") private var cupboardOrder: CupboardOrder = .az
    /// Token of the reminder already scrolled to, so a later refresh doesn't
    /// yank the list back to that row.
    @State private var revealedToken: UUID?
    @State private var matchMode = false
    @State private var matchSelectedIDs: Set<String> = []
    @State private var presentedSheet: CupboardPresentedSheet?
    @State private var stockQuery = ""
    @State private var requestMedicineAdd = false

    private enum CupboardSegment: String, CaseIterable, Identifiable {
        case groceries = "Groceries"
        case medicines = "Medicines"
        var id: String { rawValue }
        var localizedName: String {
            L(String.LocalizationValue(rawValue))
        }
    }

    private enum CupboardPresentedSheet: Identifiable {
        case addItem
        case editItem(PantryItem)
        case categories
        case medicineCategories

        var id: String {
            switch self {
            case .addItem: "addItem"
            case .editItem(let item): "edit-\(item.id)"
            case .categories: "categories"
            case .medicineCategories: "medicineCategories"
            }
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                segmentRow
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.bottom, 12)

                if segment == .groceries {
                    HStack(spacing: 10) {
                        stockSearchField
                        CupboardSortButton(order: $cupboardOrder)
                    }
                    .padding(.horizontal, Theme.screenPadding)
                    .padding(.bottom, 10)
                    itemsToolbar
                        .padding(.horizontal, Theme.screenPadding)
                        .padding(.bottom, 12)
                    itemsContent
                        .padding(.horizontal, Theme.screenPadding)
                        .padding(.bottom, 16)
                } else {
                    MedicineView(
                        embedded: true,
                        externalAdd: $requestMedicineAdd,
                        order: $cupboardOrder,
                        highlightedID: medicineHighlightID,
                        focusToken: medicineHighlightID == nil ? nil : expiryFocus?.token,
                        onConsumeHighlight: { expiryFocus = nil }
                    )
                        .padding(.horizontal, Theme.screenPadding)
                        .padding(.bottom, 16)
                }
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .scrollIndicators(.hidden)
        .toolbar(.hidden, for: .navigationBar)
        .refreshable {
            await pantry.refresh()
            await medicines.refresh()
        }
        .sheet(item: $presentedSheet) { sheet in
            sheetContent(for: sheet)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(34)
        }
        .alert(
            "Couldn't save",
            isPresented: Binding(
                get: { pantry.actionError != nil },
                set: { shown in if !shown { pantry.actionError = nil } }
            ),
            presenting: pantry.actionError
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
        .onChange(of: matchMode) { _, enabled in
            if !enabled { matchSelectedIDs = [] }
        }
        .onAppear {
            revealExpiryFocus(using: proxy)
        }
        .onChange(of: expiryFocus?.token) { _, _ in
            revealExpiryFocus(using: proxy)
        }
        .onChange(of: pantry.items) { _, _ in
            revealExpiryFocus(using: proxy)
        }
        .onChange(of: medicines.items) { _, _ in
            revealExpiryFocus(using: proxy)
        }
        }
    }

    @ViewBuilder
    private func sheetContent(for sheet: CupboardPresentedSheet) -> some View {
        switch sheet {
        case .addItem:
            PantryItemSheet(item: nil, categories: pantry.categories) { pantry.upsertItem($0) }
        case .editItem(let item):
            PantryItemSheet(item: item, categories: pantry.categories) { pantry.upsertItem($0) }
        case .categories:
            CupboardCategoriesSheet()
                .environment(pantry)
        case .medicineCategories:
            MedicineCategoriesSheet()
                .environment(medicines)
        }
    }

    // MARK: - Header / segments

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Cupboard")
                    .font(Theme.display(36))
                    .foregroundStyle(Theme.ink)
                Text(cupboardKicker)
                    .font(Theme.body(10.5, weight: .semibold))
                    .tracking(1.47)
                    .textCase(.uppercase)
                    .foregroundStyle(Theme.accent700)
            }
            Spacer()
            HStack(spacing: 8) {
                ShareListButton(text: cupboardExportText)

                CircleIconButton(lucide: .gear) {
                    presentedSheet = segment == .groceries ? .categories : .medicineCategories
                }
                .accessibilityLabel(segment == .groceries ? L("Cupboard categories") : L("Medicine categories"))

                Button {
                    if segment == .groceries {
                        presentedSheet = .addItem
                    } else {
                        requestMedicineAdd = true
                    }
                } label: {
                    LucideIcon(.plus, size: 19)
                        .foregroundStyle(Theme.bg)
                        .frame(width: 44, height: 44)
                        .background(Theme.accent)
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(segment == .groceries ? L("Add cupboard item") : L("Add medicine"))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 66)
        .padding(.horizontal, Theme.screenPadding)
        .padding(.bottom, 16)
    }

    /// Whichever segment is showing, as plain text — see ListExport.
    private var cupboardExportText: String? {
        segment == .groceries
            ? ListExport.groceries(pantry.items, categories: pantry.categories)
            : ListExport.medicines(medicines.items, categories: medicines.categories)
    }

    private var cupboardKicker: String {
        let groceries = L("\(pantry.itemCount) items")
        let meds = L("\(medicines.itemCount) medicines")
        return "\(groceries) · \(meds)"
    }

    private var stockSearchField: some View {
        cupboardSearchField(placeholder: L("Search what's in stock"), text: $stockQuery)
    }

    private func cupboardSearchField(placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 9) {
            LucideIcon(.search, size: 17)
                .foregroundStyle(Theme.neutral600)
            TextField(placeholder, text: text)
                .font(Theme.body(14.5))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
        }
        .padding(.horizontal, 16)
        .frame(height: 46)
        .background(Theme.surface)
        .overlay(Capsule().strokeBorder(Theme.divider, lineWidth: 1))
        .clipShape(Capsule())
    }

    private var stockQueryText: String {
        stockQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func groceryMatches(_ item: PantryItem, query: String) -> Bool {
        guard !query.isEmpty else { return true }
        return item.name.lowercased().contains(query)
            || item.pantryCategories.contains { $0.lowercased().contains(query) }
    }

    private var filteredGroupedItems: [(category: String, items: [PantryItem])] {
        let q = stockQueryText
        let groups: [(category: String, items: [PantryItem])]
        if q.isEmpty {
            groups = pantry.groupedItems
        } else {
            groups = pantry.groupedItems.compactMap { group in
                let rows = group.items.filter { groceryMatches($0, query: q) }
                guard !rows.isEmpty else { return nil }
                return (group.category, rows)
            }
        }
        guard cupboardOrder != .az else { return groups }
        return groups.map { group in
            (group.category, orderedCupboardItems(group.items, order: cupboardOrder, name: \.name, expiry: \.expiry))
        }
    }

    private var stockFilterActive: Bool {
        !stockQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var segmentRow: some View {
        HStack(spacing: 7) {
            ForEach(CupboardSegment.allCases) { option in
                Button {
                    segment = option
                } label: {
                    Text(option.localizedName)
                        .font(Theme.body(13, weight: .semibold))
                        .foregroundStyle(segment == option ? .white : Theme.neutral800)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(segment == option ? Theme.accent : Theme.surface)
                        .overlay {
                            if segment != option {
                                Capsule().strokeBorder(Theme.divider, lineWidth: 1)
                            }
                        }
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }


    // MARK: - Items

    private var itemsToolbar: some View {
        Button {
            matchMode.toggle()
        } label: {
            Text(matchMode ? L("Done matching") : L("Select items to match"))
                .font(Theme.body(13, weight: .semibold))
                .foregroundStyle(matchMode ? .white : Theme.neutral800)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(matchMode ? Theme.accent : Theme.surface)
                .overlay {
                    if !matchMode {
                        Capsule().strokeBorder(Theme.divider, lineWidth: 1)
                    }
                }
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var itemsContent: some View {
        if !matchSelectedIDs.isEmpty {
            matchResultsCard
                .padding(.bottom, 16)
        }

        if pantry.items.isEmpty {
            Text("Nothing in your cupboard yet.")
                .font(Theme.body(14))
                .foregroundStyle(Theme.neutral600)
                .frame(maxWidth: .infinity)
                .padding(.top, 44)
        } else if filteredGroupedItems.isEmpty {
            Text(stockFilterActive ? L("Nothing matches that yet.") : L("Nothing in your cupboard yet."))
                .font(Theme.body(14))
                .foregroundStyle(Theme.neutral600)
                .frame(maxWidth: .infinity)
                .padding(.top, 44)
        } else {
            ForEach(filteredGroupedItems, id: \.category) { group in
                VStack(alignment: .leading, spacing: 9) {
                    Text(group.category.uppercased(with: Locale(identifier: "en")))
                        .font(Theme.body(10.5, weight: .semibold))
                        .tracking(1.26)
                        .foregroundStyle(Theme.neutral600)

                    ForEach(group.items) { item in
                        pantryRow(item)
                            .id(rowAnchorID(item: item, category: group.category))
                    }
                }
                .padding(.bottom, 18)
            }
        }
    }

    private func pantryRow(_ item: PantryItem) -> some View {
        let selected = matchSelectedIDs.contains(item.id)
        return HStack(alignment: .center, spacing: 12) {
            if matchMode {
                Circle()
                    .strokeBorder(selected ? Theme.accent : Theme.neutral400, lineWidth: 2)
                    .background(Circle().fill(selected ? Theme.accent : .clear))
                    .frame(width: 22, height: 22)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(item.name)
                    .font(Theme.body(14.5, weight: .semibold))
                    .foregroundStyle(Theme.neutral900)
                    .multilineTextAlignment(.leading)
                if !item.notes.isEmpty {
                    Text(item.notes)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.neutral600)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        amountAndStatusChips(item)
                        if let expiry = item.expiryBadge {
                            expiryChip(expiry)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            amountAndStatusChips(item)
                        }
                        if let expiry = item.expiryBadge {
                            expiryChip(expiry)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !matchMode {
                LucideTrashButton(accessibilityLabel: L("Remove \(item.name)")) {
                    pantry.deleteItem(id: item.id)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .cardBackground(radius: 22, fill: isExpiryHighlight(item.id) ? Theme.accent100 : Theme.surface)
        .overlay {
            if isExpiryHighlight(item.id) {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.accent, lineWidth: 2)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            if matchMode {
                if selected {
                    matchSelectedIDs.remove(item.id)
                } else {
                    matchSelectedIDs.insert(item.id)
                }
            } else {
                expiryFocus = nil
                presentedSheet = .editItem(item)
            }
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(item.name)
    }

    @ViewBuilder
    private func amountAndStatusChips(_ item: PantryItem) -> some View {
        metaChip(item.amountLabel, fill: Theme.neutral100, foreground: Theme.neutral700)
        metaChip(
            item.status.label,
            fill: item.status == .open ? Theme.sage100 : Theme.neutral100,
            foreground: item.status == .open ? Theme.sage800 : Theme.neutral700
        )
    }

    private func expiryChip(_ expiry: PantryItem.ExpiryBadge) -> some View {
        metaChip(
            expiry.label,
            fill: expiry.fill,
            foreground: expiry.foreground,
            border: expiry.border
        )
    }

    private func metaChip(
        _ text: String,
        fill: Color,
        foreground: Color,
        border: Color? = nil
    ) -> some View {
        Text(text)
            .font(Theme.body(10.5, weight: .semibold))
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(fill)
            .overlay {
                if let border {
                    Capsule().strokeBorder(border, lineWidth: 1)
                }
            }
            .clipShape(Capsule())
    }

    private var matchResultsCard: some View {
        let names = pantry.items
            .filter { matchSelectedIDs.contains($0.id) }
            .map(\.name)
        let results = matchingRecipes(from: recipes.recipes, selectedNames: names)

        return VStack(alignment: .leading, spacing: 10) {
            Text(L("\(names.count) selected · matching recipes"))
                .font(Theme.body(10.5, weight: .semibold))
                .tracking(1.26)
                .textCase(.uppercase)
                .foregroundStyle(Theme.sage800)

            if results.isEmpty {
                Text("No recipes use those ingredients yet.")
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.sage800.opacity(0.85))
            } else {
                ForEach(results) { match in
                    Button {
                        onOpenRecipe(match.id)
                    } label: {
                        HStack(spacing: 10) {
                            Text(match.title)
                                .font(Theme.display(14.5))
                                .foregroundStyle(Theme.ink)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Text(match.line)
                                .font(Theme.body(11.5, weight: .semibold))
                                .foregroundStyle(Theme.sage800)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(Theme.bg)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.sage100)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private var medicineHighlightID: String? {
        guard let focus = expiryFocus else { return nil }
        switch locatedKind(for: focus.id) ?? focus.kind {
        case .medicine: return focus.id
        case .grocery, nil: return nil
        }
    }

    private func isExpiryHighlight(_ id: String) -> Bool {
        guard expiryFocus?.id == id else { return false }
        switch locatedKind(for: id) ?? expiryFocus?.kind {
        case .grocery: return true
        case .medicine, nil: return false
        }
    }

    private func locatedKind(for id: String) -> ExpiryKind? {
        if pantry.items.contains(where: { $0.id == id }) { return .grocery }
        if medicines.items.contains(where: { $0.id == id }) { return .medicine }
        return nil
    }

    /// First copy of a multi-category item keeps the plain id so scrollTo can find it.
    private func rowAnchorID(item: PantryItem, category: String) -> String {
        let anchor = filteredGroupedItems.first { $0.items.contains { $0.id == item.id } }?.category
        return category == anchor ? item.id : "\(item.id)#\(category)"
    }

    private func revealExpiryFocus(using proxy: ScrollViewProxy) {
        guard let focus = expiryFocus else { return }
        let located = locatedKind(for: focus.id)
        switch located ?? focus.kind {
        case .grocery:
            segment = .groceries
            stockQuery = ""
            matchMode = false
            presentedSheet = nil
        case .medicine:
            segment = .medicines
            presentedSheet = nil
        case nil:
            return
        }
        guard located != nil else { return }
        guard revealedToken != focus.token else { return }
        revealedToken = focus.token
        let id = focus.id
        Task { @MainActor in
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(160))
                guard expiryFocus?.id == id else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(id, anchor: .center)
                }
            }
            // Then open the grocery itself, so the reminder lands on its edit
            // sheet (medicines do the same in MedicineView.applyExpiryFocus).
            try? await Task.sleep(for: .milliseconds(250))
            guard expiryFocus?.id == id,
                  located == .grocery,
                  let item = pantry.items.first(where: { $0.id == id })
            else { return }
            presentedSheet = .editItem(item)
        }
    }

}

/// Add, rename, and delete cupboard groups — opened from the Cupboard gear.
struct CupboardCategoriesSheet: View {
    @Environment(PantryStore.self) private var pantry
    @Environment(\.dismiss) private var dismiss

    @State private var newCategory = ""
    @State private var categoryToDelete: String?

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.neutral300)
                .frame(width: 44, height: 5)
                .padding(.top, 12)
                .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Categories")
                        .font(Theme.display(22))
                        .foregroundStyle(Theme.ink)

                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(pantry.categories, id: \.self) { name in
                            CategoryRenameRow(
                                name: name,
                                locked: isLockedPantryCategory(name),
                                onRename: { pantry.renameCategory(name, to: $0) },
                                onDelete: { categoryToDelete = name }
                            )
                        }
                    }

                    Text("Deleting a category moves its items to \"Other\".")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.neutral600)

                    HStack(spacing: 9) {
                        TextField(L("New category"), text: $newCategory)
                            .font(Theme.body(14.5))
                            .textInputAutocapitalization(.words)
                            .padding(.horizontal, 18)
                            .frame(height: 48)
                            .background(Theme.surface)
                            .overlay(Capsule().strokeBorder(Theme.divider, lineWidth: 1))
                            .clipShape(Capsule())
                            .onSubmit(addCategoryFromField)

                        Button(action: addCategoryFromField) {
                            LucideIcon(.plus, size: 18)
                                .foregroundStyle(Theme.bg)
                                .frame(width: 48, height: 48)
                                .background(canAddCategory ? Theme.accent : Theme.neutral400)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAddCategory)
                        .accessibilityLabel(L("Add category"))
                    }

                    Button {
                        dismiss()
                    } label: {
                        Text("Done")
                            .font(Theme.display(15))
                            .foregroundStyle(Theme.bg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Theme.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .accessibilityLabel(L("Done"))
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.bottom, 36)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .alert(
            L("Delete \(categoryToDelete ?? "")?"),
            isPresented: Binding(
                get: { categoryToDelete != nil },
                set: { shown in if !shown { categoryToDelete = nil } }
            )
        ) {
            Button(L("Cancel"), role: .cancel) { categoryToDelete = nil }
            Button(L("Delete"), role: .destructive) {
                if let name = categoryToDelete {
                    pantry.deleteCategory(name)
                }
                categoryToDelete = nil
            }
        } message: {
            Text(L("Items in this category will move to \(deleteFallbackName)."))
        }
    }

    private var deleteFallbackName: String {
        let removing = categoryToDelete ?? ""
        return pantry.categories.first {
            $0.caseInsensitiveCompare(removing) != .orderedSame
                && $0.caseInsensitiveCompare("Other") == .orderedSame
        }
            ?? pantry.categories.first { $0.caseInsensitiveCompare(removing) != .orderedSame }
            ?? "Other"
    }

    private var canAddCategory: Bool {
        normalizePantryCategoryName(newCategory) != nil
            && pantry.categories.count < maxPantryCategories
    }

    private func addCategoryFromField() {
        pantry.addCategory(newCategory)
        newCategory = ""
    }
}

/// Add, rename, and delete medicine groups — opened from the Cupboard gear
/// on the Medicines segment.
struct MedicineCategoriesSheet: View {
    @Environment(MedicineStore.self) private var medicines
    @Environment(\.dismiss) private var dismiss

    @State private var newCategory = ""
    @State private var categoryToDelete: String?

    var body: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Theme.neutral300)
                .frame(width: 44, height: 5)
                .padding(.top, 12)
                .padding(.bottom, 16)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Categories")
                        .font(Theme.display(22))
                        .foregroundStyle(Theme.ink)

                    VStack(alignment: .leading, spacing: 9) {
                        ForEach(medicines.categories, id: \.self) { name in
                            CategoryRenameRow(
                                name: name,
                                locked: isLockedMedicineCategory(name),
                                onRename: { medicines.renameCategory(name, to: $0) },
                                onDelete: { categoryToDelete = name }
                            )
                        }
                    }

                    Text("Deleting a category moves its items to \"Other\".")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.neutral600)

                    HStack(spacing: 9) {
                        TextField(L("New category"), text: $newCategory)
                            .font(Theme.body(14.5))
                            .textInputAutocapitalization(.words)
                            .padding(.horizontal, 18)
                            .frame(height: 48)
                            .background(Theme.surface)
                            .overlay(Capsule().strokeBorder(Theme.divider, lineWidth: 1))
                            .clipShape(Capsule())
                            .onSubmit(addCategoryFromField)

                        Button(action: addCategoryFromField) {
                            LucideIcon(.plus, size: 18)
                                .foregroundStyle(Theme.bg)
                                .frame(width: 48, height: 48)
                                .background(canAddCategory ? Theme.accent : Theme.neutral400)
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!canAddCategory)
                        .accessibilityLabel(L("Add category"))
                    }

                    Button {
                        dismiss()
                    } label: {
                        Text("Done")
                            .font(Theme.display(15))
                            .foregroundStyle(Theme.bg)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 15)
                            .background(Theme.accent)
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                    .accessibilityLabel(L("Done"))
                }
                .padding(.horizontal, Theme.screenPadding)
                .padding(.bottom, 36)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .alert(
            L("Delete \(categoryToDelete ?? "")?"),
            isPresented: Binding(
                get: { categoryToDelete != nil },
                set: { shown in if !shown { categoryToDelete = nil } }
            )
        ) {
            Button(L("Cancel"), role: .cancel) { categoryToDelete = nil }
            Button(L("Delete"), role: .destructive) {
                if let name = categoryToDelete {
                    medicines.deleteCategory(name)
                }
                categoryToDelete = nil
            }
        } message: {
            Text(L("Items in this category will move to \(deleteFallbackName)."))
        }
    }

    private var deleteFallbackName: String {
        let removing = categoryToDelete ?? ""
        return medicines.categories.first {
            $0.caseInsensitiveCompare(removing) != .orderedSame
                && $0.caseInsensitiveCompare("Other") == .orderedSame
        }
            ?? medicines.categories.first { $0.caseInsensitiveCompare(removing) != .orderedSame }
            ?? "Other"
    }

    private var canAddCategory: Bool {
        normalizeMedicineCategoryName(newCategory) != nil
            && medicines.categories.count < maxMedicineCategories
    }

    private func addCategoryFromField() {
        medicines.addCategory(newCategory)
        newCategory = ""
    }
}

struct CategoryRenameRow: View {
    let name: String
    let locked: Bool
    var onRename: (String) -> Void
    var onDelete: () -> Void

    @State private var draft: String
    @FocusState private var focused: Bool

    init(
        name: String,
        locked: Bool,
        onRename: @escaping (String) -> Void,
        onDelete: @escaping () -> Void
    ) {
        self.name = name
        self.locked = locked
        self.onRename = onRename
        self.onDelete = onDelete
        _draft = State(initialValue: name)
    }

    var body: some View {
        HStack(spacing: 8) {
            TextField(L("Category"), text: $draft)
                .font(Theme.body(14))
                .foregroundStyle(Theme.ink)
                .disabled(locked)
                .focused($focused)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .onSubmit(commitRename)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commitRename() }
                }
                .onChange(of: name) { _, newName in
                    draft = newName
                }
                .padding(.horizontal, 18)
                .frame(height: 46)
                .background(Theme.surface)
                .overlay(Capsule().strokeBorder(Theme.divider, lineWidth: 1))
                .clipShape(Capsule())

            if !locked {
                LucideTrashButton(accessibilityLabel: L("Remove \(name)"), frame: 40) {
                    onDelete()
                }
            }
        }
    }

    private func commitRename() {
        guard !locked else { return }
        if draft.caseInsensitiveCompare(name) == .orderedSame { return }
        if normalizePantryCategoryName(draft) == nil {
            draft = name
            return
        }
        onRename(draft)
    }
}

// MARK: - Expiry / amount helpers

extension PantryItem {
    var amountLabel: String {
        let formatted: String
        if amount.rounded() == amount {
            formatted = String(Int(amount.rounded()))
        } else {
            formatted = String(format: "%g", amount)
        }
        return "\(formatted) \(unit.localizedName)"
    }

    struct ExpiryBadge {
        let label: String
        let fill: Color
        let foreground: Color
        let border: Color?
    }

    /// Cream text used on solid expiry badges (Organic `#fff8ec`).
    private static let expiryCream = Color(hex: 0xfff8ec)

    var expiryBadge: ExpiryBadge? {
        guard let expiry, let date = Self.parseExpiry(expiry) else { return nil }
        let today = Calendar.current.startOfDay(for: Date())
        let day = Calendar.current.startOfDay(for: date)
        let diff = Calendar.current.dateComponents([.day], from: today, to: day).day ?? 0
        if diff < 0 {
            return ExpiryBadge(label: L("Expired"), fill: Theme.accent800, foreground: Self.expiryCream, border: nil)
        }
        if diff <= 3 {
            let label = diff == 0 ? L("Expires today") : L("Expires in \(diff) days")
            return ExpiryBadge(label: label, fill: Theme.accent500, foreground: Self.expiryCream, border: nil)
        }
        if diff <= 7 {
            return ExpiryBadge(
                label: L("Expires in \(diff) days"),
                fill: Theme.sage200,
                foreground: Theme.sage800,
                border: nil
            )
        }
        return ExpiryBadge(
            label: shortDateString(date, utc: true),
            fill: .clear,
            foreground: Theme.neutral600,
            border: Theme.divider
        )
    }

    static func parseExpiry(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.date(from: String(value.prefix(10)))
    }

    static func formatExpiry(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - Match mode ranking

struct PantryRecipeMatch: Identifiable {
    let id: Int
    let title: String
    let hits: Int
    let total: Int

    var line: String { L("\(hits) of \(total) ingredients") }
}

/// Partial, best-effort match of selected pantry names against recipe
/// ingredient lines (stemmed words), independent of list-screen fit %.
func matchingRecipes(from recipes: [Recipe], selectedNames: [String], limit: Int = 4) -> [PantryRecipeMatch] {
    guard !selectedNames.isEmpty else { return [] }
    let selectedWordSets = selectedNames.map { matchWordSet(in: $0) }
    return recipes.compactMap { recipe -> PantryRecipeMatch? in
        let items = ingredientItemLines(recipe.ingredients)
        let total = items.count
        guard total > 0 else { return nil }
        let hits = items.filter { line in
            let words = matchWordSet(in: line)
            if selectedWordSets.contains(where: { !$0.isDisjoint(with: words) }) {
                return true
            }
            if selectedNames.contains(where: { namesMatch(collapsePantryName($0), collapsePantryName(line)) }) {
                return true
            }
            // A line's own text might not literally mention the pantry name
            // (e.g. "2 tbsp EVOO" vs. a selected "olive oil"), but the
            // recipe's own derived pantry entry for *this specific line*
            // might. The pantry entry has to match both this line's
            // collapsed name and a selected name — matching just *some*
            // pantry entry anywhere in the recipe (the old check) credited
            // every ingredient line as a hit the moment any one of them
            // matched, which is how a recipe could show "32 of 32" off a
            // single real overlap.
            let lineName = collapsePantryName(line)
            return recipe.pantry.contains { pantryEntry in
                namesMatch(pantryEntry, lineName)
                    && selectedNames.contains { namesMatch(pantryEntry, collapsePantryName($0)) }
            }
        }.count
        guard hits > 0 else { return nil }
        return PantryRecipeMatch(id: recipe.id, title: recipe.title, hits: hits, total: total)
    }
    .sorted { lhs, rhs in
        if lhs.hits != rhs.hits { return lhs.hits > rhs.hits }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
    .prefix(limit)
    .map { $0 }
}

private func matchWordSet(in text: String) -> Set<String> {
    let lowered = text.lowercased()
    var words: Set<String> = []
    var current = ""
    for scalar in lowered.unicodeScalars {
        if CharacterSet.letters.contains(scalar) {
            current.append(Character(scalar))
        } else if !current.isEmpty {
            if current.count >= 4 {
                words.insert(stem(current))
            }
            current = ""
        }
    }
    if current.count >= 4 {
        words.insert(stem(current))
    }
    return words
}
