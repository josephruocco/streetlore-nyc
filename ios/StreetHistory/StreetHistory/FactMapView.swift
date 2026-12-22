import SwiftUI
import MapKit
import Combine

struct FactMapItem: Codable, Identifiable, Hashable {
    var id: String { street_name }
    let street_name: String
    let fact_text: String
    let namesake: String?
    let source_label: String?
    let source_url: String?
    let confidence: Double
    let lat: Double
    let lon: Double
    let borough: String?
    let neighborhood: String?
    let rarity: String?
    let kind: String?          // "street" | "place"

    var isPlace: Bool { kind == "place" }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
}

struct StreetLine: Codable, Identifiable {
    let street_name: String
    let namesake: String?
    let confidence: Double
    let path: [[Double]]          // [[lat, lon], ...]

    var id: String { "\(street_name)|\(path.first?.first ?? 0)|\(path.first?.last ?? 0)" }
    var coordinates: [CLLocationCoordinate2D] {
        path.compactMap { p in
            p.count >= 2 ? CLLocationCoordinate2D(latitude: p[0], longitude: p[1]) : nil
        }
    }
}

@MainActor
final class FactMapViewModel: ObservableObject {
    @Published var facts: [FactMapItem] = []
    @Published var lines: [StreetLine] = []
    @Published var isLoading = false
    @Published var errorText: String?

    private var lastLineFetch = Date.distantPast
    private var lastLineBox: String = ""

    /// Street geometry for the visible box. Skipped when zoomed way out.
    func loadLines(for region: MKCoordinateRegion) async {
        guard region.span.latitudeDelta < 0.14 else {
            if !lines.isEmpty { lines = [] }
            return
        }
        let minLat = region.center.latitude - region.span.latitudeDelta / 2
        let maxLat = region.center.latitude + region.span.latitudeDelta / 2
        let minLon = region.center.longitude - region.span.longitudeDelta / 2
        let maxLon = region.center.longitude + region.span.longitudeDelta / 2
        // Skip refetching for tiny camera nudges.
        let box = String(format: "%.3f,%.3f,%.3f,%.3f", minLat, minLon, maxLat, maxLon)
        guard box != lastLineBox, Date().timeIntervalSince(lastLineFetch) > 0.4 else { return }
        lastLineBox = box
        lastLineFetch = Date()

        var comps = URLComponents(string: "\(baseURL)/v1/facts/lines")!
        comps.queryItems = [
            .init(name: "min_lat", value: "\(minLat)"), .init(name: "min_lon", value: "\(minLon)"),
            .init(name: "max_lat", value: "\(maxLat)"), .init(name: "max_lon", value: "\(maxLon)"),
            .init(name: "limit_n", value: "1500"),
        ]
        var req = URLRequest(url: comps.url!)
        req.timeoutInterval = 20
        do {
            let (data, _) = try await URLSession.shared.data(for: req)
            lines = try JSONDecoder().decode([StreetLine].self, from: data)
        } catch {
            // Highlights are a nice-to-have; keep the map usable if this fails.
        }
    }

    private let baseURL: String
    private static let cacheKey = "cachedMapFacts"
    private static let cacheTimestampKey = "cachedMapFactsTimestamp"
    private static let cacheTTL: TimeInterval = 120 // 2 min, so new facts show fast

    init() {
        self.baseURL = Bundle.main.object(forInfoDictionaryKey: "APIBaseURL") as? String
            ?? "https://nyc-street-history.onrender.com"
    }

    func load() async {
        guard facts.isEmpty else { return }

        // Try loading from disk cache first
        if let cached = loadFromCache() {
            facts = cached
            // Refresh in background if cache is older than TTL
            if isCacheStale() {
                Task { await fetchAndCache() }
            }
            return
        }

        // No cache — fetch from network
        isLoading = true
        errorText = nil
        await fetchAndCache()
        isLoading = false
    }

    func retry() async {
        errorText = nil
        isLoading = true
        await fetchAndCache()
        isLoading = false
    }

    private func fetchAndCache() async {
        do {
            var comps = URLComponents(string: "\(baseURL)/v1/facts/map")!
            comps.queryItems = [.init(name: "min_confidence", value: "0.0")]
            var req = URLRequest(url: comps.url!)
            req.timeoutInterval = 30
            let (data, resp) = try await URLSession.shared.data(for: req)
            let http = resp as! HTTPURLResponse
            guard (200..<300).contains(http.statusCode) else {
                if facts.isEmpty { errorText = "Server error (\(http.statusCode))" }
                return
            }
            let decoded = try JSONDecoder().decode([FactMapItem].self, from: data)
            facts = decoded
            saveToCache(data)
        } catch {
            if facts.isEmpty { errorText = error.localizedDescription }
        }
    }

    private func saveToCache(_ data: Data) {
        UserDefaults.standard.set(data, forKey: Self.cacheKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.cacheTimestampKey)
    }

    private func loadFromCache() -> [FactMapItem]? {
        guard let data = UserDefaults.standard.data(forKey: Self.cacheKey) else { return nil }
        return try? JSONDecoder().decode([FactMapItem].self, from: data)
    }

