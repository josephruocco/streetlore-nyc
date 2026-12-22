import SwiftUI
import MapKit

/// Annotation that carries the fact so taps can surface it.
final class FactAnnotation: NSObject, MKAnnotation {
    let fact: FactMapItem
    /// Dynamic so MapKit animates the pin when we slide it along the street.
    @objc dynamic var coordinate: CLLocationCoordinate2D
    var title: String? { fact.street_name.capitalized }

    init(fact: FactMapItem) {
        self.fact = fact
        self.coordinate = fact.coordinate
    }
}

/// Polyline that remembers which street it belongs to.
final class StreetPolyline: MKPolyline {
    var confidence: Double = 0.8
    var key: String = ""
    var street: String = ""
}

/// UIKit map. MapKit renders overlays natively and recycles annotation views,
/// so this handles hundreds of street lines that SwiftUI's Map cannot.
struct StreetMapView: UIViewRepresentable {
    var lines: [StreetLine]
    var facts: [FactMapItem]
    var cameraTarget: MKCoordinateRegion?
    var onSelect: (FactMapItem) -> Void
    var onRegionChange: (MKCoordinateRegion) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.pointOfInterestFilter = .excludingAll
        map.register(MKAnnotationView.self,
                     forAnnotationViewWithReuseIdentifier: Coordinator.reuseID)
        map.register(MKMarkerAnnotationView.self,
                     forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        if let target = cameraTarget {
            map.setRegion(target, animated: false)
            context.coordinator.lastApplied = target
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        let changedLines = context.coordinator.syncOverlays(map, lines: lines)
        let changedPins = context.coordinator.syncAnnotations(map, facts: facts)
        if changedLines || changedPins { context.coordinator.repositionPins(map) }

        if let target = cameraTarget, !context.coordinator.matchesLastApplied(target) {
            context.coordinator.lastApplied = target
            map.setRegion(target, animated: true)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        static let reuseID = "factPin"
        var parent: StreetMapView
        var lastApplied: MKCoordinateRegion?
        private var overlayKeys = Set<String>()
        private var annotationKeys = Set<String>()

        init(_ parent: StreetMapView) { self.parent = parent }

        func matchesLastApplied(_ r: MKCoordinateRegion) -> Bool {
            guard let l = lastApplied else { return false }
            return abs(l.center.latitude - r.center.latitude) < 0.000001
                && abs(l.center.longitude - r.center.longitude) < 0.000001
                && abs(l.span.latitudeDelta - r.span.latitudeDelta) < 0.000001
        }

        /// Add/remove only what changed rather than rebuilding every frame.
        @discardableResult
        func syncOverlays(_ map: MKMapView, lines: [StreetLine]) -> Bool {
            let incoming = Dictionary(lines.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let newKeys = Set(incoming.keys)
            guard newKeys != overlayKeys else { return false }

            let stale = map.overlays.compactMap { $0 as? StreetPolyline }.filter { !newKeys.contains($0.key) }
            if !stale.isEmpty { map.removeOverlays(stale) }

            let toAdd = newKeys.subtracting(overlayKeys)
            var added: [StreetPolyline] = []
            for key in toAdd {
                guard let line = incoming[key] else { continue }
                var coords = line.coordinates
                guard coords.count >= 2 else { continue }
                let poly = StreetPolyline(coordinates: &coords, count: coords.count)
                poly.confidence = line.confidence
                poly.key = key
                poly.street = line.street_name.lowercased()
                added.append(poly)
            }
            if !added.isEmpty { map.addOverlays(added) }
            overlayKeys = newKeys
            return true
        }

        @discardableResult
        func syncAnnotations(_ map: MKMapView, facts: [FactMapItem]) -> Bool {
            let incoming = Dictionary(facts.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let newKeys = Set(incoming.keys)
            guard newKeys != annotationKeys else { return false }

            let stale = map.annotations.compactMap { $0 as? FactAnnotation }
                .filter { !newKeys.contains($0.fact.id) }
            if !stale.isEmpty { map.removeAnnotations(stale) }

            let toAdd = newKeys.subtracting(annotationKeys).compactMap { incoming[$0] }
            if !toAdd.isEmpty { map.addAnnotations(toAdd.map(FactAnnotation.init)) }
            annotationKeys = newKeys
            return true
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let street = overlay as? StreetPolyline else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let r = MKPolylineRenderer(polyline: street)
            r.strokeColor = Theme.signUI.withAlphaComponent(0.9)
            r.lineWidth = 3
            r.lineCap = .round
            r.lineJoin = .round
            return r
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKClusterAnnotation {
                let cluster = mapView.dequeueReusableAnnotationView(
                    withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
                if let marker = cluster as? MKMarkerAnnotationView {
                    marker.markerTintColor = Theme.signUI
                    marker.titleVisibility = .hidden
                    marker.subtitleVisibility = .hidden
                }
                return cluster
            }
            guard let fact = annotation as? FactAnnotation else { return nil }
            let view = mapView.dequeueReusableAnnotationView(withIdentifier: Self.reuseID, for: annotation)
            let sign = signImage(fact.fact.street_name.capitalized)
            view.image = sign
            view.centerOffset = CGPoint(x: 0, y: -sign.size.height / 2)
            view.displayPriority = .defaultLow
            view.clusteringIdentifier = "storiedStreet"
            view.isAccessibilityElement = true
            view.accessibilityLabel = fact.title
            return view
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            if let fact = (view.annotation as? FactAnnotation)?.fact {
                parent.onSelect(fact)
                mapView.deselectAnnotation(view.annotation, animated: false)
            }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            repositionPins(mapView)
            parent.onRegionChange(mapView.region)
        }

        /// Long streets can run far past the viewport, leaving their pin offscreen.
        /// Slide each pin to the point on its own line nearest the middle of the view.
        func repositionPins(_ map: MKMapView) {
            let visible = map.visibleMapRect
            let center = MKMapPoint(map.region.center)

            var byStreet: [String: [StreetPolyline]] = [:]
            for poly in map.overlays.compactMap({ $0 as? StreetPolyline }) where poly.boundingMapRect.intersects(visible) {
                byStreet[poly.street, default: []].append(poly)
            }
            guard !byStreet.isEmpty else { return }

            for pin in map.annotations.compactMap({ $0 as? FactAnnotation }) {
                guard let polys = byStreet[pin.fact.street_name.lowercased()] else { continue }

                var best: MKMapPoint?
                var bestDistance = Double.greatestFiniteMagnitude
                for poly in polys {
                    let points = poly.points()
                    for i in 0..<poly.pointCount where visible.contains(points[i]) {
                        let d = points[i].distance(to: center)
                        if d < bestDistance {
                            bestDistance = d
                            best = points[i]
                        }
                    }
                }

                if let best, best.coordinate.latitude != pin.coordinate.latitude
                    || best.coordinate.longitude != pin.coordinate.longitude {
                    pin.coordinate = best.coordinate
                }
            }
        }

        private let signs = NSCache<NSString, UIImage>()

        /// A street sign on a short pole whose foot stands on the street.
        private func signImage(_ name: String) -> UIImage {
            if let hit = signs.object(forKey: name as NSString) { return hit }
            let parts = Theme.signText(name)
            let text = NSMutableAttributedString(string: parts.main, attributes: [
                .font: Theme.uiFont(14, .heavy), .foregroundColor: UIColor.white])
            if let suffix = parts.suffix {
                text.append(NSAttributedString(string: " " + suffix, attributes: [
                    .font: Theme.uiFont(8, .heavy), .foregroundColor: UIColor.white, .baselineOffset: 4]))
            }
            let words = text.size()
            let plate = CGRect(x: 0, y: 0, width: ceil(words.width) + 14, height: 24)
            let image = UIGraphicsImageRenderer(size: CGSize(width: plate.width, height: 36)).image { ctx in
                UIColor.darkGray.setFill()
                ctx.fill(CGRect(x: plate.midX - 1.5, y: 24, width: 3, height: 12))
                Theme.signUI.setFill()
                UIBezierPath(roundedRect: plate, cornerRadius: 4).fill()
                UIColor.white.setStroke()
                UIBezierPath(roundedRect: plate.insetBy(dx: 1.5, dy: 1.5), cornerRadius: 3).stroke()
                text.draw(at: CGPoint(x: 7, y: (24 - words.height) / 2 + 1))
            }
            signs.setObject(image, forKey: name as NSString)
            return image
        }
    }
}
