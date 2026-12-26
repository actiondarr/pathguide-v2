import Flutter
import MapKit

final class OutdoorRecordingMapFactory: NSObject, FlutterPlatformViewFactory {
  private let messenger: FlutterBinaryMessenger
  init(messenger: FlutterBinaryMessenger) { self.messenger = messenger }

  func create(withFrame frame: CGRect, viewIdentifier viewId: Int64, arguments args: Any?) -> FlutterPlatformView {
    OutdoorRecordingMap(frame: frame, channel: FlutterMethodChannel(
      name: "hk.pathguide/outdoor-recording/map/\(viewId)", binaryMessenger: messenger))
  }
}

final class OutdoorRecordingMap: NSObject, FlutterPlatformView, MKMapViewDelegate {
  private final class OverviewPin: MKPointAnnotation {
    var role = "mark"
  }

  private let map: MKMapView
  private let channel: FlutterMethodChannel
  private let position = MKPointAnnotation()
  private var accuracyRing: MKCircle?
  private var lines: [MKPolyline] = []
  private var nonReplayableLines: Set<ObjectIdentifier> = []
  private var landmarks: [MKPointAnnotation] = []
  private var hasCentered = false
  private var browsingRecording = false
  private var overviewMode = false
  private var overviewBounds = MKMapRect.null
  private var viewportGeneration = 0

