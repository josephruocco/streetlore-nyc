import SwiftUI
import CoreLocation
import Combine

struct ContentView: View {
    @StateObject private var lm = LocationManager()
    @StateObject private var vm = CardViewModel()
    @ObservedObject var journeyStore: JourneyStore
    @ObservedObject private var demo = DemoLocationStore.shared

    /// Demo pin if set, otherwise the real GPS fix.
    private var activeLocation: CLLocation? {
        if let c = demo.coordinate {
            return CLLocation(latitude: c.latitude, longitude: c.longitude)
        }
        return lm.significantLocation
    }

    @State private var fetchTask: Task<Void, Never>?
    @State private var isUpdating = false
    @State private var showHistory = false
    @State private var showStreetContext = false
    @State private var showExploreBrowser = false
    @State private var selectedNeighborhoodGuide: NeighborhoodGuide?

    private var isAuthorized: Bool {
        lm.status == .authorizedWhenInUse || lm.status == .authorizedAlways
    }

    private var placeLine: String? {
        let parts = [vm.card?.neighborhood, vm.card?.borough].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " • ")
    }

    /// City NTA names read like "Astoria (Central)"; trim to the plain name.
    private func sectionName(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"\s*\([^)]*\)"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }


    var body: some View {
        ZStack {
            Color(.systemBackground)
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    statusBar
                    mainCard
                    journeyCards
                    versionFooter
                }
                .padding(.horizontal, 18)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
            .refreshable { await refreshCard() }
        }

        .onChange(of: lm.significantLocation) { _, _ in
            fetchCard(for: activeLocation)
        }
        .onChange(of: lm.status) { _, _ in
            if isAuthorized {
                lm.requestPermissionAndStart()
            }
        }
        .onAppear {
            if isAuthorized {
                lm.requestPermissionAndStart()
            }
            journeyStore.closeStaleSession()
        }
        // Runs when the Street tab appears and whenever the demo pin changes.
        .task(id: demo.activeName) {
            fetchCard(for: activeLocation)
        }
        .sheet(isPresented: $showHistory) {
            JourneyHistoryView(journeyStore: journeyStore)
        }
        .fullScreenCover(isPresented: $showStreetContext) {
            if let card = vm.card {
                StreetContextPage(card: card)
            }
        }
        .sheet(isPresented: $showExploreBrowser) {
            NeighborhoodGuideBrowserView()
        }
        .sheet(item: $selectedNeighborhoodGuide) { guide in
            NeighborhoodGuideDetailView(guide: guide)
        }
    }

    /// Awaitable refetch for pull-to-refresh, so the spinner waits for the card.
    private func refreshCard() async {
        guard isAuthorized || demo.coordinate != nil, let loc = activeLocation else { return }
        await vm.update(for: loc)
        if let card = vm.card {
            journeyStore.record(card: card, location: loc)
        }
    }

    private func fetchCard(for loc: CLLocation?) {
        guard isAuthorized || DemoLocationStore.shared.coordinate != nil, let loc else { return }
        isUpdating = true
        fetchTask?.cancel()
        fetchTask = Task {
            defer { isUpdating = false }
            await vm.update(for: loc)
            if let card = vm.card {
                journeyStore.record(card: card, location: loc)
            }
        }
    }

    private var versionFooter: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        return Text("StreetLore v\(version) (\(build))")
            .font(.sign(.caption2))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.top, 6)
    }

    private var statusBar: some View {
        HStack {
            if !isAuthorized {
                Button("Enable Location") {
                    lm.requestPermissionAndStart()
                }
                .font(.sign(.subheadline).weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.sign, in: RoundedRectangle(cornerRadius: 4))
                .foregroundStyle(.white)
            } else {
                Label(isUpdating ? "Updating" : "Live", systemImage: isUpdating ? "location.circle.fill" : "dot.radiowaves.left.and.right")
                    .font(.sign(.caption).weight(.semibold))
                    .foregroundStyle(isUpdating ? Theme.accent : Color.secondary)
            }

            Spacer()

            if isAuthorized {
                Button {
                    showExploreBrowser = true
                } label: {
                    Image(systemName: "map")
                        .font(.sign(.headline))
                        .foregroundStyle(.primary)
                }

                Button {
                    showHistory = true
                } label: {
                    if let session = journeyStore.currentSession, session.visits.count > 1 {
                        HStack(spacing: 8) {
                            Image(systemName: "figure.walk")
                                .font(.sign(.caption).weight(.bold))
                            Text("\(session.visits.count)")
                                .font(.sign(.caption).weight(.bold))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(Theme.sign, in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white)
                    } else {
                        Image(systemName: "figure.walk.circle")
                            .font(.sign(.headline))
                            .foregroundStyle(.primary)
                    }
                }
            }

            if !isAuthorized {
                Text(statusText(lm.status))
                    .font(.sign(.caption))
                    .foregroundStyle(.secondary)
            } else if let lastUpdated = vm.lastUpdatedText {
                Text(lastUpdated)
                    .font(.sign(.caption))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 2)
    }

    private var mainCard: some View {
        Group {
            if let card = vm.card {
                VStack(alignment: .leading, spacing: 22) {
                    heroSection(card)
                    factSection(card)
                    if let err = vm.errorText {
                        inlineError(err)
                    }
                }
                .transition(.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .opacity
                ))
            } else if !isAuthorized {
                emptyState(
                    title: "Turn on location",
                    body: "The app needs your location to match your street to nearby history.",
                    systemImage: "location.slash"
                )
            } else {
                emptyState(
                    title: "Finding your street",
                    body: "Waiting for a stable location update before fetching a card.",
                    systemImage: "location.magnifyingglass"
                )
            }
        }
        .animation(.easeInOut(duration: 0.25), value: vm.card?.canonical_street ?? "")
    }

    @ViewBuilder
    private var journeyCards: some View {
        if journeyStore.isJourneyActive,
           let session = journeyStore.currentSession,
           session.visits.count > 1 {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: "figure.walk")
                        .font(.sign(.caption).weight(.bold))
                    Text("This walk, \(session.visits.count) streets")
                        .font(.sign(.caption).weight(.bold))
                    Spacer()
                }
                .foregroundStyle(Theme.accent)

                ForEach(session.visits.dropLast().reversed()) { visit in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(visit.streetName)
                            .font(.sign(.subheadline).weight(.bold))
                            .foregroundStyle(.primary)

                        if let cross = visit.crossStreet, !cross.isEmpty {
                            Text("near \(cross)")
                                .font(.sign(.caption))
                                .foregroundStyle(.secondary)
                        }

                        if let fact = visit.factSnippet, !fact.isEmpty,
                           !fact.contains("still being researched") {
                            Text(fact)
                                .font(.sign(.caption))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .lineSpacing(2)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 4)
                            .fill(Color(.systemBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 4)
                            .stroke(Color(.separator), lineWidth: 1)
                    )
                }
            }
        }
    }

    private func heroSection(_ card: CardResponse) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            let hasHeroImage = historyImageURL(card) != nil || historyImageSourceURL(card) != nil

            if hasHeroImage {
                HistoryImageView(
                    imageURL: historyImageURL(card),
                    wikipediaSourceURL: historyImageSourceURL(card)
                )
                .frame(height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color(.separator), lineWidth: 1)
                )
            }

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 6) {
                    SignPlate(name: card.canonical_street ?? "Unknown street", size: 40)
                    if let cross = card.cross_street, !cross.isEmpty {
                        SignPlate(name: cross, size: 20)
                    }
                }

                Spacer()

                if let streetName = card.canonical_street, !streetName.isEmpty {
                    Button {
                        if let loc = lm.significantLocation {
                            journeyStore.toggleFavorite(card: card, location: loc)
                        }
                    } label: {
                        Image(systemName: journeyStore.isFavorite(streetName) ? "heart.fill" : "heart")
                            .font(.sign(.title2).weight(.semibold))
                            .foregroundStyle(journeyStore.isFavorite(streetName)
                                ? Color(red: 0.75, green: 0.22, blue: 0.17)
                                : Color.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }

            if let placement = placementLine(card) {
                Text(placement)
                    .font(.sign(.subheadline))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            RoadLine().padding(.top, 4)
        }
    }

    /// "Park Place is a street in the Crown Heights section of Brooklyn"
    private func placementLine(_ card: CardResponse) -> String? {
        guard let street = card.canonical_street, !street.isEmpty else { return nil }
        // City NTA names read like "Astoria (Central)"; trim to the plain name.
        let cleanedHood = sectionName(card.neighborhood ?? "")
        let hood = cleanedHood.isEmpty ? nil : cleanedHood
        let boro = card.borough?.isEmpty == false ? card.borough : nil

        switch (hood, boro) {
        case let (hood?, boro?): return "\(street) is a street in the \(hood) section of \(boro)."
        case let (hood?, nil):   return "\(street) is a street in the \(hood) section."
        case let (nil, boro?):   return "\(street) is a street in \(boro)."
        default:                 return nil
        }
    }

    private func factSection(_ card: CardResponse) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            let historyParts = splitHistory(card)

            if let deck = historyParts.deck {
                Text(deck)
                    .font(.sign(.title3).weight(.bold))
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let body = historyParts.body {
                Text(body)
                    .font(.sign(.body))
                    .foregroundStyle(.primary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No street-name history loaded yet.")
                    .font(.sign(.body).weight(.medium))
                    .foregroundStyle(.secondary)
            }

            Rectangle()
                .fill(Color(.separator))
                .frame(height: 1)

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(historySource(card)?.label == nil ? "Coverage note" : "Source")
                        .font(.sign(.caption).weight(.bold))
                        .foregroundStyle(.secondary)

                    if let source = historySource(card), let label = source.label, !label.isEmpty {
                        Text(label)
                            .font(.sign(.footnote).weight(.semibold))
                            .foregroundStyle(.primary)
                    } else {
                        Text("This entry still needs a proper namesake source.")
                            .font(.sign(.footnote).weight(.semibold))
                            .foregroundStyle(.primary)
                    }
                }

                Spacer()

                if let source = historySource(card),
                   let urlString = source.url,
                   let url = URL(string: urlString),
                   !urlString.isEmpty {
                    Link(destination: url) {
                        HStack(spacing: 6) {
                            Text("Open")
                                .font(.sign(.caption).weight(.semibold))
                            Image(systemName: "arrow.up.right.square")
                                .font(.sign(.caption).weight(.semibold))
                        }
                        .foregroundStyle(Theme.accent)
                    }
                }
            }

            if !uniqueNearby(card.nearby).isEmpty {
                Button {
                    showStreetContext = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Street context")
                                .font(.sign(.footnote).weight(.bold))
                                .foregroundStyle(.primary)
                            Text("Nearby places if you want extra context.")
                                .font(.sign(.caption))
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Text("\(uniqueNearby(card.nearby).count)")
                            .font(.sign(.caption).weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(.secondary)

                        Image(systemName: "chevron.right")
                            .font(.sign(.caption).weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func inlineError(_ message: String) -> some View {
        Text(message)
            .font(.sign(.caption))
            .foregroundStyle(.red)
            .padding(12)
            .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
    }

    private func emptyState(title: String, body: String, systemImage: String) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(Theme.accent)

            Text(title)
                .font(.sign(.title2).weight(.bold))

            Text(body)
                .font(.sign(.body))
                .foregroundStyle(.secondary)
                .lineSpacing(3)

            if let err = vm.errorText {
                inlineError(err)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color(.separator), lineWidth: 1)
        )
    }

    private func categoryColor(_ category: String) -> Color {
        switch category.lowercased() {
        case "park":
            return Color(red: 0.21, green: 0.46, blue: 0.27)
        case "transit":
            return Color(red: 0.17, green: 0.33, blue: 0.58)
        case "food":
            return Color(red: 0.61, green: 0.24, blue: 0.19)
        case "landmark":
            return Color(red: 0.50, green: 0.33, blue: 0.11)
        default:
            return .gray
        }
    }

    private func prettyCategory(_ category: String) -> String {
        switch category.lowercased() {
        case "park":
            return "Park"
        case "transit":
            return "Transit"
        case "food":
            return "Food"
        case "landmark":
            return "Landmark"
        default:
            return category.capitalized
        }
    }

    private func distanceLabel(_ meters: Int) -> String {
        if meters >= 1000 {
            return String(format: "%.1f km away", Double(meters) / 1000.0)
        }
        return "\(meters)m away"
    }

    private func modeLabel(_ mode: String) -> String {
        switch mode {
        case "NAMED_STREET":
            return "Named Street"
        case "NUMBERED_STREET":
            return "Numbered Street"
        default:
            return mode.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private func historyBodyText(_ card: CardResponse) -> String? {
        let rawText = card.history?.blurb ?? card.history_blurb ?? card.did_you_know
        guard var text = rawText?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }

        if let neighborhood = card.neighborhood?.trimmingCharacters(in: .whitespacesAndNewlines),
           !neighborhood.isEmpty {
            let redundantPrefix = "You're in \(neighborhood). "
            if text.hasPrefix(redundantPrefix) {
                text.removeFirst(redundantPrefix.count)
            }
        }

        if text == "Check nearby landmarks for context." {
            return "Street-name history is still being added for this location."
        }

        if text.hasPrefix("Check nearby landmarks for context.") {
            return "Street-name history is still being added for this location."
        }

        return text
    }

    private func splitHistory(_ card: CardResponse) -> (deck: String?, body: String?) {
        guard let text = historyBodyText(card), !text.isEmpty else {
            return (nil, nil)
        }

        let sentences = text
            .split(separator: ".")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        guard let first = sentences.first else {
            return (nil, text)
        }

        if sentences.count == 1 {
            return (nil, text)
        }

        let deck = first + "."
        let remainder = sentences.dropFirst().joined(separator: ". ")
        let body = remainder.isEmpty ? text : remainder + "."
        return (deck, body)
    }

    private func historyImageURL(_ card: CardResponse) -> String? {
        card.history?.image_url ?? card.image_url
    }

    private func historyImageSourceURL(_ card: CardResponse) -> String? {
        card.history?.image_source_url ?? card.image_source_url ?? historySource(card)?.url
    }

    private func historySource(_ card: CardResponse) -> FactSource? {
        card.history?.source ?? card.sources?.first
    }

    private var historyImageFallback: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.secondarySystemBackground))
            Image(systemName: "photo")
                .font(.sign(.title2).weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private func uniqueNearby(_ items: [NearbyItem]) -> [NearbyItem] {
        var seen = Set<String>()
        var result: [NearbyItem] = []

        for item in items {
            let key = "\(item.name.lowercased())|\(item.category.lowercased())"
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(item)
        }

        return result
    }

    private func statusText(_ s: CLAuthorizationStatus) -> String {
        switch s {
        case .authorizedAlways: return "authorizedAlways"
        case .authorizedWhenInUse: return "authorizedWhenInUse"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
}

private struct StreetContextPage: View {
    let card: CardResponse
    @Environment(\.dismiss) private var dismiss

    private func categoryColor(_ category: String) -> Color {
        switch category.lowercased() {
        case "park":
            return Color(red: 0.21, green: 0.46, blue: 0.27)
        case "transit":
            return Color(red: 0.17, green: 0.33, blue: 0.58)
        case "food":
            return Color(red: 0.61, green: 0.24, blue: 0.19)
        case "landmark":
            return Color(red: 0.50, green: 0.33, blue: 0.11)
        default:
            return .gray
        }
    }

    private func prettyCategory(_ category: String) -> String {
        switch category.lowercased() {
        case "park":
            return "Park"
        case "transit":
            return "Transit"
        case "food":
            return "Food"
        case "landmark":
            return "Landmark"
        default:
            return category.capitalized
        }
    }

    private func distanceLabel(_ meters: Int) -> String {
        if meters >= 1000 {
            return String(format: "%.1f km away", Double(meters) / 1000.0)
        }
        return "\(meters)m away"
    }

    private func uniqueNearby(_ items: [NearbyItem]) -> [NearbyItem] {
        var seen = Set<String>()
        var result: [NearbyItem] = []

        for item in items {
            let key = "\(item.name.lowercased())|\(item.category.lowercased())"
            if seen.contains(key) { continue }
            seen.insert(key)
            result.append(item)
        }

        return result
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(uniqueNearby(card.nearby)) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Circle()
                                .fill(categoryColor(item.category))
                                .frame(width: 10, height: 10)
                                .padding(.top, 7)

                            VStack(alignment: .leading, spacing: 6) {
                                Text(item.name)
                                    .font(.sign(.headline).weight(.semibold))
                                    .foregroundStyle(.primary)

                                HStack(spacing: 8) {
                                    Text(prettyCategory(item.category))
                                        .font(.sign(.caption).weight(.bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(categoryColor(item.category).opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                                        .foregroundStyle(categoryColor(item.category))

                                    Text(distanceLabel(item.distance_m))
                                        .font(.sign(.caption))
                                        .foregroundStyle(.secondary)
                                }
                            }

                            Spacer()
                        }
                        .padding(.vertical, 6)
                    }
                } footer: {
                    Text("Nearby places are secondary context. The main card stays focused on the street name itself.").font(.sign(.footnote))
                }
            }
            .navigationTitle("Street Context")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }
            }
        }
    }
}