    private func isCacheStale() -> Bool {
        let ts = UserDefaults.standard.double(forKey: Self.cacheTimestampKey)
        guard ts > 0 else { return true }
        return Date().timeIntervalSince1970 - ts > Self.cacheTTL
    }
}

struct FactMapView: View {
    @StateObject private var vm = FactMapViewModel()
    @StateObject private var lm = LocationManager()
    @State private var selectedFact: FactMapItem?
    @State private var nearbyIndex: Int = 0
    @State private var nearbyMode = false
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var cameraTarget: MKCoordinateRegion? = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 40.6782, longitude: -73.9442),
        span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08)
    )
    @State private var visibleRegion: MKCoordinateRegion?

    /// Only the pins inside the current viewport (deduped by name, capped),
    /// so the map isn't drawing all ~670 annotations at once.
    private var visibleFacts: [FactMapItem] {
        guard let r = visibleRegion else { return Array(vm.facts.prefix(250)) }
        let latMin = r.center.latitude - r.span.latitudeDelta / 2 - 0.005
        let latMax = r.center.latitude + r.span.latitudeDelta / 2 + 0.005
        let lonMin = r.center.longitude - r.span.longitudeDelta / 2 - 0.005
        let lonMax = r.center.longitude + r.span.longitudeDelta / 2 + 0.005
        // A long street's point can sit far outside the view while its line runs
        // right through it, so keep any street whose line is on screen too.
        var streetsOnScreen = Set<String>()
        for line in vm.lines {
            let onScreen = line.path.contains { p in
                p.count >= 2 && p[0] >= latMin && p[0] <= latMax && p[1] >= lonMin && p[1] <= lonMax
            }
            if onScreen { streetsOnScreen.insert(line.street_name.lowercased()) }
        }

        var seen = Set<String>()
        var out: [FactMapItem] = []
        for f in vm.facts {
            let pointInView = f.lat >= latMin && f.lat <= latMax && f.lon >= lonMin && f.lon <= lonMax
            if !pointInView && !streetsOnScreen.contains(f.street_name.lowercased()) { continue }
            if !seen.insert(f.id).inserted { continue }
            out.append(f)
            if out.count >= 300 { break }
        }
        return out
    }

    private var searchResults: [FactMapItem] {
        guard !searchText.isEmpty else { return [] }
        let query = searchText.lowercased()
        return vm.facts.filter { $0.street_name.lowercased().contains(query) }
    }

    private var nearbyFacts: [FactMapItem] {
        guard let loc = lm.significantLocation else { return [] }
        let userLat = loc.coordinate.latitude
        let userLon = loc.coordinate.longitude
        return vm.facts.sorted { a, b in
            let dA = (a.lat - userLat) * (a.lat - userLat) + (a.lon - userLon) * (a.lon - userLon)
            let dB = (b.lat - userLat) * (b.lat - userLat) + (b.lon - userLon) * (b.lon - userLon)
            return dA < dB
        }
    }

    private func distanceText(_ fact: FactMapItem) -> String? {
        guard let loc = lm.significantLocation else { return nil }
        let factLoc = CLLocation(latitude: fact.lat, longitude: fact.lon)
        let meters = Int(loc.distance(from: factLoc))
        if meters >= 1000 {
            return String(format: "%.1f km away", Double(meters) / 1000.0)
        }
        return "\(meters)m away"
    }

    var body: some View {
        ZStack {
            StreetMapView(
                lines: vm.lines,
                facts: visibleFacts,
                cameraTarget: cameraTarget,
                onSelect: { fact in
                    nearbyMode = false
                    selectedFact = fact
                },
                onRegionChange: { region in
                    visibleRegion = region
                    Task { await vm.loadLines(for: region) }
                }
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    factCountBadge

                    Spacer()

                    Button {
                        withAnimation { showSearch.toggle() }
                        nearbyMode = false
                        if !showSearch { searchText = "" }
                    } label: {
                        Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                            .font(.sign(.caption).weight(.bold))
                            .padding(10)
                            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
                    }

                    Button {
                        enterNearbyMode()
                    } label: {
                        Image(systemName: nearbyMode ? "location.fill" : "location")
                            .font(.sign(.caption).weight(.bold))
                            .padding(10)
                            .background(nearbyMode ? AnyShapeStyle(Theme.sign) : AnyShapeStyle(Color(.systemBackground)), in: RoundedRectangle(cornerRadius: 4))
                            .foregroundStyle(nearbyMode ? .white : .primary)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                if showSearch {
                    VStack(spacing: 0) {
                        HStack {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField("Search streets…", text: $searchText)
                                .textFieldStyle(.plain)
                                .autocorrectionDisabled()
                        }
                        .padding(12)
                        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
                        .padding(.horizontal, 16)
                        .padding(.top, 8)

                        if !searchResults.isEmpty {
                            ScrollView {
                                VStack(spacing: 2) {
                                    ForEach(searchResults.prefix(8)) { fact in
                                        Button {
                                            selectedFact = fact
                                            nearbyMode = false
                                            cameraTarget = MKCoordinateRegion(
                                                center: fact.coordinate,
                                                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
                                            )
                                            showSearch = false
                                            searchText = ""
                                        } label: {
                                            HStack {
                                                Circle()
                                                    .fill(markerColor(fact.confidence))
                                                    .frame(width: 8, height: 8)
                                                Text(prettifyStreetName(fact.street_name))
                                                    .font(.sign(.subheadline).weight(.medium))
                                                    .foregroundStyle(Color.primary)
                                                Spacer()
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 10)
                                        }
                                    }
                                }
                                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
                                .padding(.horizontal, 16)
                                .padding(.top, 4)
                            }
                            .frame(maxHeight: 300)
                        }
                    }
                }

                Spacer()

                if nearbyMode && !nearbyFacts.isEmpty {
                    nearbyCardCarousel
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if let fact = selectedFact {
                    factCard(fact, showDistance: false)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.easeInOut(duration: 0.25), value: selectedFact?.id)
            .animation(.easeInOut(duration: 0.25), value: nearbyMode)

            if vm.isLoading {
                ProgressView("Loading facts…")
                    .padding()
                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
            }

            if let error = vm.errorText {
                VStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.sign(.title2))
                    Text(error)
                        .font(.sign(.caption))
                        .multilineTextAlignment(.center)
                    Button("Retry") {
                        Task { await vm.retry() }
                    }
                    .font(.sign(.subheadline).weight(.semibold))
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Theme.sign, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
                }
                .padding()
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
            }
        }
        .task {
            await vm.load()
        }
        .onAppear {
            lm.requestPermissionAndStart()
        }
        .onChange(of: nearbyIndex) { _, idx in
            guard nearbyMode, idx < nearbyFacts.count else { return }
            let fact = nearbyFacts[idx]
            withAnimation {
                cameraTarget = MKCoordinateRegion(
                    center: fact.coordinate,
                    span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
                )
            }
        }
    }

    private func enterNearbyMode() {
        showSearch = false
        searchText = ""
        selectedFact = nil
        nearbyIndex = 0
        nearbyMode = true
        if let loc = lm.significantLocation {
            cameraTarget = MKCoordinateRegion(
                center: loc.coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.015, longitudeDelta: 0.015)
            )
        }
    }

    private var nearbyCardCarousel: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "location.fill")
                    .font(.sign(.caption2).weight(.bold))
                Text("Near you")
                    .font(.sign(.caption).weight(.bold))
                Text("·")
                    .foregroundStyle(.secondary)
                Text("\(nearbyIndex + 1) of \(min(nearbyFacts.count, 20))")
                    .font(.sign(.caption))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    nearbyMode = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.sign(.body))
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
            .padding(.horizontal, 16)

            TabView(selection: $nearbyIndex) {
                ForEach(Array(nearbyFacts.prefix(20).enumerated()), id: \.element.id) { idx, fact in
                    factCard(fact, showDistance: true)
                        .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 260)
        }
        .padding(.bottom, 8)
    }

    private var factCountBadge: some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.circle.fill")
                .font(.sign(.caption).weight(.bold))
            Text("\(vm.facts.count) streets")
                .font(.sign(.caption).weight(.bold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 4))
    }

    private func factCard(_ fact: FactMapItem, showDistance: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SignPlate(name: prettifyStreetName(fact.street_name), size: 24)

                Spacer()

                if !nearbyMode {
                    Button {
                        selectedFact = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.sign(.title3))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            HStack(spacing: 10) {
                if let namesake = fact.namesake, !namesake.isEmpty {
                    Text("Named for: \(namesake)")
                        .font(.sign(.caption).weight(.semibold))
                        .foregroundStyle(Theme.accent)
                }
                if showDistance, let dist = distanceText(fact) {
                    Text(dist)
                        .font(.sign(.caption2).weight(.semibold))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.secondary)
                }
            }

            Text(fact.fact_text)
                .font(.sign(.subheadline).weight(.medium))
                .foregroundStyle(.primary)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                if let source = fact.source_label {
                    Text(source)
                        .font(.sign(.caption2).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                confidencePill(fact.confidence)
            }
        }
        .padding(18)
        .background(
            RoundedRectangle(cornerRadius: 4)
                .fill(Color(.systemBackground))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(Color(.separator), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    private func confidencePill(_ confidence: Double) -> some View {
        let pct = Int(confidence * 100)
        return Text("\(pct)%")
            .font(.sign(.caption2).weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(markerColor(confidence).opacity(0.15), in: RoundedRectangle(cornerRadius: 4))
            .foregroundStyle(markerColor(confidence))
    }

    private func markerColor(_ confidence: Double) -> Color {
        if confidence >= 0.85 {
            return Theme.accent
        } else if confidence >= 0.65 {
            return .secondary
        } else {
            return Color(red: 0.61, green: 0.24, blue: 0.19)
        }
    }

    private func prettifyStreetName(_ name: String) -> String {
        name.split(separator: " ")
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}
