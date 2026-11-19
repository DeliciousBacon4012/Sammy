import Foundation
import Observation

/// The settings list's state: what each setting reads as, and what the search and Filter menu
/// leave showing. The filters are preferences, so they're kept between launches.
@Observable
final class SettingsModel {
    /// The sidebar's choices.
    enum SidebarItem: Hashable {
        case all
        case category(Category)
    }

    /// Which settings to show by their state on this Mac.
    enum Show: String, CaseIterable, Identifiable {
        case everything
        /// Changed from macOS's own value.
        case changed
        /// Not set the way Sammy suggests.
        case notSuggested

        var id: String { rawValue }

        var title: String {
            switch self {
            case .everything: String(localized: "All Settings")
            case .changed: String(localized: "Changed from macOS Default")
            case .notSuggested: String(localized: "Not Set as Suggested")
            }
        }
    }

    private(set) var readings: [String: Reading] = [:]
    private(set) var isReading = false
    var searchText = ""
    var selection: SidebarItem = .all

    /// Show only settings with any of these tags. Empty shows every tag.
    var selectedTags: Set<Tag> {
        didSet { defaults.set(selectedTags.map(\.rawValue).sorted(), forKey: Keys.tags) }
    }
    /// Show only these ratings. Empty shows every rating.
    var selectedRatings: Set<Rating> {
        didSet { defaults.set(selectedRatings.map(\.rawValue).sorted(), forKey: Keys.ratings) }
    }
    var show: Show {
        didSet { defaults.set(show.rawValue, forKey: Keys.show) }
    }

    @ObservationIgnored private let reader: SettingsReader
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let catalog: [Setting]

    private enum Keys {
        static let tags = "filter.tags"
        static let ratings = "filter.ratings"
        static let show = "filter.show"
    }

    init(reader: SettingsReader = .live(), defaults: UserDefaults = .standard, catalog: [Setting] = Catalog.all) {
        self.reader = reader
        self.defaults = defaults
        self.catalog = catalog
        selectedTags = Set((defaults.stringArray(forKey: Keys.tags) ?? []).compactMap(Tag.init(rawValue:)))
        selectedRatings = Set((defaults.stringArray(forKey: Keys.ratings) ?? []).compactMap(Rating.init(rawValue:)))
        show = defaults.string(forKey: Keys.show).flatMap(Show.init(rawValue:)) ?? .everything
    }

    /// Reads every setting again, for when something may have changed it outside Sammy.
    func refresh() async {
        guard !isReading else { return }
        isReading = true
        readings = await reader.readAll(catalog)
        isReading = false
    }

    // MARK: What's shown

    var isFiltered: Bool {
        !selectedTags.isEmpty || !selectedRatings.isEmpty || show != .everything
    }

    func showEverything() {
        selectedTags = []
        selectedRatings = []
        show = .everything
    }

    /// The categories the list shows, each with its settings, after the sidebar, search, and filters.
    var shownCategories: [(category: Category, settings: [Setting])] {
        let categories: [Category] = switch selection {
        case .all: Category.allCases
        case .category(let category): [category]
        }
        let matching = catalog.filter(passes)
        return categories.compactMap { category in
            let settings = matching.filter { $0.category == category }
            return settings.isEmpty ? nil : (category, settings)
        }
    }

    var shownCount: Int {
        shownCategories.reduce(0) { $0 + $1.settings.count }
    }

    /// How many of a category's settings pass the search and filters, for the sidebar.
    func count(in category: Category) -> Int {
        catalog.filter { $0.category == category && passes($0) }.count
    }

    var totalCount: Int {
        catalog.filter(passes).count
    }

    /// How many settings carry a tag, or a rating, for the Filter menu.
    func count(of tag: Tag) -> Int { catalog.filter { $0.tags.contains(tag) }.count }
    func count(of rating: Rating) -> Int { catalog.filter { $0.rating == rating }.count }

    func passes(_ setting: Setting) -> Bool {
        guard selectedTags.isEmpty || !setting.tags.isDisjoint(with: selectedTags),
              selectedRatings.isEmpty || selectedRatings.contains(setting.rating)
        else { return false }
        switch show {
        case .everything: break
        case .changed: guard isChanged(setting) else { return false }
        case .notSuggested: guard differsFromSuggestion(setting) else { return false }
        }
        return matchesSearch(setting)
    }

    // MARK: A setting's state

    func reading(of setting: Setting) -> Reading? {
        readings[setting.id]
    }

    /// Changed from macOS's own value. Actions count once they're done.
    func isChanged(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(_, let isDefault): !isDefault
        case .action(let done): done
        default: false
        }
    }

    /// Not set the way Sammy suggests. Unknown readings don't count either way.
    func differsFromSuggestion(_ setting: Setting) -> Bool {
        switch readings[setting.id] {
        case .value(let value, _):
            guard let suggested = setting.suggested else { return false }
            return !value.matches(suggested)
        case .notSet:
            return setting.suggested != nil
        case .action(let done):
            return !done
        case .unknown, nil:
            return false
        }
    }

    // MARK: Search

    /// Every word typed has to appear in the title, note, category, a tag, or the key itself,
    /// so "autohide-delay" finds the setting too.
    private func matchesSearch(_ setting: Setting) -> Bool {
        let words = searchText.lowercased().split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return true }
        let text = Self.searchText(for: setting)
        return words.allSatisfy { text.contains($0) }
    }

    private static func searchText(for setting: Setting) -> String {
        var parts = [setting.title, setting.note, setting.category.title, setting.rating.title] + setting.tags.map(\.title)
        if case .preference(let key) = setting.storage {
            parts += [key.domain, key.key]
        }
        return parts.joined(separator: " ").lowercased()
    }
}
