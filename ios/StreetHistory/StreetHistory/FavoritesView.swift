import SwiftUI

struct FavoritesView: View {
    @ObservedObject var journeyStore: JourneyStore

    var body: some View {
        NavigationStack {
            Group {
                if journeyStore.favorites.isEmpty {
                    VStack(spacing: 16) {
                        Image(systemName: "heart.slash")
                            .font(.system(size: 36, weight: .semibold))
                            .foregroundStyle(Theme.accent)

                        Text("No favorites yet")
                            .font(.sign(.title3).weight(.bold))

                        Text("Tap the heart on any street card to save it here.")
                            .font(.sign(.subheadline))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(.systemBackground).ignoresSafeArea())
                } else {
                    List {
                        ForEach(journeyStore.favorites) { visit in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(visit.streetName)
                                    .font(.sign(.headline).weight(.bold))

                                if let neighborhood = visit.neighborhood {
                                    HStack(spacing: 6) {
                                        Circle()
                                            .fill(Theme.accent)
                                            .frame(width: 6, height: 6)
                                        Text(neighborhood)
                                            .font(.sign(.caption).weight(.semibold))
                                            .foregroundStyle(Theme.accent)
                                    }
                                }

                                if let fact = visit.factSnippet, !fact.isEmpty,
                                   !fact.contains("still being researched") {
                                    Text(fact)
                                        .font(.sign(.subheadline))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(3)
                                        .lineSpacing(2)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { offsets in
                            journeyStore.removeFavorite(at: offsets)
                        }
                    }
                }
            }
            .navigationTitle("Favorites")
        }
    }
}
