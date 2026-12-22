import SwiftUI
import UIKit

/// A street-sign styled card rendered to an image for sharing.
struct ShareCard: View {
    let headline: String       // big line, e.g. "42 streets"
    let subhead: String        // e.g. "explored in NYC"
    let footnote: String?      // e.g. "of 918 storied NYC streets"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Spacer()
            SignPlate(name: headline, size: 72)
            Text(subhead).font(.sign(size: 30).weight(.bold))
            if let footnote {
                Text(footnote).font(.sign(size: 19))
            }
            Spacer()
            RoadLine()
            Text("StreetLore").font(.sign(size: 20).weight(.heavy))
        }
        .foregroundStyle(.white)
        .padding(32)
        .frame(width: 400, height: 500, alignment: .leading)
        .background(Theme.asphalt)
    }

    @MainActor
    func rendered() -> UIImage? {
        let renderer = ImageRenderer(content: self)
        renderer.scale = 3
        return renderer.uiImage
    }
}
