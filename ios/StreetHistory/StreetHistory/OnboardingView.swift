import SwiftUI

struct OnboardingView: View {
    @Binding var isPresented: Bool
    let journeyStore: JourneyStore

    @State private var page = 0

    private struct Page {
        let title: String
        let text: String
    }

    private let pages: [Page] = [
        Page(
            title: "Welcome to StreetLore",
            text: "Walk around NYC with the app open. It finds the street you're standing on and tells you the history behind its name."
        ),
        Page(
            title: "The Street card",
            text: "The first tab is live. It shows your street, the nearest cross street, the neighborhood, and the story of the name. Tap the heart to save a street you love."
        ),
        Page(
            title: "The Map",
            text: "The Map tab shows every street with a story near you, so you can plan a walk toward the good ones."
        ),
        Page(
            title: "Journeys",
            text: "Just walk. The app records your journeys automatically, counts every street you ever explore, and can ping you the first time you set foot on a new one."
        ),
        Page(
            title: "Make it yours",
            text: "Settings has light and dark themes, bug reports, and this walkthrough if you ever want it again. That's everything. Go walk."
        ),
    ]

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(pages.indices, id: \.self) { i in
                    VStack(spacing: 24) {
                        Spacer()
                        SignPlate(name: pages[i].title, size: 40)
                            .padding(.horizontal, 24)
                        Text(pages[i].text)
                            .font(.sign(.body))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .lineSpacing(4)
                            .padding(.horizontal, 32)
                        Spacer()
                        Spacer()
                    }
                    .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < pages.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    isPresented = false
                    Task { await journeyStore.requestNotificationPermissionIfNeeded() }
                }
            } label: {
                Text(page < pages.count - 1 ? "Next" : "Start walking")
                    .font(.sign(.headline))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .background(Theme.sign, in: RoundedRectangle(cornerRadius: 4))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 24)

            Button("Skip") {
                isPresented = false
            }
            .font(.sign(.subheadline))
            .foregroundStyle(.secondary)
            .padding(.top, 12)
            .padding(.bottom, 20)
            .opacity(page < pages.count - 1 ? 1 : 0)
        }
        .background(Color(.systemBackground).ignoresSafeArea())
    }
}