private struct WikipediaSummaryResponse: Decodable {
    struct Thumbnail: Decodable {
        let source: String
    }

    let thumbnail: Thumbnail?
}

private struct HistoryImageView: View {
    let imageURL: String?
    let wikipediaSourceURL: String?

    @State private var resolvedWikipediaThumbnailURL: String?
    @State private var hasAttemptedResolution = false

    var body: some View {
        Group {
            if let explicitURL = imageURL, let url = URL(string: explicitURL) {
                AsyncImage(url: url) { phase in
                    imagePhaseView(phase)
                }
            } else if let resolvedURL = resolvedWikipediaThumbnailURL, let url = URL(string: resolvedURL) {
                AsyncImage(url: url) { phase in
                    imagePhaseView(phase)
                }
            } else if wikipediaSummaryURL != nil && !hasAttemptedResolution {
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(.secondarySystemBackground))
                    ProgressView()
                }
                .task {
                    await resolveWikipediaThumbnail()
                }
            } else {
                EmptyView()
            }
        }
    }

    private var wikipediaSummaryURL: URL? {
        guard let wikipediaSourceURL,
              let url = URL(string: wikipediaSourceURL),
              let host = url.host,
              host.contains("wikipedia.org") else { return nil }

        let title = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        guard !title.isEmpty else { return nil }
        let encodedTitle = title.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        return URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(encodedTitle)")
    }

    private func imagePhaseView(_ phase: AsyncImagePhase) -> some View {
        Group {
            switch phase {
            case .success(let image):
                image
                    .resizable()
                    .scaledToFill()
            case .failure(_):
                historyImageFallback
            case .empty:
                ZStack {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(.secondarySystemBackground))
                    ProgressView()
                }
            @unknown default:
                historyImageFallback
            }
        }
    }

    @MainActor
    private func resolveWikipediaThumbnail() async {
        guard !hasAttemptedResolution else { return }
        hasAttemptedResolution = true

        guard let summaryURL = wikipediaSummaryURL else { return }

        do {
            let (data, response) = try await URLSession.shared.data(from: summaryURL)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return }
            let summary = try JSONDecoder().decode(WikipediaSummaryResponse.self, from: data)
            resolvedWikipediaThumbnailURL = summary.thumbnail?.source
        } catch {
            resolvedWikipediaThumbnailURL = nil
        }
    }

    private var historyImageFallback: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.secondarySystemBackground))
            Image(systemName: "photo")
                .font(.sign(.title2).weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }
}