  init(frame: CGRect, channel: FlutterMethodChannel) {
    self.channel = channel
    map = MKMapView(frame: frame)
    super.init()
    map.delegate = self
    // The recorder owns Core Location. Only its accepted samples reach this map.
    map.showsUserLocation = false
    map.isPitchEnabled = false
    map.isRotateEnabled = false
    map.isScrollEnabled = true
    map.isZoomEnabled = true
    map.showsCompass = false
    map.overrideUserInterfaceStyle = .dark
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "update", let args = call.arguments as? [String: Any] else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.update(args)
      result(nil)
    }
  }

  deinit { channel.setMethodCallHandler(nil) }
  func view() -> UIView { map }

  private func coordinate(_ value: [String: Any]) -> CLLocationCoordinate2D? {
    guard let lat = value["latitude"] as? Double, let lon = value["longitude"] as? Double else { return nil }
    let location = CLLocationCoordinate2D(latitude: lat, longitude: lon)
    return CLLocationCoordinate2DIsValid(location) ? location : nil
  }

  func update(_ args: [String: Any]) {
    if let action = args["cameraAction"] as? String {
      switch action {
      case "browse" where !overviewMode: browsingRecording = true
      case "follow" where !overviewMode:
        browsingRecording = false
        if accuracyRing != nil { follow(position.coordinate) }
      case "fit" where overviewMode:
        if !overviewBounds.isNull {
          viewportGeneration += 1
          fitWhenLaidOut(overviewBounds, attempt: 0, generation: viewportGeneration)
        }
      case "in" where overviewMode, "out" where overviewMode:
        viewportGeneration += 1
        let current = map.visibleMapRect
        let factor = action == "in" ? 0.5 : 2.0
        let size = MKMapSize(width: min(MKMapRect.world.width, current.width * factor),
                             height: min(MKMapRect.world.height, current.height * factor))
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return }
        map.setVisibleMapRect(MKMapRect(origin: MKMapPoint(x: current.midX - size.width/2,
                                                          y: current.midY - size.height/2),
                                        size: size), animated: false)
      default: break
      }
      // A camera action never changes the evidence overlays or requests GPS.
      return
    }
    let overview = args["overview"] as? Bool == true
    overviewMode = overview
    if overview {
      map.isScrollEnabled = true
      map.isZoomEnabled = true
    }
    var overviewCoordinates: [CLLocationCoordinate2D] = []
    if let segments = args["segments"] as? [[[String: Double]]] {
      map.removeOverlays(lines)
      nonReplayableLines.removeAll()
      let excluded = Set(overview ? (args["nonReplayableSegments"] as? [Int] ?? []) : [])
      lines = segments.enumerated().compactMap { index, segment in
        let points = segment.compactMap(coordinate)
        if overview { overviewCoordinates.append(contentsOf: points) }
        guard points.count > 1 else { return nil }
        let line = MKPolyline(coordinates: points, count: points.count)
        if excluded.contains(index) { nonReplayableLines.insert(ObjectIdentifier(line)) }
        return line
      }
      map.addOverlays(lines)
      if !overview, !hasCentered, !browsingRecording, let last = segments.last?.last, let location = coordinate(last) {
        follow(location)
      }
    }
    if let marks = args["marks"] as? [[String: Any]] {
      map.removeAnnotations(landmarks)
      landmarks = marks.compactMap { mark in
        guard let location = coordinate(mark) else { return nil }
        let pin: MKPointAnnotation
        if overview {
          let typed = OverviewPin()
          typed.role = mark["role"] as? String ?? "mark"
          pin = typed
          overviewCoordinates.append(location)
        } else {
          pin = MKPointAnnotation()
        }
        pin.coordinate = location
        pin.title = mark["label"] as? String
        return pin
      }
      map.addAnnotations(landmarks)
    }
    if overview {
      // Fit all recorded samples and landmarks, without introducing any edge
      // across separate recording segments. No live location is requested.
      if args["fit"] as? Bool != false { fitOverview(overviewCoordinates) }
      return
    }
    guard args.keys.contains("position") else { return }
    if let ring = accuracyRing { map.removeOverlay(ring) }
    let hadPosition = accuracyRing != nil
    accuracyRing = nil
    guard let point = args["position"] as? [String: Any], let location = coordinate(point),
          let accuracy = point["accuracy"] as? Double, accuracy >= 0 else {
      map.removeAnnotation(position)
      return
    }
    position.coordinate = location
    if !hadPosition { map.addAnnotation(position) }
    let ring = MKCircle(center: location, radius: accuracy)
    accuracyRing = ring
    map.insertOverlay(ring, at: 0)
    if !browsingRecording { follow(location) }
  }

  private func fitOverview(_ coordinates: [CLLocationCoordinate2D]) {
    guard !coordinates.isEmpty else { return }
    var bounds = MKMapRect.null
    for coordinate in coordinates {
      let point = MKMapPoint(coordinate)
      guard point.x.isFinite, point.y.isFinite else { continue }
      let latitude = min(85, max(-85, coordinate.latitude))
      let radius = max(1, 12 * MKMapPointsPerMeterAtLatitude(latitude))
      bounds = bounds.union(MKMapRect(x: point.x - radius, y: point.y - radius,
                                      width: radius * 2, height: radius * 2))
    }
    guard !bounds.isNull else { return }
    // Flutter delivers platform view data at creation; let the actual view
    // size settle before applying the padded fit.
    overviewBounds = bounds
    viewportGeneration += 1
    fitWhenLaidOut(bounds, attempt: 0, generation: viewportGeneration)
  }

  private func fitWhenLaidOut(_ rect: MKMapRect, attempt: Int, generation: Int) {
    guard generation == viewportGeneration else { return }
    if map.bounds.width > 80 && map.bounds.height > 80 {
      map.setVisibleMapRect(rect,
        edgePadding: UIEdgeInsets(top: 40, left: 40, bottom: 40, right: 40), animated: false)
    } else if attempt < 8 {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
        self?.fitWhenLaidOut(rect, attempt: attempt + 1, generation: generation)
      }
    }
  }

  private func follow(_ location: CLLocationCoordinate2D) {
    if hasCentered {
      map.setCenter(location, animated: false)
    } else {
      map.setRegion(MKCoordinateRegion(center: location, latitudinalMeters: 300, longitudinalMeters: 300), animated: false)
      hasCentered = true
    }
  }

  func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
    if annotation === position {
      let dot = mapView.dequeueReusableAnnotationView(withIdentifier: "position")
        ?? MKAnnotationView(annotation: annotation, reuseIdentifier: "position")
      dot.annotation = annotation
      dot.bounds.size = CGSize(width: 18, height: 18)
      dot.layer.cornerRadius = 9
      dot.layer.borderWidth = 3
      dot.layer.borderColor = UIColor.white.cgColor
      dot.backgroundColor = .systemBlue
      dot.displayPriority = .required
      dot.zPriority = .max
      return dot
    }
    let pin = mapView.dequeueReusableAnnotationView(withIdentifier: "landmark") as? MKMarkerAnnotationView
      ?? MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "landmark")
    pin.annotation = annotation
    if let marker = annotation as? OverviewPin {
      pin.canShowCallout = true
      switch marker.role {
      case "start":
        pin.markerTintColor = .systemGreen
        pin.glyphImage = UIImage(systemName: "play.fill")
        pin.displayPriority = .required
      case "end":
        pin.markerTintColor = .systemOrange
        pin.glyphImage = UIImage(systemName: "flag.fill")
        pin.displayPriority = .required
      case "gap":
        pin.markerTintColor = .systemRed
        pin.glyphImage = UIImage(systemName: "exclamationmark.triangle.fill")
        pin.displayPriority = .required
      case "bridge":
        pin.markerTintColor = .systemYellow
        pin.glyphImage = UIImage(systemName: "exclamationmark.triangle.fill")
        pin.displayPriority = .required
      case "manualGap":
        // Companion continuity annotation, never a GPS bridge or route line.
        pin.markerTintColor = .systemPurple
        pin.glyphImage = UIImage(systemName: "link")
        pin.displayPriority = .required
      default:
        pin.markerTintColor = .systemIndigo
        pin.glyphImage = UIImage(systemName: "flag.fill")
        pin.displayPriority = .defaultLow
      }
    } else {
      pin.canShowCallout = false
      pin.markerTintColor = .systemIndigo
      pin.glyphImage = UIImage(systemName: "flag.fill")
      pin.displayPriority = .defaultLow
    }
    return pin
  }

  func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
    if let ring = overlay as? MKCircle {
      let renderer = MKCircleRenderer(circle: ring)
      renderer.fillColor = UIColor.systemBlue.withAlphaComponent(0.18)
      renderer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.7)
      renderer.lineWidth = 1
      return renderer
    }
    let renderer = MKPolylineRenderer(overlay: overlay)
    if let line = overlay as? MKPolyline, nonReplayableLines.contains(ObjectIdentifier(line)) {
      renderer.strokeColor = .systemGray
      renderer.lineDashPattern = [5,5]
      renderer.lineWidth = 3
    } else {
      renderer.strokeColor = .systemCyan
      renderer.lineWidth = 5
    }
    return renderer
  }
}