private struct JourneyHistoryView: View {
    @ObservedObject var journeyStore: JourneyStore
    @Environment(\.dismiss) private var dismiss

    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }()

    var body: some View {
        NavigationStack {
            List {
                if journeyStore.sessions.isEmpty {
                    Text("No walks logged yet.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(journeyStore.sessions) { session in
                        Section {
                            ForEach(session.visits) { visit in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(visit.streetName)
                                        .font(.sign(.headline))
                                    Text(dateFormatter.string(from: visit.timestamp))
                                        .font(.sign(.caption))
                                        .foregroundStyle(.secondary)
                                    if let cross = visit.crossStreet, !cross.isEmpty {
                                        Text("Near \(cross)")
                                            .font(.sign(.caption))
                                            .foregroundStyle(.secondary)
                                    }
                                    if let fact = visit.factSnippet, !fact.isEmpty {
                                        Text(fact)
                                            .font(.sign(.subheadline))
                                            .lineLimit(3)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        } header: {
                            Text(sessionTitle(session))
                        }
                    }
                }
            }
            .navigationTitle("Walk History")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Close") {
                        dismiss()
                    }
                }
                if !journeyStore.sessions.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Clear") {
                            journeyStore.clearHistory()
                        }
                    }
                }
            }
        }
    }

    private func sessionTitle(_ session: WalkSession) -> String {
        let start = dateFormatter.string(from: session.startedAt)
        if let endedAt = session.endedAt {
            return "\(start) to \(dateFormatter.string(from: endedAt))"
        }
        return start
    }
}
