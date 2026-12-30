import Flutter
import AVFoundation
import CoreVideo
import CoreImage
import CryptoKit
import CoreLocation
import CoreMotion
import MapKit
import ImageIO
import Vision
@testable import Runner
import UIKit
import XCTest

class RunnerTests: XCTestCase {
  @MainActor func testB67MapViewportWorksWithoutChangingGPSOrRecordingData() throws {
    let messenger = NavigationTestMessenger()
    func make(_ name: String) -> OutdoorRecordingMap {
      OutdoorRecordingMap(frame: CGRect(x: 0, y: 0, width: 400, height: 260),
        channel: FlutterMethodChannel(name: name, binaryMessenger: messenger))
    }
    func point(_ x: Double) -> [String:Double] { ["latitude":22.3,"longitude":x] }
    let overview = make("b67-overview")
    let map = try XCTUnwrap(overview.view() as? MKMapView)
    overview.update(["overview":true, "segments":[[point(114.1),point(114.11)]],
                     "marks":[["latitude":22.3,"longitude":114.11,"label":"最後已錄點","role":"end"]]])
    let full = map.visibleMapRect
    let line = try XCTUnwrap(map.overlays.compactMap { $0 as? MKPolyline }.first)
    overview.update(["cameraAction":"in"])
    XCTAssertLessThan(map.visibleMapRect.width,full.width*0.85)
    overview.update(["cameraAction":"out"])
    XCTAssertGreaterThan(map.visibleMapRect.width,full.width*0.85)
    map.setCenter(CLLocationCoordinate2D(latitude:22.3,longitude:114.4), animated:false)
    overview.update(["overview":true,"fit":false,
                     "marks":[["latitude":22.3,"longitude":114.11,"label":"Last recorded point","role":"end"]]])
    XCTAssertEqual(map.centerCoordinate.longitude,114.4,accuracy:0.003)
    XCTAssertEqual(map.annotations.first?.title ?? nil,"Last recorded point")
    overview.update(["cameraAction":"fit"])
    XCTAssertEqual(map.centerCoordinate.longitude,114.105,accuracy:0.003)
    XCTAssertTrue(map.overlays.compactMap { $0 as? MKPolyline }.first === line)
    XCTAssertFalse(map.showsUserLocation)

    let recording = make("b67-recording")
    let live = try XCTUnwrap(recording.view() as? MKMapView)
    func fix(_ x: Double) -> [String:Double] { ["latitude":22.3,"longitude":x,"accuracy":4] }
    recording.update(["position":fix(114.1)])
    recording.update(["cameraAction":"browse"])
    live.setCenter(CLLocationCoordinate2D(latitude:22.3,longitude:114.4),animated:false)
    recording.update(["position":fix(114.12),"segments":[[point(114.1),point(114.12)]]])
    XCTAssertTrue(live.isScrollEnabled && live.isZoomEnabled)
    XCTAssertEqual(live.centerCoordinate.longitude,114.4,accuracy:0.003)
    XCTAssertEqual(try XCTUnwrap(live.annotations.first).coordinate.longitude,114.12,accuracy:0.0001)
    XCTAssertEqual(live.overlays.compactMap { $0 as? MKPolyline }.first?.pointCount,2)
    recording.update(["cameraAction":"follow"])
    XCTAssertEqual(live.centerCoordinate.longitude,114.12,accuracy:0.003)
    recording.update(["position":fix(114.125)])
    XCTAssertEqual(live.centerCoordinate.longitude,114.125,accuracy:0.003)
    XCTAssertFalse(live.showsUserLocation)
  }

  @MainActor func testG19RecordedOverviewHasNoInferredGapAndNoLiveLocation() throws {
    let messenger = NavigationTestMessenger()
    let channel = FlutterMethodChannel(name: "g19-map-test", binaryMessenger: messenger)
    let view = OutdoorRecordingMap(frame: CGRect(x: 0, y: 0, width: 320, height: 260), channel: channel)
    func point(_ x: Double) -> [String: Double] {
      ["latitude": 0, "longitude": x]
    }
    view.update([
      "overview": true,
      "nonReplayableSegments": [1],
      "segments": [[point(0), point(0.001)], [point(0.005), point(0.006)]],
      "marks": [
        ["latitude": 0.0, "longitude": 0.0, "label": "start", "role": "start"],
        ["latitude": 0.0, "longitude": 0.001, "label": "gap left", "role": "gap"],
        ["latitude": 0.0, "longitude": 0.005, "label": "gap right", "role": "gap"],
      ],
    ])
    let map = try XCTUnwrap(view.view() as? MKMapView)
    let lines = map.overlays.compactMap { $0 as? MKPolyline }
    XCTAssertEqual(lines.count, 2)
    XCTAssertTrue(lines.allSatisfy { $0.pointCount == 2 })
    XCTAssertFalse(map.showsUserLocation)
    XCTAssertTrue(map.isZoomEnabled)
    XCTAssertTrue(map.isScrollEnabled)
    XCTAssertEqual(map.annotations.compactMap { $0.title ?? nil }.count, 3)
    XCTAssertEqual(lines[0].coordinate.longitude, 0.0005, accuracy: 0.0001)
    XCTAssertEqual(lines[1].coordinate.longitude, 0.0055, accuracy: 0.0001)
    XCTAssertNil((view.mapView(map, rendererFor: lines[0]) as? MKPolylineRenderer)?.lineDashPattern)
    XCTAssertEqual((view.mapView(map, rendererFor: lines[1]) as? MKPolylineRenderer)?.lineDashPattern?.count, 2)
  }

  func testOfflineSyntheticLandmarkRepeatedAppearanceDistances() throws {
    let sign = RouteLandmarkProbe.fixtureJPEG()
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let other = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 240), format: format)
      .jpegData(withCompressionQuality: 0.9) { context in
        UIColor.black.setFill(); context.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        for y in 0..<6 {
          for x in 0..<8 where (x + y).isMultiple(of: 2) {
            UIColor.white.setFill(); context.fill(CGRect(x: CGFloat(x * 40), y: CGFloat(y * 40), width: 40, height: 40))
          }
        }
      }
    let a = try RouteLandmarkAnalyzer.analyze(jpeg: sign, width: 320, height: 240, includeText: false)
    // Separate re-analysis of identical bytes, not just reusing an archive.
    // This is a measurement-only experiment; a repeatability gate failure
    // must be reported, not fixed by relaxing production thresholds.
    let repeated = try (0..<4).map { _ in
      try RouteLandmarkAnalyzer.analyze(jpeg: sign, width: 320, height: 240, includeText: false)
    }
    let distinct = try RouteLandmarkAnalyzer.analyze(jpeg: other, width: 320, height: 240, includeText: false)
    let values = try RouteLandmarkAnalyzer.distances(a.feature,
      references: [a.feature] + repeated.map(\.feature) + [distinct.feature], cancelled: { false })
    XCTAssertEqual(values.count, 6)
    XCTAssertEqual(values[0], 0, accuracy: 0.001)
    XCTAssertTrue(values.allSatisfy { $0.isFinite && $0 >= 0 })
    // The existing Dart candidate threshold is 8.0; this is only a report
    // against that unchanged value, not a replacement threshold or pass
    // condition. The first strict self-vs-repeat probe failed on simulator.
    let repeatDistances = Array(values[1...4])
    let candidateGatePass = repeatDistances.allSatisfy { $0 <= 8.0 }
    let adjacentRepeatDistances = try (0..<3).map { i in
      try Double(RouteLandmarkAnalyzer.distance(repeated[i].feature, repeated[i + 1].feature))
    }
    print("H_NATIVE_FEATUREPRINT synthetic-only self=\(values[0]) independently-repeated=\(repeatDistances) adjacent-repeat=\(adjacentRepeatDistances) distinct-pattern=\(values[5]) repeatability-gate-pass=\(candidateGatePass); no physical-position claim")

  }

  // R4 diagnostic only: fixed synthetic JPEGs, independent observations,
  // cold-vs-warm separation and revision-specific distances. This does not
  // change the production revision, threshold, or stored-route format.
  func testG18PreparedLandmarkReferencesExperimentPreservesDistances() throws {
    let data = RouteLandmarkProbe.fixtureJPEG()
    let values = try (0..<3).map { _ in
      try RouteLandmarkAnalyzer.analyze(jpeg: data, width: 320, height: 240, includeText: false).feature
    }
    let references = [values[0], values[1], values[2]]
    let prepared = try RouteLandmarkAnalyzer.prepareReferences(references, cancelled: { false })
    XCTAssertEqual(prepared.count, references.count)
    for query in values {
      let original = try RouteLandmarkAnalyzer.distances(query, references: references, cancelled: { false })
      let cached = try RouteLandmarkAnalyzer.distances(query, prepared: prepared, cancelled: { false })
      XCTAssertEqual(original, cached)
    }
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.prepareReferences([Data([1,2,3])], cancelled: { false }))
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.distances(values[0], prepared: prepared, cancelled: { true }))
    // No shared global cache or production state; the prepared object is scoped
    // to this experiment, released when it exits. Production use stays gated.
  }

  func testG18FeaturePrintRevisionRepeatabilityProbe() throws {
    let a = RouteLandmarkProbe.fixtureJPEG()
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let b = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 240), format: format)
      .jpegData(withCompressionQuality: 0.9) { ctx in
        UIColor.black.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        UIColor.white.setFill(); ctx.fill(CGRect(x: 20, y: 20, width: 100, height: 180))
      }
    func decode(_ data: Data) throws -> CGImage {
      guard let source = CGImageSourceCreateWithData(data as CFData, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw RouteLandmarkError.invalid }
      return image
    }
    let firstImage = try decode(a), differentImage = try decode(b)
    XCTAssertEqual(firstImage.width, differentImage.width)
    XCTAssertEqual(firstImage.height, differentImage.height)
    func make(_ image: CGImage, revision: Int) throws -> VNFeaturePrintObservation {
      let request = VNGenerateImageFeaturePrintRequest()
      request.revision = revision; request.imageCropAndScaleOption = .scaleFit
      #if targetEnvironment(simulator)
      request.usesCPUOnly = true
      #endif
      try VNImageRequestHandler(cgImage: image, orientation: .up, options: [:]).perform([request])
      guard let value = request.results?.first else { throw RouteLandmarkError.invalid }
      return value
    }
    func distance(_ a: VNFeaturePrintObservation, _ b: VNFeaturePrintObservation) throws -> Float {
      var result: Float = 0
      try a.computeDistance(&result, to: b)
      XCTAssertTrue(result.isFinite && result >= 0)
      return result
    }
    for revision in VNGenerateImageFeaturePrintRequest.supportedRevisions.sorted() {
      let cold = try make(firstImage, revision: revision)
      var repeats = [VNFeaturePrintObservation]()
      for _ in 0..<30 { repeats.append(try make(firstImage, revision: revision)) }
      let coldToWarm = try repeats.map { try distance(cold, $0) }
      let warmToWarm = try repeats.dropFirst().map { try distance(repeats[0], $0) }
      let different = try make(differentImage, revision: revision)
      let distinct = try distance(repeats[0], different)
      XCTAssertEqual(try distance(cold, cold), 0, accuracy: 0.001)
      let gate = coldToWarm.allSatisfy { $0 <= 8 } && warmToWarm.allSatisfy { $0 <= 8 } && distinct > 8
      print("G18_R4 revision=\(revision) coldToWarm=\(coldToWarm) warmToWarm=\(warmToWarm) distinct=\(distinct) synthetic-v1-threshold-gate=\(gate)")
    }
    let saved = try RouteLandmarkAnalyzer.analyze(jpeg: a, width: firstImage.width, height: firstImage.height, includeText: false)
    XCTAssertEqual(try RouteLandmarkAnalyzer.distance(saved.feature, saved.feature), 0, accuracy: 0.001)
    var envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: saved.feature) as? [String: Any])
    envelope["visionRevision"] = 999
    let incompatible = try JSONSerialization.data(withJSONObject: envelope)
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.distance(saved.feature, incompatible))
  }

  // Synthetic planar-card yaw/pitch and controlled image edits, NOT a real
  // corridor, camera calibration, or physical navigation acceptance. Run the
  // actual revision-1 production Vision analyzer and report distances without
  // changing the Dart 8.0/2.0 match gate or any camera/pose validity rule.
  @MainActor func testG76FeaturePrintSyntheticAngleAndAppearanceMatrix() throws {
    let w: CGFloat = 320, h: CGFloat = 240
    let extent = CGRect(x: 0, y: 0, width: w, height: h)
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let renderer = UIGraphicsImageRenderer(size: extent.size, format: format)
    let ci = CIContext(options: [.useSoftwareRenderer: true])
    func scene(_ floor: String, distinct: Bool = false) -> UIImage {
      renderer.image { r in
        let c = r.cgContext
        UIColor(white: 0.82, alpha: 1).setFill(); r.fill(extent)
        func polygon(_ points: [CGPoint], _ color: UIColor) {
          c.beginPath(); c.addLines(between: points); c.closePath()
          c.setFillColor(color.cgColor); c.fillPath()
        }
        let vx: CGFloat = distinct ? 208 : 158
        polygon([CGPoint(x:0,y:0),CGPoint(x:vx,y:92),CGPoint(x:vx,y:154),CGPoint(x:0,y:240)], UIColor(red:0.70,green:0.75,blue:0.81,alpha:1))
        polygon([CGPoint(x:320,y:0),CGPoint(x:vx,y:92),CGPoint(x:vx,y:154),CGPoint(x:320,y:240)], UIColor(red:0.86,green:0.81,blue:0.70,alpha:1))
        polygon([CGPoint(x:0,y:240),CGPoint(x:vx,y:154),CGPoint(x:320,y:240)], UIColor(white:0.37,alpha:1))
        UIColor(white:0.26,alpha:1).setFill()
        r.fill(CGRect(x:distinct ? 232 : 34,y:30,width:18,height:164))
        r.fill(CGRect(x:distinct ? 12 : 271,y:21,width:16,height:187))
        UIColor(red:0.1,green:0.26,blue:0.47,alpha:1).setFill()
        r.fill(CGRect(x:96,y:20,width:128,height:45))
        let bold = UIFont.boldSystemFont(ofSize:17)
        let light: [NSAttributedString.Key: Any] = [.font: bold, .foregroundColor: UIColor.white]
        ("SYNTH \(floor)" as NSString).draw(at:CGPoint(x:102,y:32),withAttributes:light)
        UIColor(red:0.83,green:0.36,blue:0.20,alpha:1).setFill()
        r.fill(CGRect(x:228,y:74,width:62,height:31))
        ("SHOP" as NSString).draw(at:CGPoint(x:233,y:81),withAttributes:[.font:UIFont.boldSystemFont(ofSize:12),.foregroundColor:UIColor.white])
        UIColor(white:0.95,alpha:1).setFill()
        for i in 0..<5 { r.fill(CGRect(x:92+CGFloat(i)*20,y:184,width:9,height:22)) }
      }
    }
    func core(_ image: UIImage) throws -> CIImage {
      CIImage(cgImage: try XCTUnwrap(image.cgImage))
    }
    func fromCI(_ image: CIImage) throws -> UIImage {
      let background = CIImage(color: CIColor(red:0.45,green:0.45,blue:0.45)).cropped(to: extent)
      let framed = image.composited(over: background).cropped(to: extent)
      return UIImage(cgImage: try XCTUnwrap(ci.createCGImage(framed,from: extent)))
    }
    func projected(_ image: UIImage, yaw: Double = 0, pitch: Double = 0) throws -> UIImage {
      // Pinhole projection of the planar synthetic source; angle labels refer
      // only to this generated transform, not an empirical camera tolerance.
      let a = yaw * .pi / 180, b = pitch * .pi / 180, f: Double = 320
      func point(_ x: Double,_ y: Double) -> CIVector {
        let xx = x * cos(a), z1 = -x * sin(a)
        let yy = y * cos(b) - z1 * sin(b), zz = y * sin(b) + z1 * cos(b)
        let k = f / (f + zz)
        return CIVector(x: CGFloat(160 + xx*k), y: CGFloat(120 + yy*k))
      }
      let input = try core(image)
      let transformed = input.applyingFilter("CIPerspectiveTransform", parameters:[
        "inputTopLeft": point(-160,120),"inputTopRight":point(160,120),
        "inputBottomLeft":point(-160,-120),"inputBottomRight":point(160,-120)])
      return try fromCI(transformed)
    }
    func covered(_ image: UIImage, fraction: CGFloat) -> UIImage {
      renderer.image { r in
        image.draw(in:extent)
        UIColor(white:0.28,alpha:1).setFill()
        r.fill(CGRect(x:w*(1-fraction)/2,y:0,width:w*fraction,height:h))
      }
    }
    func bright(_ image: UIImage,_ amount: CGFloat) throws -> UIImage {
      try fromCI(core(image).applyingFilter("CIColorControls",parameters:["inputBrightness":amount]))
    }
    func cropped(_ image:UIImage, left:CGFloat, top:CGFloat, scale:CGFloat) throws -> UIImage {
      let rect = CGRect(x:left,y:top,width:w*scale,height:h*scale).integral
      let crop = try XCTUnwrap(image.cgImage?.cropping(to:rect))
      return renderer.image { _ in UIImage(cgImage:crop).draw(in:extent) }
    }
    func feature(_ image: UIImage) throws -> Data {
      let jpeg = try XCTUnwrap(image.jpegData(compressionQuality:0.9))
      let result = try RouteLandmarkAnalyzer.analyze(jpeg:jpeg,width:Int(w),height:Int(h),includeText:false)
      return result.feature
    }
    let original = scene("GF"), sameBrandOtherFloor = scene("L9"), otherPillar = scene("GF",distinct:true)
    let expected = try feature(original), otherFloor = try feature(sameBrandOtherFloor), otherPosition = try feature(otherPillar)
    XCTAssertEqual(try RouteLandmarkAnalyzer.distance(expected,expected),0,accuracy:0.001)
    var queries: [(String,UIImage,String)] = [("normal",original,"expected")]
    for a in [-25,-15,-10,-5,5,10,15,25] { queries.append(("yaw_\(a)",try projected(original,yaw:Double(a)),"expected")) }
    for a in [-15,-10,-5,5,10,15] { queries.append(("pitch_\(a)",try projected(original,pitch:Double(a)),"expected")) }
    for p in [10,25,40] { queries.append(("occlusion_\(p)percent",covered(original,fraction:CGFloat(p)/100),"expected")) }
    queries.append(("low_light",try bright(original,-0.22),"expected"))
    queries.append(("high_light",try bright(original,0.18),"expected"))
    queries.append(("crop_center",try cropped(original,left:32,top:24,scale:0.8),"expected"))
    queries.append(("crop_side",try cropped(original,left:50,top:0,scale:0.8),"expected"))
    queries.append(("same_brand_other_floor",sameBrandOtherFloor,"otherFloor"))
    queries.append(("similar_other_pillar",otherPillar,"otherPosition"))
    var summary: [String:Int] = [:]
    for (name,image,truth) in queries {
      let q = try feature(image)
      let values = [
        ("expected",try RouteLandmarkAnalyzer.distance(q,expected)),
        ("otherFloor",try RouteLandmarkAnalyzer.distance(q,otherFloor)),
        ("otherPosition",try RouteLandmarkAnalyzer.distance(q,otherPosition)),
      ].sorted { $0.1 < $1.1 }
      XCTAssertTrue(values.allSatisfy { $0.1.isFinite && $0.1 >= 0 },name)
      let nearest = values[0].0, d = values[0].1, gap = values[1].1-d
      let result = d > 8 ? "noMatch" : gap < 2 ? "ambiguous" : nearest == truth ? "uniqueCorrectCandidate" : "uniqueWrongCandidate"
      // No pass quota: measured failed/ambiguous/wrong image matches remain
      // logged; actual route/layer/facing and independent-frame checks are
      // exercised by the separate Flutter safety tests, never by this probe.
      summary[result,default:0] += 1
      print("G76_VISION_MATRIX \(name) truth=\(truth) ranked=\(values) gap=\(gap) rawOnly=\(result)")
      if ["normal","yaw_25","pitch_-15","occlusion_40percent","same_brand_other_floor","similar_other_pillar"].contains(name), let data = image.pngData() {
        let attachment = XCTAttachment(data:data,uniformTypeIdentifier:"public.png")
        attachment.name = "G76_SYNTH_\(name)"; attachment.lifetime = .keepAlways; add(attachment)
      }
    }
    XCTAssertEqual(queries.count,24)
    XCTAssertEqual(summary.values.reduce(0,+),queries.count)
    print("G76_VISION_MATRIX_SUMMARY \(summary) total=\(queries.count) physicalAccuracy=unverified")
  }

  func testMapKitWalkingRequestsOnlyEnableAlternativesWhenRequested() {
    let origin = CLLocationCoordinate2D(latitude: 22.3, longitude: 114.2)
    let end = CLLocationCoordinate2D(latitude: 22.31, longitude: 114.21)
    let single = NavigationPlugin.walkingRequest(origin: origin, end: end, alternatives: false)
    let comparison = NavigationPlugin.walkingRequest(origin: origin, end: end, alternatives: true)
    XCTAssertEqual(single.transportType, .walking)
    XCTAssertEqual(comparison.transportType, .walking)
    XCTAssertFalse(single.requestsAlternateRoutes)
    XCTAssertTrue(comparison.requestsAlternateRoutes)
    XCTAssertEqual(comparison.source?.placemark.coordinate.latitude, origin.latitude)
    XCTAssertEqual(comparison.destination?.placemark.coordinate.longitude, end.longitude)
  }

  func testDetailedDiagnosticStatsSampleWithoutChangingDecoder() {
    let selected = (1...10000).filter { IOSYoloDecoder.shouldSampleStats(completed: Int64($0)) }
    XCTAssertEqual(selected.count, 101)
    XCTAssertEqual(selected.first, 1)
    XCTAssertEqual(selected.last, 10000)
  }

  func testViewChangeIsNotCameraShake() {
    XCTAssertEqual(CameraViewHealth.eventIssue(health: "clear", turned: true), "viewChanged")
    XCTAssertEqual(CameraViewHealth.eventIssue(health: "shake", turned: true), "shake")
    XCTAssertEqual(CameraViewHealth.eventIssue(health: "lowLight", turned: true), "lowLight")
    XCTAssertEqual(CameraViewHealth.eventIssue(health: nil, turned: true), "unavailable")
  }

  func testPortraitCameraViewHealthConservativeSignals() {
    let textured = (0..<64).map { $0.isMultiple(of: 2) ? 85 : 180 }
    let upright = CMAcceleration(x: 0, y: -1, z: 0)
    XCTAssertEqual(CameraViewHealth.classify(luma: textured, gravity: upright, rate: 0.2), "clear")
    XCTAssertEqual(CameraViewHealth.classify(luma: textured, gravity: upright, rate: 2.0), "shake")
    XCTAssertEqual(CameraViewHealth.classify(luma: textured, gravity: CMAcceleration(x: 1, y: 0, z: 0), rate: 0), "deviation")
    XCTAssertEqual(CameraViewHealth.classify(luma: [Int](repeating: 16, count: 64), gravity: upright, rate: 0), "lowLight")
    XCTAssertEqual(CameraViewHealth.classify(luma: [Int](repeating: 80, count: 64), gravity: upright, rate: 0), "lowDetail")
    XCTAssertEqual(CameraViewHealth.classify(luma: textured, gravity: nil, rate: nil), "unavailable")
  }

  func testMenuPriceCropUsesGeometryAcrossDishNames() {
    let dish = CGRect(x: 0.12, y: 0.17, width: 0.30, height: 0.04)
    let bareAmount = MenuOCRLine(text: "53", box: CGRect(x: 0.72, y: 0.38, width: 0.07, height: 0.03),
                                 confidence: 0.9)
    let variants = ["三文治", "沙律", "牛腩鍋", "House Blend"].map { name in
      MenuOCR.priceRegions([MenuOCRLine(text: name, box: dish, confidence: 0.9), bareAmount])
    }
    XCTAssertTrue(variants.dropFirst().allSatisfy { $0 == variants[0] })
    XCTAssertEqual(variants.first?.count, 2)
    XCTAssertEqual(variants.first?.first?.minX ?? 0, 0.64, accuracy: 0.001)
    let rightDish = MenuOCRLine(text: "咖啡", box: CGRect(x: 0.68, y: 0.17, width: 0.08, height: 0.04),
                                confidence: 0.9)
    let rightAmount = MenuOCRLine(text: "＄３１", box: CGRect(x: 0.82, y: 0.18, width: 0.07, height: 0.025),
                                  confidence: 0.9)
    let leftCrop = MenuOCR.priceRegions([
      MenuOCRLine(text: "沙律", box: dish, confidence: 0.9), rightDish, rightAmount,
    ])
    XCTAssertEqual(leftCrop.count, 2)
    XCTAssertEqual(leftCrop.last?.minX ?? 0, 0.12, accuracy: 0.001)
  }

  func testOutdoorFacingRequiresFreshStableUprightRearCamera() {
    var window = OutdoorHeadingWindow()
    func sample(_ t: Double, _ degrees: Double, calibrated: Bool = true, moving: Bool = false,
                age: Double = 0, upright: Bool = true) -> Double? {
      let a = degrees * .pi / 180
      // Device axes in north, west, up coordinates. The back camera looks along -Z.
      let matrix = CMRotationMatrix(m11: -sin(a), m12: -cos(a), m13: 0,
                                    m21: 0, m22: 0, m23: 1,
                                    m31: -cos(a), m32: sin(a), m33: 0)
      return window.add(matrix: matrix, gravity: CMAcceleration(x: 0, y: upright ? -1 : 0, z: 0),
                        calibrated: calibrated, still: !moving, time: t, now: t + age)
    }
    for i in 0...5 { XCTAssertNil(sample(Double(i) / 10, 359)) }
    XCTAssertEqual(sample(0.7, 1) ?? -1, 1, accuracy: 0.001)
    XCTAssertNil(sample(0.8, 90))
    for i in 9...16 { _ = sample(Double(i) / 10, 90) }
    XCTAssertEqual(sample(1.7, 90) ?? -1, 90, accuracy: 0.001)
    XCTAssertNil(sample(1.8, 90, calibrated: false))
    XCTAssertNil(sample(1.9, 90))
    for i in 20...30 { XCTAssertNil(sample(Double(i) / 10, 90, moving: true)) }
    for i in 31...40 { XCTAssertNil(sample(Double(i) / 10, 90, age: 1)) }
    for i in 41...50 { XCTAssertNil(sample(Double(i) / 10, 90, upright: false)) }
    XCTAssertNil(sample(5.1, 270))
    for i in 52...59 { _ = sample(Double(i) / 10, 270) }
    XCTAssertEqual(sample(6, 270) ?? -1, 270, accuracy: 0.001)
  }

  func testOutdoorFacingWithoutRecordedLocationSessionIsUnavailable() {
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(),
                                  locationManager: NavigationTestLocationManager())
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "checkStartHeading", arguments: nil)) {
      replies += 1
      XCTAssertNil($0)
    }
    XCTAssertEqual(replies, 1)
  }

  func testMallStillnessRequiresContinuousFreshDataAtCameraExposure() {
    var window = MallStillnessWindow()
    func sample(_ time: Double, acceleration: Double = 0, rotation: Double = 0) {
      window.add(time: time, accelerationSquared: acceleration, rotationSquared: rotation)
    }
    for i in 0...15 { sample(Double(i) / 10) }
    XCTAssertNil(window.stationarySample(at: 1.4))
    XCTAssertEqual(window.stationarySample(at: 1.54), 1.5)
    XCTAssertNil(window.stationarySample(at: 1.9))
    sample(1.6, rotation: 0.5)
    XCTAssertEqual(window.stationarySample(at: 1.55), 1.5)
    XCTAssertNil(window.stationarySample(at: 1.6))
    for i in 17...33 { sample(Double(i) / 10) }
    XCTAssertEqual(window.stationarySample(at: 3.3), 3.3)
    sample(4)
    XCTAssertNil(window.stationarySample(at: 4))
    for i in 41...56 { sample(Double(i) / 10) }
    sample(5.7, acceleration: 0.1)
    sample(5.6)
    XCTAssertNil(window.stationarySample(at: 5.7))
  }

  func testSceneControlAndJpegStayResponsiveWhileRecognitionIsBlocked() throws {
    let entered = expectation(description: "recognition blocked"), unblock = DispatchSemaphore(value: 0)
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(), cameraAuthorizationStatus: { .authorized },
      cameraCoordinator: CameraCoordinator(), captureStart: { true }, captureStop: {}, motionAvailability: { false },
      recognitionWork: { _ in entered.fulfill(); _ = unblock.wait(timeout: .now() + 10) })
    defer { unblock.signal() }
    let started = expectation(description: "camera owned")
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) { _ in started.fulfill() }
    wait(for: [started], timeout: 3)
    let pixels = try routePixels()
    plugin.enqueueCameraFrame(pixels)
    wait(for: [entered], timeout: 3)
    let enabled = expectation(description: "control ack bypasses blocked model")
    plugin.handle(FlutterMethodCall(methodName: "setSceneObservation", arguments: ["enabled": true])) { value in
      XCTAssertEqual((value as? [String: Any])?["enabled"] as? Bool, true); enabled.fulfill()
    }
    wait(for: [enabled], timeout: 1)
    let jpeg = expectation(description: "photo bypasses blocked model")
    plugin.handle(FlutterMethodCall(methodName: "captureSceneFrame", arguments: nil)) { value in
      XCTAssertNotNil(value as? FlutterStandardTypedData); jpeg.fulfill()
    }
    plugin.enqueueCameraFrame(pixels)
    wait(for: [jpeg], timeout: 2)
    unblock.signal()
    let released = expectation(description: "stop drains both queues")
    plugin.release { _ in released.fulfill() }
    wait(for: [released], timeout: 3)
  }

  func testLiveScenePreparationAcknowledgementMatchesOwnedCameraAndRelease() {
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(), cameraAuthorizationStatus: { .authorized },
      cameraCoordinator: CameraCoordinator(), captureStart: { true }, captureStop: {})
    let started = expectation(description: "vision owns camera")
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) { value in
      XCTAssertEqual((value as? [String: Any])?["started"] as? Bool, true); started.fulfill()
    }
    wait(for: [started], timeout: 5)
    let enabled = expectation(description: "scene enabled and acknowledged")
    plugin.handle(FlutterMethodCall(methodName: "setSceneObservation", arguments: ["enabled": true])) { value in
      XCTAssertEqual((value as? [String: Any])?["enabled"] as? Bool, true)
      XCTAssertNotNil((value as? [String: Any])?["epoch"] as? Int)
      plugin.handle(FlutterMethodCall(methodName: "status", arguments: nil)) { state in
        XCTAssertEqual((state as? [String: Any])?["sceneObservationEnabled"] as? Bool, true)
        enabled.fulfill()
      }
    }
    wait(for: [enabled], timeout: 5)
    let released = expectation(description: "release clears scene state")
    plugin.release { _ in
      plugin.handle(FlutterMethodCall(methodName: "status", arguments: nil)) { state in
        XCTAssertEqual((state as? [String: Any])?["sceneObservationEnabled"] as? Bool, false)
        released.fulfill()
      }
    }
    wait(for: [released], timeout: 5)
  }

  func testLiveSceneCannotEnableMotionWithoutOwningTheCamera() {
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: CameraCoordinator())
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "setSceneObservation", arguments: ["enabled": true])) { value in
      replies += 1
      XCTAssertEqual((value as? FlutterError)?.code, "not_running")
    }
    XCTAssertEqual(replies, 1)
  }

  func testLiveSceneJpegIsUprightBoundedAndHasNoLocationMetadata() throws {
    let pixels = try routePixels(width: 1280, height: 720)
    let jpeg = try XCTUnwrap(IOSSceneSignal.jpeg(pixels, context: CIContext(options: [.useSoftwareRenderer: true])))
    XCTAssertLessThanOrEqual(jpeg.count, 524288)
    let source = try XCTUnwrap(CGImageSourceCreateWithData(jpeg as CFData, nil))
    let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 512)
    XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 288)
    XCTAssertNil(properties[kCGImagePropertyGPSDictionary])
  }

  func testLiveSceneGridComesFromUncroppedLumaAndRejectsUnsupportedBuffers() throws {
    var value: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(nil, 32, 16,
      kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &value), kCVReturnSuccess)
    let buffer = try XCTUnwrap(value)
    CVPixelBufferLockBaseAddress(buffer, [])
    let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    for y in 0..<16 { for x in 0..<32 { bytes[y*stride+x] = UInt8(y*4+x*2) } }
    CVPixelBufferUnlockBaseAddress(buffer, [])
    let grid = try XCTUnwrap(IOSSceneSignal.luminance(buffer))
    XCTAssertEqual(grid.count, 64)
    XCTAssertEqual(grid.first, 6)
    XCTAssertEqual(grid.last, 118)
    XCTAssertNil(IOSSceneSignal.luminance(try routePixels()))
  }

  func testRoutePreviewBindsOnlyRunningSessionAndDetachesBeforeStop() {
    let driver = RouteTestDriver()
    driver.previewSession = AVCaptureSession()
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(), coordinator: CameraCoordinator(), driver: driver,
      authorization: { .authorized }, isActive: { true })
    let preview = RouteCameraPreviewView(frame: .zero)
    plugin.attach(preview)
    XCTAssertNil(preview.captureLayer.session)
    let started = expectation(description: "start binds preview")
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs())) { _ in started.fulfill() }
    wait(for: [started], timeout: 5)
    XCTAssertTrue(preview.captureLayer.session === driver.previewSession)
    let stopped = expectation(description: "stop detaches preview")
    plugin.handle(FlutterMethodCall(methodName: "stop", arguments: routeArgs())) { _ in stopped.fulfill() }
    XCTAssertNil(preview.captureLayer.session)
    wait(for: [stopped], timeout: 5)
  }
  func testLandmarkRejectsInvalidFeatureRevisionAndCancelledImage() throws {
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.distance(Data([1]), Data([1]), feature: "other"))
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.distance(Data([1]), Data([1])))
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.analyze(jpeg: Data([1]), width: 1, height: 1, cancelled: { true }))
  }
  func testLandmarkFeatureArchiveSelfDistanceAndRuntimeOCRProfile() throws {
    let jpeg = RouteLandmarkProbe.fixtureJPEG()
    let analysis = try RouteLandmarkAnalyzer.analyze(jpeg: jpeg, width: 320, height: 240)
    XCTAssertFalse(analysis.feature.isEmpty)
    XCTAssertLessThanOrEqual(analysis.feature.count, 65536)
    XCTAssertEqual(try RouteLandmarkAnalyzer.distance(analysis.feature, analysis.feature), 0, accuracy: 0.001)
    var incompatible = try XCTUnwrap(JSONSerialization.jsonObject(with:analysis.feature) as? [String:Any])
    incompatible["preprocessRevision"] = "different-crop"
    XCTAssertThrowsError(try RouteLandmarkAnalyzer.distance(analysis.feature, JSONSerialization.data(withJSONObject:incompatible)))
    XCTAssertTrue(analysis.ocr.manualFloorConfirmationRequired)
    XCTAssertTrue([2, 3].contains(analysis.ocr.revision))
  }


  func testRouteStorageAppliesPolicyWithoutChangingExistingV1Bytes() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    let original = Data([7, 8, 9])
    try original.write(to: base.appendingPathComponent("catalog.enc"))
    let storage = RouteProtectedFiles(root: base); try storage.prepare()
    XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("catalog.enc")), original)
    XCTAssertEqual(try storage.inspect()["allExcludedFromBackup"] as? Bool, true)
  }

  func testMallDraftStorageScopeUsesSameProtectionAndLeavesMallCatalogUntouched() throws {
    let support = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: support) }
    let plugin = RouteStoragePlugin(support: support)
    func call(_ method: String, _ args: [String: Any]) -> Any? {
      let done = expectation(description: method)
      var response: Any?
      plugin.handle(FlutterMethodCall(methodName: method, arguments: args)) {
        response = $0; done.fulfill()
      }
      wait(for: [done], timeout: 5)
      return response
    }
    let mall = try XCTUnwrap(call("prepare", ["scope": "mall"]) as? String)
    let draft = try XCTUnwrap(call("prepare", ["scope": "mallDraft"]) as? String)
    XCTAssertNotEqual(mall, draft)
    XCTAssertTrue(draft.hasSuffix("/mall_drafts_v1"))
    let temp = String(repeating: "a", count: 32) + ".tmp"
    for (scope, bytes) in [("mall", Data([1,2,3])), ("mallDraft", Data([4,5,6]))] {
      XCTAssertNil(call("write", ["scope": scope, "path": temp, "bytes": FlutterStandardTypedData(bytes: bytes)]))
      XCTAssertNil(call("move", ["scope": scope, "from": temp, "to": "catalog.enc"]))
    }
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: mall).appendingPathComponent("catalog.enc")), Data([1,2,3]))
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: draft).appendingPathComponent("catalog.enc")), Data([4,5,6]))
    let info = try XCTUnwrap(call("inspect", ["scope":"mallDraft"]) as? [String:Any])
    XCTAssertEqual(info["allExcludedFromBackup"] as? Bool,true)
    XCTAssertTrue(call("write", ["scope":"mallDraft","path":"../mall_routes_v1/catalog.enc","bytes":FlutterStandardTypedData(bytes:Data([9]))]) is FlutterError)
    XCTAssertTrue(call("prepare", ["scope":"arbitrary"]) is FlutterError)
    XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: mall).appendingPathComponent("catalog.enc")), Data([1,2,3]))
  }

  func testRouteStorageRejectsTraversalAndImmutableOverwrite() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let files = RouteProtectedFiles(root: base); try files.prepare()
    for path in ["../outside", "/tmp/outside", "catalog.enc", "a/../../outside", String(repeating: "a", count: 64) + "/../x.tmp"] {
      XCTAssertThrowsError(try files.write(path: path, data: Data([1])))
    }
    let temp = String(repeating: "b", count: 32) + ".tmp"
    try files.write(path: temp, data: Data([1]))
    XCTAssertThrowsError(try files.write(path: temp, data: Data([2])))
    try files.move(from: temp, to: "catalog.enc")
    XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent("catalog.enc")), Data([1]))
  }

  func testRouteStorageRejectsSymlinkDirectoriesAndOversizedWrites() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let outside = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base); try? FileManager.default.removeItem(at: outside) }
    let files = RouteProtectedFiles(root: base); try files.prepare()
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let folder = String(repeating: "c", count: 64)
    try FileManager.default.createSymbolicLink(at: base.appendingPathComponent(folder), withDestinationURL: outside)
    XCTAssertThrowsError(try files.write(path: folder + "/" + String(repeating: "d", count: 32) + ".enc.tmp", data: Data([1])))
    XCTAssertThrowsError(try files.prepare())
    XCTAssertThrowsError(try files.write(path: String(repeating: "d", count: 32) + ".tmp", data: Data(count: 2 * 1024 * 1024 + 1)))
    XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
  }

  func testRouteStorageProtectsTemporaryAndRenamedEncryptedFiles() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = RouteProtectedFiles(root: base)
    try storage.prepare()
    try storage.write(path: String(repeating: "a", count: 32) + ".tmp", data: Data([1, 2, 3]))
    try storage.move(from: String(repeating: "a", count: 32) + ".tmp", to: "catalog.enc")
    let audit = try storage.inspect()
    #if targetEnvironment(simulator)
    // Simulator has no Data Protection class metadata. Do not report a real
    // protection pass; the device probe must verify the hardware separately.
    XCTAssertEqual(audit["protectionClasses"] as? [String], ["unavailable"])
    XCTAssertEqual(audit["allProtected"] as? Bool, false)
    #else
    XCTAssertEqual(audit["allProtected"] as? Bool, true, "\(audit)")
    #endif
    XCTAssertEqual(audit["allExcludedFromBackup"] as? Bool, true)
    XCTAssertEqual(audit["files"] as? Int, 2) // lock and catalog
  }

  func testRouteStorageReusesDirectoryForAnotherVersion() throws {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: base) }
    let storage = RouteProtectedFiles(root: base)
    try storage.prepare()
    let folder = String(repeating: "a", count: 64)
    let first = folder + "/" + String(repeating: "b", count: 32) + ".enc"
    try storage.mkdir(folder)
    try storage.write(path: first + ".tmp", data: Data([1]))
    try storage.move(from: first + ".tmp", to: first)

    try storage.mkdir(folder)
    let second = folder + "/" + String(repeating: "c", count: 32) + ".enc"
    let version = Data(count: 8 * 1024 * 1024)
    XCTAssertThrowsError(try storage.write(path: second + ".tmp", data: version))
    XCTAssertThrowsError(try storage.write(
      path: String(repeating: "d", count: 32) + ".tmp", data: version, routeVersion: true))
    XCTAssertThrowsError(try storage.write(
      path: second + ".tmp", data: version + Data([1]), routeVersion: true))
    try storage.write(path: second + ".tmp", data: version, routeVersion: true)
    try storage.move(from: second + ".tmp", to: second)
    XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(first)), Data([1]))
    XCTAssertEqual(try Data(contentsOf: base.appendingPathComponent(second)), version)
  }



  func testRouteOldEventSubscriberCannotStopNewCameraSession() {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    _ = plugin.onListen(withArguments: ["subscriber": "old"], eventSink: { _ in })
    startRoute(plugin); stopRoute(plugin)
    _ = plugin.onListen(withArguments: ["subscriber": "new"], eventSink: { _ in })
    startRoute(plugin, generation: 2)
    _ = plugin.onCancel(withArguments: ["subscriber": "old"])
    XCTAssertEqual(routeQuery(plugin, method: "status", generation: 2)["status"] as? String, "running")
    stopRoute(plugin, generation: 2)
  }

  func testCameraApplicationLifecycleBlocksLateStartsAndDoesNotAutoResume() {
    let coordinator = CameraCoordinator(), center = NotificationCenter()
    let lifecycle = CameraApplicationLifecycle(coordinator: coordinator, center: center, initiallyActive: true)
    var permissions = 0, starts = 0
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(),
      cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { _ in permissions += 1 }, cameraCoordinator: coordinator,
      captureStart: { starts += 1; return true }, captureStop: {})
    center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) {
      replies += 1
      XCTAssertEqual(($0 as? [String: Any])?["started"] as? Bool, false)
    }
    XCTAssertTrue(coordinator.isBackgrounded)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(permissions, 0)
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    XCTAssertFalse(coordinator.isBackgrounded)
    XCTAssertEqual(starts, 0)
    XCTAssertEqual(permissions, 0)
    withExtendedLifetime(lifecycle) {}
  }

  private func routeArgs(generation: Int = 1, request: String = "request") -> [String: Any] {
    ["requestId": request, "session": "route-session", "generation": generation,
      "routeId": "local-route", "routeVersion": 3]
  }

  func testRouteStartingEventReentryPreservesNewerGeneration() {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    let newest = expectation(description: "newer start survives synchronous event reentry")
    var reentered = false
    _ = plugin.onListen(withArguments: nil) { value in
      guard let event = value as? [String: Any], event["status"] as? String == "starting",
        event["generation"] as? Int == 1, !reentered else { return }
      reentered = true
      plugin.handle(FlutterMethodCall(methodName: "start", arguments: self.routeArgs(generation: 2))) {
        XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "running")
        newest.fulfill()
      }
    }
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs())) {
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "paused")
    }
    wait(for: [newest], timeout: 5)
    XCTAssertEqual(routeQuery(plugin, method: "status", generation: 2)["status"] as? String, "running")
    stopRoute(plugin, generation: 2)
    _ = plugin.onListen(withArguments: nil, eventSink: { _ in })
  }

  func testRouteStopCaptureReplyReentryCannotCancelNewStart() throws {
    let driver = RouteTestDriver()
    let entered = expectation(description: "encoder entered"), unblock = DispatchSemaphore(value: 0)
    let plugin = routePlugin(driver, encoder: { _ in
      entered.fulfill(); _ = unblock.wait(timeout: .now() + 5)
      return RouteEncodedKeyframe(data: Data([1]), width: 4, height: 8)
    })
    startRoute(plugin)
    let time = CMTime(seconds: 99.9, preferredTimescale: 1000)
    driver.frames[0](try routePixels(), time, time)
    let newest = expectation(description: "capture cancellation callback restarts next generation")
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs())) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "cancelled")
      plugin.handle(FlutterMethodCall(methodName: "start", arguments: self.routeArgs(generation: 2))) {
        XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "running")
        newest.fulfill()
      }
    }
    wait(for: [entered], timeout: 5)
    let stopped = expectation(description: "old stop reply retains old generation")
    plugin.handle(FlutterMethodCall(methodName: "stop", arguments: routeArgs())) {
      XCTAssertEqual(($0 as? [String: Any])?["generation"] as? Int, 1)
      stopped.fulfill()
    }
    unblock.signal()
    wait(for: [newest, stopped], timeout: 5)
    XCTAssertEqual(routeQuery(plugin, method: "status", generation: 2)["status"] as? String, "running")
    stopRoute(plugin, generation: 2)
  }
  private func routePlugin(_ driver: RouteTestDriver, coordinator: CameraCoordinator = CameraCoordinator(),
    now: @escaping () -> CMTime = { CMTime(seconds: 100, preferredTimescale: 1000) },
    encoder: @escaping (RouteCameraFrame) throws -> RouteEncodedKeyframe = RouteKeyframeEncoder.encode
  ) -> RouteCameraPlugin {
    RouteCameraPlugin(messenger: NavigationTestMessenger(), coordinator: coordinator, driver: driver,
      authorization: { .authorized }, capabilities: { ["camera": true, "arTracking": false, "sceneDepth": false] },
      now: now, encoder: encoder, isActive: { true })
  }
  private func startRoute(_ plugin: RouteCameraPlugin, generation: Int = 1) {
    let running = expectation(description: "route camera started without interpreter or AR")
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs(generation: generation))) {
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "running")
      running.fulfill()
    }
    wait(for: [running], timeout: 5)
  }
  private func stopRoute(_ plugin: RouteCameraPlugin, generation: Int = 1) {
    let stopped = expectation(description: "route driver and image queue drained")
    plugin.handle(FlutterMethodCall(methodName: "stop", arguments: routeArgs(generation: generation))) {
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "stopped")
      stopped.fulfill()
    }
    wait(for: [stopped], timeout: 5)
  }
  private func routeQuery(_ plugin: RouteCameraPlugin, method: String = "latestObservation",
    generation: Int = 1, request: String = "query") -> [String: Any] {
    var value: [String: Any] = [:]
    plugin.handle(FlutterMethodCall(methodName: method,
      arguments: routeArgs(generation: generation, request: request))) { value = $0 as? [String: Any] ?? [:] }
    return value
  }
  private func routePixels(width: Int = 8, height: Int = 4) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
      [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer), kCVReturnSuccess)
    let pixels = try XCTUnwrap(buffer)
    CVPixelBufferLockBaseAddress(pixels, [])
    if let bytes = CVPixelBufferGetBaseAddress(pixels) {
      memset(bytes, 120, CVPixelBufferGetBytesPerRow(pixels) * height)
    }
    CVPixelBufferUnlockBaseAddress(pixels, [])
    return pixels
  }

  func testWalkingObjectsSkipBacklogWithoutBlockingLandmarkCapture() throws {
    let driver = RouteTestDriver()
    let entered = expectation(description: "one object inference in flight")
    let unblock = DispatchSemaphore(value: 0)
    defer { unblock.signal() }
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(),
      coordinator: CameraCoordinator(), driver: driver, authorization: { .authorized },
      now: { CMTime(seconds: 100, preferredTimescale: 1000) },
      loadObjects: { _, _, _, _ in
        (10, 640, { _, rotation in
          XCTAssertEqual(rotation, 90)
          entered.fulfill()
          _ = unblock.wait(timeout: .now() + 5)
          return ([], 1)
        })
      }, isActive: { true })
    var objectEvents = 0
    _ = plugin.onListen(withArguments: nil) { value in
      if (value as? [String: Any])?["status"] as? String == "objects" { objectEvents += 1 }
    }
    var args = routeArgs()
    args["trackWalking"] = true
    let started = expectation(description: "walking")
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: args)) { reply in
      XCTAssertEqual((reply as? [String: Any])?["status"] as? String, "running")
      started.fulfill()
    }
    wait(for: [started], timeout: 3)
    args["model"] = "mock"; args["classIds"] = [7]; args["threshold"] = 0.3
    args["objectId"] = "first"
    let loaded = expectation(description: "load without another lease")
    plugin.handle(FlutterMethodCall(methodName: "startObjects", arguments: args)) { value in
      XCTAssertEqual((value as? [String: Any])?["loaded"] as? Bool, true)
      loaded.fulfill()
    }
    wait(for: [loaded], timeout: 3)
    let pixels = try routePixels(width: 32, height: 16)
    let time = CMTime(seconds: 99.95, preferredTimescale: 1000)
    driver.frames[0](pixels, time, time)
    wait(for: [entered], timeout: 2)
    for _ in 0..<50 { driver.frames[0](pixels, time, time) }
    let captured = expectation(description: "landmark JPEG while inference blocked")
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs(request: "landmark"))) { value in
      let reply = value as? [String: Any]
      XCTAssertEqual(reply?["status"] as? String, "captured")
      XCTAssertEqual((reply?["header"] as? [String: Any])?["sequence"] as? Int64, 51)
      captured.fulfill()
    }
    wait(for: [captured], timeout: 2)
    plugin.handle(FlutterMethodCall(methodName: "stopObjects", arguments: args)) { _ in }
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(driver.stops, 0)
    XCTAssertEqual(routeQuery(plugin)["status"] as? String, "available")
    unblock.signal()
    let drained = expectation(description: "discard late output")
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { drained.fulfill() }
    wait(for: [drained], timeout: 1)
    XCTAssertEqual(objectEvents, 0)
    stopRoute(plugin)
  }

  func testWalkingObjectEventCarriesFreshMetadataAndNoCameraImage() throws {
    let driver = RouteTestDriver()
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(),
      coordinator: CameraCoordinator(), driver: driver, authorization: { .authorized },
      now: { CMTime(seconds: 100, preferredTimescale: 1000) },
      loadObjects: { _, ids, threshold, _ in
        XCTAssertEqual(ids, [7])
        XCTAssertEqual(threshold, 0.3, accuracy: 0.001)
        return (1, 640, { _, _ in
          ([IOSDetection(id: 7, score: 0.91, cx: 0.2, cy: 0.5, width: 0.1, height: 0.1)], 4.0)
        })
      }, isActive: { true })
    let received = expectation(description: "object metadata returned on route channel")
    _ = plugin.onListen(withArguments: nil) { value in
      guard let event = value as? [String: Any], event["status"] as? String == "objects" else { return }
      XCTAssertEqual(event["session"] as? String, "route-session")
      XCTAssertEqual(event["routeVersion"] as? Int, 3)
      XCTAssertEqual(event["objectId"] as? String, "current")
      XCTAssertEqual(event["sequence"] as? Int64, 2)
      XCTAssertEqual(event["rotationDegrees"] as? Int, 90)
      XCTAssertEqual(event["frameWidth"] as? Int, 32)
      XCTAssertEqual(event["frameHeight"] as? Int, 16)
      XCTAssertNotNil(event["observedAtMs"] as? Int64)
      XCTAssertEqual((event["detections"] as? [[String: Any]])?.first?["id"] as? Int, 7)
      XCTAssertNil(event["jpeg"])
      XCTAssertNil(event["pixels"])
      received.fulfill()
    }
    var args = routeArgs()
    args["trackWalking"] = true
    let started = expectation(description: "route ready")
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: args)) { _ in started.fulfill() }
    wait(for: [started], timeout: 3)
    let pixels = try routePixels(width: 32, height: 16)
    let time = CMTime(seconds: 99.95, preferredTimescale: 1000)
    driver.frames[0](pixels, time, time)
    args["model"] = "mock"; args["classIds"] = [7]; args["threshold"] = 0.3
    args["objectId"] = "current"
    let loaded = expectation(description: "object feed ready")
    plugin.handle(FlutterMethodCall(methodName: "startObjects", arguments: args)) { reply in
      XCTAssertEqual((reply as? [String: Any])?["loaded"] as? Bool, true)
      loaded.fulfill()
    }
    wait(for: [loaded], timeout: 3)
    args["objectId"] = "old"
    plugin.handle(FlutterMethodCall(methodName: "stopObjects", arguments: args)) { _ in }
    driver.frames[0](pixels, time, time)
    wait(for: [received], timeout: 3)
    XCTAssertEqual(driver.starts, 1)
    stopRoute(plugin)
  }

  func testBundledModelProcessesBothSourcesAndKeepsPortraitLeftRight() throws {
    let dir = try XCTUnwrap(Bundle.main.privateFrameworksURL)
      .appendingPathComponent("App.framework/flutter_assets/assets/models")
    let manifest = try XCTUnwrap(JSONSerialization.jsonObject(
      with: Data(contentsOf: dir.appendingPathComponent("yolo26s-pathguide.json"))) as? [String: Any])
    let ids = try XCTUnwrap(manifest["modelClassIds"] as? [Int])
    let path = dir.appendingPathComponent(try XCTUnwrap(manifest["file"] as? String)).path
    let (classes, side, detect) = try RouteObjectTask.load(path: path, ids: ids, threshold: 0.3, tensorContract: IOSObjectModelContract.primary.wire)
    XCTAssertEqual(classes, ids.count)
    XCTAssertEqual(side, manifest["inputSize"] as? Int)
    for full in [true, false] {
      let pixels = try gradientBuffer(width: 8, height: 6, fullRange: full)
      let upright = try IOSFramePreprocessor.prepare(pixelBuffer: pixels, inputSize: 8, rotationDegrees: 90)
      // A sensor gradient increasing from top to bottom decreases from left
      // to right after rotating the rear-camera frame clockwise for portrait.
      let row = 4 * 8 * 3
      XCTAssertGreaterThan(upright.values[row + 3], upright.values[row + 9])
      XCTAssertGreaterThan(upright.values[row + 9], upright.values[row + 18])
      let (boxes, elapsed) = try detect(pixels, 90)
      XCTAssertTrue(elapsed.isFinite && elapsed >= 0)
      XCTAssertTrue(boxes.allSatisfy { ids.contains($0.id) })
    }
  }

  func testRecordingCannotSubscribeToObjectInference() {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    startRoute(plugin)
    var args = routeArgs()
    args["objectId"] = "invalid"; args["model"] = "mock"
    args["threshold"] = 0.3; args["classIds"] = [7]
    plugin.handle(FlutterMethodCall(methodName: "startObjects", arguments: args)) { reply in
      XCTAssertEqual((reply as? [String: Any])?["loaded"] as? Bool, false)
    }
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(driver.stops, 0)
    stopRoute(plugin)
  }

  func testRouteCameraStartsWithoutAROrModelAndCapabilitiesStaySeparate() {
    let driver = RouteTestDriver(), coordinator = CameraCoordinator()
    let plugin = routePlugin(driver, coordinator: coordinator)
    let caps = routeQuery(plugin, method: "capabilities")
    XCTAssertEqual(caps["camera"] as? Bool, true)
    XCTAssertEqual(caps["arTracking"] as? Bool, false)
    XCTAssertEqual(caps["sceneDepth"] as? Bool, false)
    XCTAssertEqual(caps["walkingValidated"] as? Bool, false)
    startRoute(plugin)
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(routeQuery(plugin)["status"] as? String, "no_frame")
    stopRoute(plugin)
    XCTAssertEqual(driver.stops, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testRouteQueuedCancellationNeverRequestsPermissionOrStartsDriver() {
    let coordinator = CameraCoordinator(), driver = RouteTestDriver()
    var acknowledge: ((Bool) -> Void)?
    coordinator.request(owner: .vision, stop: { acknowledge = $0 }) { _ in }
    var permissions = 0, replies = 0
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(), coordinator: coordinator, driver: driver,
      authorization: { .notDetermined }, requestPermission: { _ in permissions += 1 }, isActive: { true })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs())) {
      replies += 1; XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "paused")
    }
    stopRoute(plugin)
    acknowledge?(true)
    XCTAssertEqual(permissions, 0)
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(driver.stops, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testRouteLatePermissionCannotStartAfterStop() {
    let driver = RouteTestDriver()
    var permission: ((Bool) -> Void)?, replies = 0
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(), coordinator: CameraCoordinator(), driver: driver,
      authorization: { .notDetermined }, requestPermission: { permission = $0 }, isActive: { true })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs())) {
      replies += 1; XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "paused")
    }
    XCTAssertNotNil(permission)
    stopRoute(plugin)
    permission?(true)
    let drained = expectation(description: "late route permission callback")
    DispatchQueue.main.async { drained.fulfill() }
    wait(for: [drained], timeout: 5)
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(replies, 1)
  }

  func testRouteDeniedPermissionRepliesOnceAndReleasesLease() {
    let driver = RouteTestDriver(), coordinator = CameraCoordinator()
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(), coordinator: coordinator, driver: driver,
      authorization: { .denied }, isActive: { true })
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: routeArgs())) {
      replies += 1; XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "permission")
    }
    stopRoute(plugin)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMallRecordHealthMailboxOptInAndInvalidatesOldEpoch() throws {
    let mailbox = RouteFrameMailbox()
    let first = RouteCaptureContext(requestID: "first", session: "record", generation: 1,
      routeID: "mall", routeVersion: 1)
    let second = RouteCaptureContext(requestID: "second", session: "record", generation: 2,
      routeID: "mall", routeVersion: 1)
    let pixels = try routePixels(), stamp = CMTime(seconds: 10, preferredTimescale: 1000)
    mailbox.activate(first, monitorHealth: true)
    mailbox.put(pixels, pts: stamp, hostTime: stamp, epoch: first.epoch)
    let monitored = try XCTUnwrap(mailbox.snapshot(epoch: first.epoch))
    // Simulator cannot prove motion/pose; even unavailable is explicit
    // monitored evidence, not fabricated clear health.
    XCTAssertNotNil(monitored.health)
    XCTAssertGreaterThanOrEqual(monitored.viewEpoch, 0)
    mailbox.activate(second)
    mailbox.put(pixels, pts: stamp, hostTime: stamp, epoch: first.epoch)
    XCTAssertNil(mailbox.snapshot(epoch: first.epoch))
    XCTAssertNil(mailbox.snapshot(epoch: second.epoch))
    mailbox.put(pixels, pts: stamp, hostTime: stamp, epoch: second.epoch)
    let manual = try XCTUnwrap(mailbox.snapshot(epoch: second.epoch))
    XCTAssertNil(manual.health)
    XCTAssertLessThan(manual.viewEpoch, 0)
    mailbox.invalidate()
    XCTAssertNil(mailbox.snapshot(epoch: second.epoch))
  }

  func testRouteLatestMailboxBindsMetadataAndNeverEncodesUnrequestedFrames() throws {
    let driver = RouteTestDriver()
    var encodes = 0
    let plugin = routePlugin(driver, encoder: { _ in encodes += 1; throw RouteCameraError.encoding })
    startRoute(plugin)
    let pixels = try routePixels()
    for _ in 0..<50 {
      driver.frames[0](pixels, CMTime(seconds: 500, preferredTimescale: 1000),
        CMTime(seconds: 99.8, preferredTimescale: 1000))
    }
    let value = routeQuery(plugin), header = try XCTUnwrap(value["header"] as? [String: Any])
    XCTAssertEqual(value["status"] as? String, "available")
    XCTAssertNil(value["jpeg"])
    XCTAssertEqual(encodes, 0)
    XCTAssertEqual(header["session"] as? String, "route-session")
    XCTAssertEqual(header["generation"] as? Int, 1)
    XCTAssertEqual(header["routeVersion"] as? Int, 3)
    XCTAssertEqual(header["routeId"] as? String, "local-route")
    XCTAssertEqual(header["sequence"] as? Int64, 50)
    XCTAssertEqual(header["rawTimestampValue"] as? Int64, 500000)
    XCTAssertEqual(header["clockMapping"] as? String, "coremedia-host")
    XCTAssertEqual(try XCTUnwrap(header["ageMs"] as? Double), 200, accuracy: 0.001)
    XCTAssertEqual(header["uprightWidth"] as? Int, 4)
    XCTAssertEqual(header["uprightHeight"] as? Int, 8)
    XCTAssertNotNil(FlutterStandardMethodCodec.sharedInstance().encodeSuccessEnvelope(value))
    stopRoute(plugin)
  }

  func testRouteUnknownFutureAndStaleClocksNeverEncode() throws {
    let driver = RouteTestDriver()
    var encodes = 0
    let plugin = routePlugin(driver, encoder: { _ in encodes += 1; throw RouteCameraError.encoding })
    startRoute(plugin)
    let pixels = try routePixels(), pts = CMTime(seconds: 500, preferredTimescale: 1000)
    let cases: [(CMTime?, String)] = [(nil, "unknown_clock"), (.invalid, "unknown_clock"),
      (CMTime(seconds: 101, preferredTimescale: 1000), "future_frame"),
      (CMTime(seconds: 98, preferredTimescale: 1000), "stale_frame")]
    for (host, status) in cases {
      driver.frames[0](pixels, pts, host)
      XCTAssertEqual(routeQuery(plugin, method: "captureKeyframe")["status"] as? String, status)
    }
    XCTAssertEqual(encodes, 0)
    stopRoute(plugin)
  }

  func testRouteKeyframeJPEGIsUprightBoundedAndHashBindsActualBytes() throws {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    startRoute(plugin)
    driver.frames[0](try routePixels(width: 1600, height: 800),
      CMTime(seconds: 500, preferredTimescale: 1000), CMTime(seconds: 99.9, preferredTimescale: 1000))
    let captured = expectation(description: "explicit bounded JPEG")
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs(request: "jpeg"))) { value in
      guard let value = value as? [String: Any], let data = (value["jpeg"] as? FlutterStandardTypedData)?.data else {
        XCTFail("missing JPEG: \(String(describing: value))"); captured.fulfill(); return
      }
      XCTAssertEqual(value["status"] as? String, "captured")
      XCTAssertEqual(value["orientation"] as? String, "up")
      XCTAssertEqual(value["width"] as? Int, 640)
      XCTAssertEqual(value["height"] as? Int, 1280)
      XCTAssertLessThanOrEqual(data.count, RouteKeyframeEncoder.maxBytes)
      XCTAssertEqual(value["sha256"] as? String, SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
      let source = CGImageSourceCreateWithData(data as CFData, nil)
      XCTAssertNotNil(source)
      if let source, let image = CGImageSourceCreateImageAtIndex(source, 0, nil) {
        XCTAssertEqual(image.width, 640); XCTAssertEqual(image.height, 1280)
      } else { XCTFail("invalid JPEG") }
      captured.fulfill()
    }
    wait(for: [captured], timeout: 5)
    stopRoute(plugin)
  }

  func testRouteCancelledEncoderStaysBoundedAndHandoffWaitsForDrain() throws {
    let coordinator = CameraCoordinator(), driver = RouteTestDriver()
    let entered = expectation(description: "JPEG worker entered"), unblock = DispatchSemaphore(value: 0)
    let plugin = routePlugin(driver, coordinator: coordinator, encoder: { _ in
      entered.fulfill(); _ = unblock.wait(timeout: .now() + 5)
      return RouteEncodedKeyframe(data: Data([1,2,3]), width: 4, height: 8)
    })
    startRoute(plugin)
    driver.frames[0](try routePixels(), CMTime(value: 1, timescale: 1), CMTime(seconds: 99.9, preferredTimescale: 1000))
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs(request: "pending"))) {
      replies += 1; XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "cancelled")
    }
    wait(for: [entered], timeout: 5)
    XCTAssertEqual(routeQuery(plugin, method: "captureKeyframe")["status"] as? String, "busy")
    _ = routeQuery(plugin, method: "cancelKeyframe", request: "other")
    XCTAssertEqual(replies, 0)
    _ = routeQuery(plugin, method: "cancelKeyframe", request: "pending")
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(routeQuery(plugin, method: "captureKeyframe")["status"] as? String, "busy")
    let granted = expectation(description: "next camera after JPEG drain")
    var grants = 0
    coordinator.request(owner: .vision, stop: { $0(true) }) { outcome in
      guard case .granted(let lease) = outcome else { return XCTFail("handoff failed") }
      grants += 1; coordinator.release(lease); granted.fulfill()
    }
    XCTAssertEqual(grants, 0)
    unblock.signal()
    wait(for: [granted], timeout: 5)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(driver.stops, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testRouteExpiredDuringJPEGDoesNotDeliverImage() throws {
    let driver = RouteTestDriver()
    var clock = CMTime(seconds: 100, preferredTimescale: 1000)
    let entered = expectation(description: "slow JPEG"), unblock = DispatchSemaphore(value: 0)
    let plugin = routePlugin(driver, now: { clock }, encoder: { _ in
      entered.fulfill(); _ = unblock.wait(timeout: .now() + 5)
      return RouteEncodedKeyframe(data: Data([1]), width: 4, height: 8)
    })
    startRoute(plugin)
    driver.frames[0](try routePixels(), CMTime(value: 1, timescale: 1), CMTime(seconds: 99.9, preferredTimescale: 1000))
    let expired = expectation(description: "expired payload rejected after encoding")
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs())) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "stale_frame")
      XCTAssertNil((value as? [String: Any])?["jpeg"]); expired.fulfill()
    }
    wait(for: [entered], timeout: 5)
    clock = CMTime(seconds: 102, preferredTimescale: 1000)
    unblock.signal()
    wait(for: [expired], timeout: 5)
    stopRoute(plugin)
  }

  func testRouteOldCallbacksAndStaleStopCannotAffectNewGeneration() throws {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    startRoute(plugin); stopRoute(plugin)
    startRoute(plugin, generation: 2)
    let pixels = try routePixels(), time = CMTime(seconds: 99.9, preferredTimescale: 1000)
    driver.frames[0](pixels, time, time)
    XCTAssertEqual(routeQuery(plugin, generation: 2)["status"] as? String, "no_frame")
    XCTAssertEqual(routeQuery(plugin, method: "stop")["status"] as? String, "stale_request")
    driver.frames[1](pixels, time, time)
    let header = routeQuery(plugin, generation: 2)["header"] as? [String: Any]
    XCTAssertEqual(header?["generation"] as? Int, 2)
    XCTAssertEqual(header?["sequence"] as? Int64, 1)
    stopRoute(plugin, generation: 2)
  }

  func testRouteBackgroundInvalidatesFramesWithoutForegroundResume() throws {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    startRoute(plugin)
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    stopRoute(plugin)
    let time = CMTime(seconds: 99.9, preferredTimescale: 1000)
    driver.frames[0](try routePixels(), time, time)
    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(routeQuery(plugin)["status"] as? String, "paused")
    XCTAssertEqual(driver.starts, 1)
  }

  func testRouteInvalidContextDoesNotTouchCamera() {
    let driver = RouteTestDriver(), plugin = routePlugin(driver)
    var args = routeArgs(); args["routeVersion"] = 0
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: args)) {
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "bad_args")
    }
    XCTAssertEqual(driver.starts, 0)
    XCTAssertEqual(driver.stops, 0)
  }

  func testRouteJPEGEncoderNormalizesFourRotationsAndCornerPositions() throws {
    let pixels = try routePixels(width: 80, height: 40)
    CVPixelBufferLockBaseAddress(pixels, [])
    let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
    let stride = CVPixelBufferGetBytesPerRow(pixels)
    let colors: [[UInt8]] = [[255,0,0], [0,255,0], [0,0,255], [255,255,0]]
    for y in 0..<40 {
      for x in 0..<80 {
        let rgb = colors[(y < 20 ? 0 : 2) + (x < 40 ? 0 : 1)]
        let p = y * stride + x * 4
        base[p] = rgb[2]; base[p+1] = rgb[1]; base[p+2] = rgb[0]; base[p+3] = 255
      }
    }
    CVPixelBufferUnlockBaseAddress(pixels, [])
    let context = RouteCaptureContext(requestID: "r", session: "s", generation: 1, routeID: "route", routeVersion: 1)
    for (rotation, corner) in [(0, 0), (90, 2), (180, 3), (270, 1)] {
      let frame = RouteCameraFrame(pixels: pixels, context: context, sequence: 1,
        pts: .zero, hostTime: .zero, rotation: rotation)
      let encoded = try RouteKeyframeEncoder.encode(frame)
      let image = try XCTUnwrap(CIImage(data: encoded.data))
      var rgba = [UInt8](repeating: 0, count: 4)
      let sample = CGRect(x: 4, y: encoded.height - 5, width: 1, height: 1)
      rgba.withUnsafeMutableBytes { bytes in
        CIContext().render(image, toBitmap: bytes.baseAddress!, rowBytes: 4, bounds: sample,
          format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
      }
      for channel in 0..<3 {
        XCTAssertEqual(Int(rgba[channel]), Int(colors[corner][channel]), accuracy: 35, "rotation \(rotation)")
      }
      XCTAssertEqual(UIImage(data: encoded.data)?.imageOrientation, .up)
    }
  }

  func testRouteRejectsEncodedPayloadAboveHardByteLimit() throws {
    let driver = RouteTestDriver()
    let plugin = routePlugin(driver, encoder: { _ in
      RouteEncodedKeyframe(data: Data(repeating: 1, count: RouteKeyframeEncoder.maxBytes + 1), width: 4, height: 8)
    })
    startRoute(plugin)
    let time = CMTime(seconds: 99.9, preferredTimescale: 1000)
    driver.frames[0](try routePixels(), time, time)
    let rejected = expectation(description: "oversized bytes never cross Flutter channel")
    plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: routeArgs())) {
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "encoding_failed")
      XCTAssertNil(($0 as? [String: Any])?["jpeg"]); rejected.fulfill()
    }
    wait(for: [rejected], timeout: 5)
    stopRoute(plugin)
  }

  func testRouteStopTimeoutReportsUnconfirmedAndKeepsHardwareGateClosed() {
    let driver = RouteTestDriver(), scheduler = RouteTestScheduler()
    let coordinator = CameraCoordinator(scheduler: scheduler)
    let entered = expectation(description: "physical stop is blocked"), unblock = DispatchSemaphore(value: 0)
    driver.onStop = { entered.fulfill(); _ = unblock.wait(timeout: .now() + 5) }
    let plugin = routePlugin(driver, coordinator: coordinator)
    startRoute(plugin)
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "stop", arguments: routeArgs())) {
      replies += 1
      XCTAssertEqual(($0 as? [String: Any])?["status"] as? String, "stop_unconfirmed")
    }
    XCTAssertEqual(routeQuery(plugin, method: "status")["status"] as? String, "stopping")
    wait(for: [entered], timeout: 5)
    XCTAssertEqual(replies, 0)
    scheduler.fire()
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(routeQuery(plugin, method: "status")["status"] as? String, "stop_unconfirmed")
    coordinator.request(owner: .vision, stop: { $0(true) }) { outcome in
      XCTAssertEqual(outcome, .failed(.physicalStopFailed))
    }
    unblock.signal()
  }

  func testReadingCameraAlbumShutterAndTorchOrderAndAlbumAction() {
    let camera = GuidedMenuCamera(english: true, rate: 0.45, hintsEnabled: true, albumEnabled: true)
    var albumRequested = false
    camera.onResult = { result in
      if case .library = result { albumRequested = true }
    }
    camera.loadViewIfNeeded()
    func buttons(_ view: UIView) -> [UIButton] {
      ((view as? UIButton).map { [$0] } ?? []) + view.subviews.flatMap(buttons)
    }
    let actions = buttons(camera.view).filter {
      ["Choose from photos", "Take photo", "Turn on torch"].contains($0.accessibilityLabel ?? "")
    }
    XCTAssertEqual(actions.compactMap(\.accessibilityLabel),
      ["Choose from photos", "Take photo", "Turn on torch"])
    XCTAssertEqual(actions.count, 3)
    guard actions.count == 3 else { return }
    XCTAssertFalse(actions[1].isEnabled, "Do not take a picture before the native session starts")
    XCTAssertFalse(actions[2].isEnabled, "Torch remains disabled before capability verification")
    camera.view.frame = CGRect(x: 0, y: 0, width: 430, height: 932)
    camera.view.setNeedsLayout()
    camera.view.layoutIfNeeded()
    let renderer = UIGraphicsImageRenderer(bounds: camera.view.bounds)
    let rendered = renderer.image { camera.view.layer.render(in: $0.cgContext) }
    let screenshot = XCTAttachment(image: rendered)
    screenshot.name = "Reading camera native controls (simulator, preview inactive)"
    screenshot.lifetime = .keepAlways
    add(screenshot)
    actions[0].sendActions(for: .touchUpInside)
    XCTAssertTrue(albumRequested, "Album opens directly from the camera instead of a cancel action")
  }

  func testChatCapturePreparesOnlyThenDeferredOCRUsesSameLocalJpeg() throws {
    let coordinator = CameraCoordinator()
    let controller = UIImagePickerController()
    var dismissed: (() -> Void)?
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .authorized }, cameraPresenter: { _ in controller },
      pickerDismisser: { _, completion in dismissed = completion })
    let capture = expectation(description: "chat photo prepared without OCR")
    var captured: [String: Any]?
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: [
      "requestId": "chat-capture", "source": "camera", "includeGeneral": true,
      "prepareMenuImage": true, "photoOnly": true, "chatCaptureOnly": true
    ])) { value in
      captured = value as? [String: Any]; capture.fulfill()
    }
    let format = UIGraphicsImageRendererFormat(); format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: 600), format: format).image { ctx in
      UIColor.white.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 600))
      ("DINNER HK$48" as NSString).draw(at: CGPoint(x: 100, y: 160),
        withAttributes: [.font: UIFont.boldSystemFont(ofSize: 80), .foregroundColor: UIColor.black])
    }
    plugin.imagePickerController(controller, didFinishPickingMediaWithInfo: [.originalImage: image])
    dismissed?()
    wait(for: [capture], timeout: 10)
    let result = try XCTUnwrap(captured)
    XCTAssertTrue((result["readingLines"] as? [[String: Any]])?.isEmpty == true)
    let local = try XCTUnwrap(result["localReadingImage"] as? FlutterStandardTypedData)
    XCTAssertLessThanOrEqual(local.data.count, 4 * 1024 * 1024)
    XCTAssertNotNil(result["menuImage"])
    XCTAssertEqual(coordinator.currentStatus, .idle)
    let deferred = expectation(description: "deferred local OCR")
    plugin.handle(FlutterMethodCall(methodName: "readChatOcr", arguments: [
      "requestId": "local-ocr", "jpeg": local
    ])) { value in
      let result = value as? [String: Any]
      XCTAssertNotNil(result)
      let lines = (result?["readingLines"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }
      XCTAssertTrue(lines.joined().contains("DINNER"))
      XCTAssertNil(result?["menuImage"])
      deferred.fulfill()
    }
    wait(for: [deferred], timeout: 15)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuCaptureFailureRepliesOnlyAfterDismissal() {
    let coordinator = CameraCoordinator()
    let controller = UIImagePickerController()
    var dismissed: (() -> Void)?
    var replies = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .authorized }, cameraPresenter: { _ in controller },
      pickerDismisser: { _, completion in dismissed = completion })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "capture"])) { value in
      replies += 1
      XCTAssertEqual((value as? FlutterError)?.code, "capture_failed")
    }
    plugin.imagePickerController(controller, didFinishPickingMediaWithInfo: [:])
    XCTAssertEqual(replies, 0)
    XCTAssertNotNil(dismissed)
    dismissed?()
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuDeniedPermissionReleasesItsLease() {
    let coordinator = CameraCoordinator()
    var presentations = 0, replies = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .denied },
      cameraPresenter: { _ in presentations += 1; return UIViewController() })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "denied"])) { value in
      replies += 1
      XCTAssertEqual((value as? FlutterError)?.code, "camera_denied")
    }
    XCTAssertEqual(presentations, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testDepthBackgroundDoesNotResumeAfterForeground() {
    let coordinator = CameraCoordinator()
    var starts = 0, pauses = 0
    let plugin = DepthPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      isApplicationActive: { true },
      supportsDepth: { true }, cameraAuthorizationStatus: { .authorized },
      runSession: { _ in starts += 1 }, pauseSession: { pauses += 1 })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: ["session": "background"])) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "running")
    }
    NotificationCenter.default.post(name: UIApplication.willResignActiveNotification, object: nil)
    let stopped = expectation(description: "background depth stop completed")
    plugin.stop { confirmed in XCTAssertTrue(confirmed); stopped.fulfill() }
    wait(for: [stopped], timeout: 5)
    NotificationCenter.default.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    XCTAssertEqual(starts, 1)
    XCTAssertEqual(pauses, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testVisionQueuedStartDrainsBeforeHandoffAcknowledgment() {
    let coordinator = CameraCoordinator()
    let startEntered = expectation(description: "start running on session queue")
    let unblockStart = DispatchSemaphore(value: 0)
    var operations: [String] = []
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(),
      cameraAuthorizationStatus: { .authorized }, cameraCoordinator: coordinator,
      captureStart: {
        operations.append("start")
        startEntered.fulfill()
        _ = unblockStart.wait(timeout: .now() + 5)
        return true
      }, captureStop: { operations.append("stop") })
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) { value in
      replies += 1
      XCTAssertEqual((value as? [String: Any])?["started"] as? Bool, false)
    }
    wait(for: [startEntered], timeout: 5)
    let handedOff = expectation(description: "grant after actual stop queue drained")
    var grants = 0
    coordinator.request(owner: .route, stop: { $0(true) }) { outcome in
      guard case .granted(let lease) = outcome else { return XCTFail("handoff failed") }
      XCTAssertEqual(operations, ["start", "stop"])
      grants += 1
      coordinator.release(lease)
      handedOff.fulfill()
    }
    XCTAssertEqual(grants, 0)
    unblockStart.signal()
    wait(for: [handedOff], timeout: 5)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuBackgroundDismissalRejectsNewWorkUntilStopped() {
    let coordinator = CameraCoordinator()
    let controller = UIViewController()
    var dismissed: (() -> Void)?
    var replies = 0, presentations = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .authorized },
      cameraPresenter: { _ in presentations += 1; return controller },
      pickerDismisser: { _, completion in dismissed = completion })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "background"])) { value in
      replies += 1; XCTAssertNil(value)
    }
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    var error: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "retry"])) {
      error = $0 as? FlutterError
    }
    XCTAssertEqual(error?.code, "busy")
    XCTAssertEqual(presentations, 1)
    XCTAssertEqual(replies, 1)
    dismissed?()
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testDepthObjectsStartOpensOnlyVerified26sWithItsOwnClassMap() {
    let models = Bundle.main.bundleURL
      .appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let primary = IOSObjectModelContract.primary, auxiliary = IOSObjectModelContract.auxiliary
    var swapped = primary.ids
    swapped.swapAt(0, 1)
    // Exercise the Flutter channel entry using the real packaged weights.
    // The test injects a fake AR session; no device camera or location is used.
    for (spec, ids, status) in [
      (auxiliary, auxiliary.ids, "model"),
      (primary, swapped, "model"),
      (primary, primary.ids, "running"),
    ] {
      var starts = 0, authorizations = 0
      let plugin = DepthPlugin(messenger: NavigationTestMessenger(),
        cameraCoordinator: CameraCoordinator(), isApplicationActive: { true },
        supportsDepth: { true },
        cameraAuthorizationStatus: { authorizations += 1; return .authorized },
        runSession: { _ in starts += 1 }, pauseSession: {})
      let reply = expectation(description: "depth.start verified model source")
      let args: [String: Any] = [
        "session": UUID().uuidString, "objects": true, "threshold": 0.7,
        "model": models.appendingPathComponent(spec.file).path,
        "sha256": spec.sha256, "bytes": spec.bytes, "inputSize": 640,
        "classes": spec.ids.count, "classIds": ids,
      ]
      plugin.handle(FlutterMethodCall(methodName: "start", arguments: args)) { value in
        XCTAssertEqual((value as? [String: Any])?["status"] as? String, status)
        reply.fulfill()
      }
      wait(for: [reply], timeout: 15)
      XCTAssertEqual(starts, status == "running" ? 1 : 0)
      XCTAssertEqual(authorizations, status == "running" ? 1 : 0)
      let stopped = expectation(description: "release isolated depth session")
      plugin.stop { confirmed in XCTAssertTrue(confirmed); stopped.fulfill() }
      wait(for: [stopped], timeout: 5)
    }
  }

  func testDepthQueuedCancellationDoesNotRequestPermissionOrPauseHardware() {
    let coordinator = CameraCoordinator()
    var acknowledge: ((Bool) -> Void)?
    coordinator.request(owner: .route, stop: { acknowledge = $0 }) { _ in }
    var permissions = 0, pauses = 0, starts = 0, replies = 0
    let plugin = DepthPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      isApplicationActive: { true },
      supportsDepth: { true }, cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { _ in permissions += 1 },
      runSession: { _ in starts += 1 }, pauseSession: { pauses += 1 })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: ["session": "queued"])) { value in
      replies += 1
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "paused")
    }
    plugin.stop()
    acknowledge?(true)
    XCTAssertEqual(permissions, 0)
    XCTAssertEqual(pauses, 0)
    XCTAssertEqual(starts, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testDepthLatePermissionCannotRestartAfterStop() {
    let coordinator = CameraCoordinator()
    var permission: ((Bool) -> Void)?
    var starts = 0, pauses = 0, replies = 0
    let plugin = DepthPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      isApplicationActive: { true },
      supportsDepth: { true }, cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { permission = $0 },
      runSession: { _ in starts += 1 }, pauseSession: { pauses += 1 })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: ["session": "late"])) { value in
      replies += 1
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "paused")
    }
    XCTAssertNotNil(permission)
    let stopped = expectation(description: "depth work drained")
    plugin.stop { confirmed in XCTAssertTrue(confirmed); stopped.fulfill() }
    wait(for: [stopped], timeout: 5)
    permission?(true)
    let drained = expectation(description: "late authorization consumed")
    DispatchQueue.main.async { drained.fulfill() }
    wait(for: [drained], timeout: 5)
    XCTAssertEqual(starts, 0)
    XCTAssertEqual(pauses, 1)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testDepthHandoffPausesAndDrainsBeforeNextOwner() {
    let coordinator = CameraCoordinator()
    var starts = 0, pauses = 0
    let plugin = DepthPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      isApplicationActive: { true },
      supportsDepth: { true }, cameraAuthorizationStatus: { .authorized },
      runSession: { _ in starts += 1 }, pauseSession: { pauses += 1 })
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: ["session": "running"])) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "running")
    }
    XCTAssertEqual(starts, 1)
    let handedOff = expectation(description: "next owner waits for work barrier")
    var granted = false
    coordinator.request(owner: .route, stop: { $0(true) }) { outcome in
      guard case .granted(let lease) = outcome else { return XCTFail("handoff failed") }
      XCTAssertEqual(pauses, 1)
      granted = true
      coordinator.release(lease)
      handedOff.fulfill()
    }
    XCTAssertFalse(granted)
    wait(for: [handedOff], timeout: 5)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuQueuedCancellationDoesNotRequestPermission() {
    let coordinator = CameraCoordinator()
    var acknowledge: ((Bool) -> Void)?
    coordinator.request(owner: .route, stop: { acknowledge = $0 }) { _ in }
    var permissions = 0, presentations = 0, replies = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { _ in permissions += 1 },
      cameraPresenter: { _ in presentations += 1; return UIViewController() })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "queued"])) { value in
      replies += 1; XCTAssertNil(value)
    }
    plugin.releaseCamera {}
    acknowledge?(true)
    XCTAssertEqual(permissions, 0)
    XCTAssertEqual(presentations, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuLatePermissionCannotPresentAfterCancellation() {
    let coordinator = CameraCoordinator()
    var permission: ((Bool) -> Void)?
    var presentations = 0, replies = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { permission = $0 },
      cameraPresenter: { _ in presentations += 1; return UIViewController() })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "late"])) { value in
      replies += 1; XCTAssertNil(value)
    }
    XCTAssertNotNil(permission)
    plugin.releaseCamera {}
    permission?(true)
    let drained = expectation(description: "late menu permission consumed")
    DispatchQueue.main.async { drained.fulfill() }
    wait(for: [drained], timeout: 5)
    XCTAssertEqual(presentations, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testMenuHandoffWaitsForPickerDismissalAndCoalescesRelease() {
    let coordinator = CameraCoordinator()
    let controller = UIViewController()
    var dismissed: (() -> Void)?
    var dismissals = 0, replies = 0, grants = 0, releases = 0
    let plugin = MenuPlugin(messenger: NavigationTestMessenger(), cameraCoordinator: coordinator,
      cameraAuthorizationStatus: { .authorized },
      cameraPresenter: { _ in controller },
      pickerDismisser: { _, completion in dismissals += 1; dismissed = completion })
    plugin.handle(FlutterMethodCall(methodName: "readMenu", arguments: ["requestId": "picker"])) { value in
      replies += 1; XCTAssertNil(value)
    }
    coordinator.request(owner: .route, stop: { $0(true) }) { outcome in
      guard case .granted(let lease) = outcome else { return XCTFail("handoff failed") }
      grants += 1
      coordinator.release(lease)
    }
    plugin.releaseCamera { releases += 1 }
    XCTAssertEqual(dismissals, 1)
    XCTAssertEqual(grants, 0)
    XCTAssertEqual(releases, 0)
    XCTAssertEqual(replies, 1)
    dismissed?()
    XCTAssertEqual(grants, 1)
    XCTAssertEqual(releases, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testVisionQueuedAcquisitionCancelsBeforeRequestingPermission() {
    let coordinator = CameraCoordinator()
    var acknowledge: ((Bool) -> Void)?
    coordinator.request(owner: .route, stop: { acknowledge = $0 }) { _ in }
    var permissionRequests = 0
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(),
      cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { _ in permissionRequests += 1 },
      cameraCoordinator: coordinator)
    var replies = 0
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) { value in
      replies += 1
      XCTAssertEqual((value as? [String: Any])?["started"] as? Bool, false)
    }
    XCTAssertEqual(permissionRequests, 0)
    plugin.release { _ in }
    acknowledge?(true)
    XCTAssertEqual(permissionRequests, 0)
    XCTAssertEqual(replies, 1)
    XCTAssertEqual(coordinator.currentStatus, .idle)
  }

  func testVisionFirstCameraDenialReturnsCodeAndStatusDoesNotStartCapture() {
    let coordinator = CameraCoordinator()
    var authorization = AVAuthorizationStatus.notDetermined
    var callback: ((Bool) -> Void)?
    var prompts = 0, starts = 0
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(),
      cameraAuthorizationStatus: { authorization },
      requestCameraAccess: { prompts += 1; callback = $0 },
      cameraCoordinator: coordinator,
      captureStart: { starts += 1; return true }, captureStop: {})
    func assertStatus(_ expected: String) {
      plugin.handle(FlutterMethodCall(methodName: "cameraAuthorizationStatus", arguments: nil)) {
        XCTAssertEqual($0 as? String, expected)
      }
    }
    assertStatus("notDetermined")
    XCTAssertEqual(prompts, 0)
    let denied = expectation(description: "first system permission denial")
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) {
      let response = $0 as? [String: Any]
      XCTAssertEqual(response?["started"] as? Bool, false)
      XCTAssertEqual(response?["errorCode"] as? String, "camera_denied")
      denied.fulfill()
    }
    XCTAssertEqual(prompts, 1)
    // Reproduced simulator runtime error before system permission choice.
    plugin.captureInterrupted()
    let interruptedHandled = expectation(description: "pending permission survives pre-start runtime notification")
    DispatchQueue.main.async {
      XCTAssertEqual(starts, 0)
      XCTAssertNotEqual(coordinator.currentStatus, .idle)
      authorization = .denied
      callback?(false)
      interruptedHandled.fulfill()
    }
    wait(for: [interruptedHandled, denied], timeout: 5)
    assertStatus("denied")
    authorization = .restricted
    assertStatus("restricted")
    XCTAssertEqual(starts, 0)
    let released = expectation(description: "denied owner releases")
    plugin.release { _ in released.fulfill() }
    wait(for: [released], timeout: 5)
    authorization = .authorized
    assertStatus("authorized")
    XCTAssertEqual(starts, 0)
    let started = expectation(description: "explicit retry")
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) {
      XCTAssertEqual(($0 as? [String: Any])?["started"] as? Bool, true)
      started.fulfill()
    }
    wait(for: [started], timeout: 5)
    XCTAssertEqual(starts, 1)
    XCTAssertEqual(prompts, 1)
    let stopped = expectation(description: "retry releases")
    plugin.release { _ in stopped.fulfill() }
    wait(for: [stopped], timeout: 5)
  }

  func testVisionReleaseInvalidatesLateCameraPermission() {
    var permission: ((Bool) -> Void)?
    let plugin = VisionPlugin(messenger: NavigationTestMessenger(),
      cameraAuthorizationStatus: { .notDetermined },
      requestCameraAccess: { permission = $0 })
    let response = expectation(description: "cancelled start replies")
    plugin.handle(FlutterMethodCall(methodName: "startPreview", arguments: nil)) { value in
      XCTAssertEqual((value as? [String: Any])?["started"] as? Bool, false)
      response.fulfill()
    }
    XCTAssertNotNil(permission)
    let released = expectation(description: "camera release completes before permission")
    plugin.release { _ in released.fulfill() }
    wait(for: [released], timeout: 5)
    permission?(true)
    wait(for: [response], timeout: 5)
  }

  func testNavigationPluginAcceptsFlutterDelegateCalls() {
    let plugin: FlutterPlugin = NavigationPlugin(messenger: NavigationTestMessenger())
    // Flutter's registrar dispatches this Objective-C selector, rather than a
    // Swift-only helper. A missing implementation aborts the app on first use.
    guard plugin.responds(to: NSSelectorFromString("handleMethodCall:result:")) else {
      XCTFail("NavigationPlugin must implement FlutterPlugin's method-call selector")
      return
    }
    for method in ["cancelRoute", "cancelSearch"] {
      var replied = false
      plugin.handle?(FlutterMethodCall(methodName: method, arguments: nil), result: { value in
        replied = true
        XCTAssertNil(value)
      })
      XCTAssertTrue(replied, "\(method) must reply through FlutterPlugin dispatch")
    }
    var failure: FlutterError?
    plugin.handle?(FlutterMethodCall(methodName: "searchPlaces", arguments: ["query": ""]), result: { value in
      failure = value as? FlutterError
    })
    XCTAssertEqual(failure?.code, "invalid_argument")
  }

  func testG69LateRecordingOrOrdinaryCancelDoesNotClearReplacementSink() {
    for oldRecorded in [false, true] {
      let manager = NavigationTestLocationManager()
      let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
        locationServicesEnabled: { true }, isForeground: { true })
      let a: [String: Any] = ["navigationSession": "track-A", "recordedTrack": oldRecorded]
      let b: [String: Any] = ["navigationSession": "track-B", "recordedTrack": !oldRecorded]
      func invoke(_ method: String, _ arguments: [String: Any]) {
        plugin.handle(FlutterMethodCall(methodName: method, arguments: arguments)) { XCTAssertNil($0) }
      }
      _ = plugin.onListen(withArguments: a) { _ in }
      invoke("startLocation", a)
      _ = plugin.onCancel(withArguments: a)
      var observed = 0
      _ = plugin.onListen(withArguments: b) { if $0 is [String: Any] { observed += 1 } }
      invoke("startLocation", b)
      let stops = manager.stops
      _ = plugin.onCancel(withArguments: a)
      _ = plugin.onCancel(withArguments: nil)
      invoke("stopLocation", a)
      invoke("stopLocation", [:])
      plugin.locationManager(manager, didUpdateLocations: [CLLocation(latitude: 0, longitude: 0)])
      XCTAssertEqual(manager.stops, stops, "neither a retired nor anonymous stream owns B")
      XCTAssertEqual(observed, 1, "B still receives its own fresh frame")
      invoke("stopLocation", b)
      XCTAssertEqual(manager.distanceFilter, 2)
      XCTAssertEqual(manager.stops, stops + 1)
    }
  }

  func testG69RetiredStreamCancelDoesNotCancelNewOneShot() {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
      locationServicesEnabled: { true }, isForeground: { true })
    let a = ["navigationSession": "gps-A"]
    _ = plugin.onListen(withArguments:a) { _ in }
    plugin.handle(FlutterMethodCall(methodName:"startLocation",arguments:a)) { XCTAssertNil($0) }
    plugin.handle(FlutterMethodCall(methodName:"stopLocation",arguments:a)) { XCTAssertNil($0) }
    var result: [Any?] = []
    plugin.handle(FlutterMethodCall(methodName:"currentLocation",arguments:["fixSession":"fix-B"])) { result.append($0) }
    _ = plugin.onCancel(withArguments:a)
    XCTAssertTrue(result.isEmpty)
    plugin.locationManager(manager, didUpdateLocations:[CLLocation(coordinate: CLLocationCoordinate2D(latitude:0,longitude:0), altitude:0, horizontalAccuracy:3, verticalAccuracy:5, timestamp:Date())])
    XCTAssertEqual(result.count,1)
    XCTAssertNotNil(result.first as? [String:Any])
  }

  func testG68OrdinaryRecoveryAfterStartBoundedNoExtraListenerAndRestoresPolicy() throws {
    let manager = NavigationTestLocationManager()
    var deadlines: [DispatchWorkItem] = []
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
      locationServicesEnabled: { true }, isForeground: { true }, scheduleRecoveryExpiry: { deadlines.append($0) })
    var events: [Any] = []
    _ = plugin.onListen(withArguments: nil) { if let value = $0 { events.append(value) } }
    func call(_ method: String, _ args: [String: Any]) {
      plugin.handle(FlutterMethodCall(methodName: method, arguments: args), result: { XCTAssertNil($0) })
    }
    let id = "ordinary-fixture"
    func recovery(_ on: Bool, _ refresh: Bool = false) {
      call("setLocationRecovery", ["navigationSession":id, "enabled":on, "refresh":refresh])
    }
    recovery(true, true)
    XCTAssertEqual(manager.starts, 0)
    call("startLocation", ["navigationSession":id])
    XCTAssertEqual(manager.distanceFilter, 2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    recovery(true)
    XCTAssertEqual(manager.distanceFilter, kCLDistanceFilterNone)
    XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)
    XCTAssertEqual(manager.starts, 1)
    recovery(true, true); recovery(true, true)
    XCTAssertEqual(manager.starts, 2) // initial + one deliberate refresh on same manager
    XCTAssertEqual(deadlines.count, 1)
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    func sample(_ offset: TimeInterval) -> CLLocation {
      CLLocation(coordinate: CLLocationCoordinate2D(latitude:22.3,longitude:114.1),
        altitude:0,horizontalAccuracy:13,verticalAccuracy:5,timestamp:base.addingTimeInterval(offset))
    }
    plugin.locationManager(manager, didUpdateLocations: [sample(0),sample(0),sample(1),sample(-1)])
    let times = events.compactMap { ($0 as? [String:Any])?["sampledAtMillis"] as? Int64 }
    XCTAssertEqual(times, [1_800_000_000_000,1_800_000_000_000,1_800_000_001_000,1_799_999_999_000])
    deadlines[0].perform()
    XCTAssertEqual(manager.distanceFilter, 2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    recovery(true)
    XCTAssertEqual(deadlines.count, 1) // waiting tick cannot extend the receiver window
    recovery(true, true)
    XCTAssertEqual(deadlines.count, 2) // user explicitly asked for another window
    recovery(false)
    XCTAssertEqual(manager.distanceFilter, 2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    call("stopLocation", ["navigationSession":id]); recovery(true, true)
    XCTAssertEqual(deadlines.count, 2)
    XCTAssertEqual(manager.starts, 3)
  }

  func testG68StaleSessionsCannotControlNewTrackingOrStealRecording() {
    let manager = NavigationTestLocationManager()
    var foreground = true
    var deadlines: [DispatchWorkItem] = []
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
      locationServicesEnabled: { true }, isForeground: { foreground }, scheduleRecoveryExpiry: { deadlines.append($0) })
    func call(_ m: String, _ a: [String:Any]) {
      plugin.handle(FlutterMethodCall(methodName:m,arguments:a)) { XCTAssertNil($0) }
    }
    func recover(_ id: String) { call("setLocationRecovery", ["navigationSession":id,"enabled":true,"refresh":true]) }
    call("startLocation", ["navigationSession":"A"]); recover("A")
    call("startLocation", ["navigationSession":"B"])
    let bStarts = manager.starts
    recover("A"); call("stopLocation",["navigationSession":"A"])
    XCTAssertEqual(manager.starts, bStarts)
    XCTAssertEqual(manager.distanceFilter, 2)
    recover("B"); XCTAssertEqual(manager.starts,bStarts+1)
    // Old timeout must not turn off the new session's dense window.
    deadlines.first?.perform()
    XCTAssertEqual(manager.distanceFilter, kCLDistanceFilterNone)
    foreground = false
    recover("B")
    XCTAssertEqual(manager.distanceFilter, 2)
    XCTAssertEqual(manager.starts,bStarts+1)
    NotificationCenter.default.post(name:UIApplication.didEnterBackgroundNotification,object:nil)
    recover("B")
    XCTAssertEqual(manager.starts,bStarts+1)
    plugin.handle(FlutterMethodCall(methodName:"startLocation", arguments:["navigationSession":"late"])) {
      XCTAssertEqual(($0 as? FlutterError)?.code,"cancelled")
    }
    XCTAssertEqual(manager.starts,bStarts+1)
    foreground = true
    call("startLocation", ["recordedTrack":true])
    let recordedStarts = manager.starts
    recover("B"); call("stopLocation",["navigationSession":"B"])
    XCTAssertEqual(manager.starts,recordedStarts)
    XCTAssertEqual(manager.distanceFilter,kCLDistanceFilterNone)
    XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)
    call("stopLocation",[:])
    XCTAssertEqual(manager.distanceFilter,2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
  }

  func testG68AutoPauseSignalsNoLocationAndAtMostOneRefreshPerWindow() {
    let manager = NavigationTestLocationManager()
    var deadlines: [DispatchWorkItem] = []
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(),locationManager:manager,
      locationServicesEnabled:{true},isForeground:{true},scheduleRecoveryExpiry:{deadlines.append($0)})
    var events:[Any] = []
    _ = plugin.onListen(withArguments:nil) { if let v = $0 { events.append(v) } }
    func call(_ m: String, _ a: [String:Any]) {
      plugin.handle(FlutterMethodCall(methodName:m,arguments:a)) { XCTAssertNil($0) }
    }
    call("startLocation",["navigationSession":"A"])
    plugin.locationManagerDidPauseLocationUpdates(manager)
    plugin.locationManagerDidPauseLocationUpdates(manager)
    XCTAssertEqual(events.compactMap { ($0 as? FlutterError)?.code },["location_paused"])
    XCTAssertEqual(manager.starts,1)
    call("setLocationRecovery",["navigationSession":"A","enabled":true])
    XCTAssertEqual(manager.starts,2)
    plugin.locationManagerDidResumeLocationUpdates(manager)
    plugin.locationManagerDidPauseLocationUpdates(manager)
    XCTAssertEqual(manager.starts,2)
    XCTAssertEqual(events.compactMap { $0 as? [String:Any] }.count,0)
    manager.accuracy = .reducedAccuracy
    plugin.locationManagerDidChangeAuthorization(manager)
    call("setLocationRecovery",["navigationSession":"A","enabled":true,"refresh":true])
    XCTAssertEqual(manager.starts,2)
    XCTAssertEqual(manager.distanceFilter,2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    XCTAssertEqual(events.compactMap { ($0 as? FlutterError)?.code }.last,"location_permission_changed")
    XCTAssertTrue(events.last as AnyObject? === FlutterEndOfEventStream)
    manager.accuracy = .fullAccuracy
    var newEvents: [Any] = []
    _ = plugin.onListen(withArguments: nil) { if let value = $0 { newEvents.append(value) } }
    call("startLocation",["navigationSession":"B"])
    call("setLocationRecovery",["navigationSession":"B","enabled":true])
    XCTAssertEqual(manager.starts,3)
    // Recovery on the retired token cannot close the new subscription.
    call("setLocationRecovery",["navigationSession":"A","enabled":false])
    XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)
    plugin.locationManager(manager,didFailWithError:NSError(domain:kCLErrorDomain,code:CLError.Code.denied.rawValue))
    XCTAssertEqual(newEvents.compactMap { ($0 as? FlutterError)?.code },["location_denied"])
    XCTAssertTrue(newEvents.last as AnyObject? === FlutterEndOfEventStream)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
  }
  func testG68SingleFixStopAndTimeoutCannotCompleteNextRequestOrStartAStream() throws {
    let manager = NavigationTestLocationManager()
    var deadlines: [DispatchWorkItem] = []
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(),locationManager:manager,
      locationServicesEnabled:{true},isForeground:{true},
      scheduleFixExpiry:{deadlines.append($0)})
    var first: [Any?] = [], second: [Any?] = [], third: [Any?] = []
    plugin.handle(FlutterMethodCall(methodName:"currentLocation",arguments:["fixSession":"fix-A"])){first.append($0)}
    XCTAssertEqual(manager.starts,1)
    XCTAssertEqual(manager.distanceFilter,kCLDistanceFilterNone)
    XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)
    plugin.handle(FlutterMethodCall(methodName:"stopLocation",arguments:["fixSession":"fix-A"])){XCTAssertNil($0)}
    XCTAssertEqual(manager.distanceFilter,2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    XCTAssertEqual(first.count,1)
    XCTAssertEqual((first.first as? FlutterError)?.code,"cancelled")
    plugin.handle(FlutterMethodCall(methodName:"currentLocation",arguments:["fixSession":"fix-B"])){second.append($0)}
    XCTAssertEqual(deadlines.count,2)
    plugin.handle(FlutterMethodCall(methodName:"stopLocation",arguments:["fixSession":"fix-A"])){XCTAssertNil($0)}
    deadlines[0].perform()
    XCTAssertTrue(second.isEmpty)
    let future = CLLocation(coordinate:CLLocationCoordinate2D(latitude:22.3,longitude:114.1),
      altitude:0,horizontalAccuracy:13,verticalAccuracy:5,timestamp:Date(timeIntervalSinceNow:2))
    plugin.locationManager(manager,didUpdateLocations:[future])
    XCTAssertTrue(second.isEmpty)
    deadlines[1].perform()
    XCTAssertEqual(second.count,1)
    XCTAssertEqual((second.first as? FlutterError)?.code,"location_poor")
    XCTAssertEqual(manager.distanceFilter,2)
    XCTAssertTrue(manager.pausesLocationUpdatesAutomatically)
    plugin.handle(FlutterMethodCall(methodName:"currentLocation",arguments:["fixSession":"fix-C"])){third.append($0)}
    let final = CLLocation(coordinate:future.coordinate,altitude:0,horizontalAccuracy:13,
      verticalAccuracy:5,timestamp:Date(timeIntervalSinceNow:-1))
    plugin.locationManager(manager,didUpdateLocations:[final])
    let packet = try XCTUnwrap(third.first as? [String:Any])
    XCTAssertEqual(packet["sampledAtMillis"] as? Int64,Int64((final.timestamp.timeIntervalSince1970*1000).rounded()))
    deadlines[2].perform()
    XCTAssertEqual(third.count,1)
    XCTAssertEqual(manager.starts,3)
  }

  func testNavigationCurrentLocationRejectsStaleFixAndEncodesFreshFix() throws {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true })
    var reply: Any?
    plugin.handle(FlutterMethodCall(methodName: "currentLocation", arguments: nil), result: { reply = $0 })
    XCTAssertEqual(manager.starts, 1)
    let stale = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 22.3, longitude: 114.2),
                          altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                          timestamp: Date(timeIntervalSinceNow: -20))
    plugin.locationManager(manager, didUpdateLocations: [stale])
    XCTAssertNil(reply)
    let fresh = CLLocation(coordinate: stale.coordinate, altitude: 0,
                          horizontalAccuracy: 5, verticalAccuracy: 5, timestamp: Date())
    plugin.locationManager(manager, didUpdateLocations: [fresh])
    let value = try XCTUnwrap(reply as? [String: Any])
    XCTAssertEqual(value["accuracy"] as? Double, 5)
    XCTAssertNotNil(FlutterStandardMethodCodec.sharedInstance().encodeSuccessEnvelope(value))
    XCTAssertGreaterThan(manager.stops, 0)
  }

  func testNavigationPermissionsRejectDeniedAndApproximateLocation() {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true })
    manager.status = .denied
    var failure: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "currentLocation", arguments: nil), result: { failure = $0 as? FlutterError })
    XCTAssertEqual(failure?.code, "location_denied")
    manager.status = .authorizedWhenInUse
    manager.accuracy = .reducedAccuracy
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: nil), result: { failure = $0 as? FlutterError })
    XCTAssertEqual(failure?.code, "location_denied")
    XCTAssertEqual(manager.starts, 0)
  }

  func testOutdoorTrackRequestsForegroundPermissionAndEmitsSampleMetadata() throws {
    let manager = NavigationTestLocationManager()
    manager.status = .notDetermined
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true })
    var events: [Any] = []
    _ = plugin.onListen(withArguments: nil, eventSink: { if let event = $0 { events.append(event) } })
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: ["recordedTrack": true]),
                  result: { XCTAssertNil($0) })
    XCTAssertEqual(manager.authorizationRequests, 1)
    XCTAssertEqual(manager.starts, 0)
    XCTAssertEqual(manager.distanceFilter, kCLDistanceFilterNone)
    XCTAssertFalse(manager.pausesLocationUpdatesAutomatically)

    manager.status = .authorizedWhenInUse
    plugin.locationManagerDidChangeAuthorization(manager)
    XCTAssertEqual(manager.starts, 1)
    let timestamp = Date(timeIntervalSince1970: 1_800_000_000)
    let sample = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 22.3, longitude: 114.2),
                            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                            course: -1, courseAccuracy: -1, speed: 0, speedAccuracy: 0.2,
                            timestamp: timestamp)
    plugin.locationManager(manager, didUpdateLocations: [sample])
    let value = try XCTUnwrap(events.last as? [String: Any])
    XCTAssertEqual(value["sampledAtMillis"] as? Int64, 1_800_000_000_000)
    XCTAssertEqual(value["speed"] as? Double, 0)
    XCTAssertEqual(value["speedAccuracy"] as? Double, 0.2)
    XCTAssertNil(value["course"])
    _ = plugin.onCancel(withArguments: nil)
    XCTAssertGreaterThan(manager.stops, 0)
  }

  func testOutdoorPrecisionRevocationStopsStreamAndWakesNormally() {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true })
    let idleBefore = UIApplication.shared.isIdleTimerDisabled
    var events: [Any] = []
    _ = plugin.onListen(withArguments: nil, eventSink: { if let event = $0 { events.append(event) } })
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: ["recordedTrack": true]),
                  result: { XCTAssertNil($0) })
    plugin.handle(FlutterMethodCall(methodName: "keepAwake", arguments: ["enabled": true]), result: { _ in })
    manager.accuracy = .reducedAccuracy
    plugin.locationManagerDidChangeAuthorization(manager)
    XCTAssertEqual((events.last as? FlutterError)?.code, "location_permission_changed")
    XCTAssertGreaterThan(manager.stops, 0)
    XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, idleBefore)
    _ = plugin.onCancel(withArguments: nil)
  }

  func testNavigationAccuracyDowngradeStopsTrackingAndRestoresWakeState() {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager)
    let idleBefore = UIApplication.shared.isIdleTimerDisabled
    var events: [Any] = []
    _ = plugin.onListen(withArguments: nil, eventSink: { if let event = $0 { events.append(event) } })
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: nil), result: { XCTAssertNil($0) })
    plugin.handle(FlutterMethodCall(methodName: "keepAwake", arguments: ["enabled": true]), result: { _ in })
    manager.accuracy = .reducedAccuracy
    plugin.locationManagerDidChangeAuthorization(manager)
    XCTAssertEqual((events.last as? FlutterError)?.code, "location_poor")
    XCTAssertGreaterThan(manager.stops, 0)
    XCTAssertEqual(UIApplication.shared.isIdleTimerDisabled, idleBefore)
    _ = plugin.onCancel(withArguments: nil)
  }

  func testNavigationBackgroundCancelsPendingLocation() {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true })
    var failure: FlutterError?
    plugin.handle(FlutterMethodCall(methodName: "currentLocation", arguments: nil), result: { failure = $0 as? FlutterError })
    NotificationCenter.default.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
    XCTAssertEqual(failure?.code, "cancelled")
    XCTAssertGreaterThan(manager.stops, 0)
  }

  func testNavigationEmptySearchAndThrottlingAreDistinct() {
    let empty = NSError(domain: MKErrorDomain, code: Int(MKError.Code.placemarkNotFound.rawValue))
    let result = NavigationPlugin.placesResult(nil, failure: empty)
    XCTAssertEqual((result as? [[String: Any]])?.count, 0)
    XCTAssertNotNil(FlutterStandardMethodCodec.sharedInstance().encodeSuccessEnvelope(result))
    let throttled = NSError(domain: MKErrorDomain, code: Int(MKError.Code.loadingThrottled.rawValue))
    XCTAssertEqual((NavigationPlugin.placesResult(nil, failure: throttled) as? FlutterError)?.code, "quota")
    let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
    XCTAssertEqual((NavigationPlugin.placesResult(nil, failure: offline) as? FlutterError)?.code, "unavailable")
  }

  func testPlanarModelReceivesSeparateRGBChannels() throws {
    let layout = try IOSModelInputLayout(shape: [1, 3, 2, 2])
    XCTAssertEqual(layout.side, 2)
    XCTAssertEqual(try layout.packRGB([1,2,3,4,5,6,7,8,9,10,11,12]),
                   [1,4,7,10,2,5,8,11,3,6,9,12])
    let legacy = try IOSModelInputLayout(shape: [1, 2, 2, 3])
    XCTAssertEqual(try legacy.packRGB([1,2,3,4,5,6,7,8,9,10,11,12]),
                   [1,2,3,4,5,6,7,8,9,10,11,12])
    XCTAssertThrowsError(try IOSModelInputLayout(shape: [1, 3, 640, 320]))
    XCTAssertThrowsError(try layout.packRGB([1,2,3]))
  }

  func testPortraitRotationMapping() {
    let size = IOSFramePreprocessor.rotatedSize(width: 1280, height: 720, degrees: 90)
    XCTAssertEqual(size.0, 720)
    XCTAssertEqual(size.1, 1280)
    let topLeft = IOSFramePreprocessor.sourcePoint(
      uprightX: 0, uprightY: 0, rawWidth: 1280, rawHeight: 720, degrees: 90)
    XCTAssertEqual(topLeft.0, 0)
    XCTAssertEqual(topLeft.1, 719)
  }

  func testDecoderMapsClassAndSuppressesOverlap() {
    // channels-first [cx, cy, width, height, score], one anchor and one class.
    let values: [Float32] = [0.5, 0.5, 0.2, 0.4, 0.9]
    let decoded = IOSYoloDecoder.decode(
      values: values,
      anchors: 1,
      classes: 1,
      transposed: false,
      threshold: 0.3,
      inputSize: 416,
      sourceWidth: 416,
      sourceHeight: 416,
      scaledWidth: 416,
      scaledHeight: 416,
      padX: 0,
      padY: 0,
      classIds: [7]
    )
    XCTAssertEqual(decoded.detections.count, 1)
    XCTAssertEqual(decoded.detections.first?.id, 7)
    XCTAssertEqual(decoded.detections.first?.score ?? 0, 0.9, accuracy: 0.0001)
    let doubled = decoded.detections + decoded.detections
    XCTAssertEqual(
      IOSYoloDecoder.nonMaximumSuppression(doubled, iouThreshold: 0.45, maximum: 100).count,
      1
    )
  }

  func testPilotRawContractRejectsUnknownShapeEncodingAndMapping() throws {
    for spec in [IOSObjectModelContract.primary, IOSObjectModelContract.auxiliary] {
      XCTAssertNotNil(try IOSObjectModelContract.resolve(path: spec.file, ids: spec.ids, wire: spec.wire))
      XCTAssertThrowsError(try IOSObjectModelContract.resolve(path: spec.file, ids: spec.ids, wire: nil))
      XCTAssertThrowsError(try IOSObjectModelContract.resolve(path: "unknown.tflite", ids: spec.ids, wire: spec.wire))
      var wrongIDs = spec.ids; wrongIDs[0] = 0
      XCTAssertThrowsError(try IOSObjectModelContract.resolve(path: spec.file, ids: wrongIDs, wire: spec.wire))
      let invalidChanges: [(String, Any)] = [
        ("outputShape", [1, 300, 6]), ("end2end", true),
        ("coordinateUnits", "pixels"), ("inputType", "int8"),
        ("inputLayout", "NHWC"), ("nms", "embedded")
      ]
      for (key, value) in invalidChanges {
        var changed = spec.wire; changed[key] = value
        XCTAssertThrowsError(try IOSObjectModelContract.resolve(path: spec.file, ids: spec.ids, wire: changed), key)
      }
      XCTAssertNoThrow(try spec.validateTensors(input: spec.inputShape, output: spec.outputShape,
        inputCount: 1, outputCount: 1, inputBytes: 1 * 3 * 640 * 640 * 4,
        outputBytes: (spec.ids.count + 4) * 8400 * 4))
      XCTAssertThrowsError(try spec.validateTensors(input: spec.inputShape, output: [1,300,6],
        inputCount: 1, outputCount: 1, inputBytes: 1 * 3 * 640 * 640 * 4, outputBytes: 7200))
      XCTAssertThrowsError(try spec.validateTensors(input: spec.inputShape, output: spec.outputShape,
        inputCount: 1, outputCount: 2, inputBytes: 1 * 3 * 640 * 640 * 4,
        outputBytes: (spec.ids.count + 4) * 8400 * 4))
    }
  }

  func testPilotRawDecoderMapped18AndCOCOFullArgmax() {
    let primary = IOSObjectModelContract.primary.ids
    let anchors = primary.count
    var raw = [Float32](repeating: 0, count: anchors * (primary.count + 4))
    for i in 0..<anchors {
      raw[i] = [0.2, 0.5, 0.8][i % 3]
      raw[anchors + i] = 0.5
      raw[2 * anchors + i] = 0.10
      raw[3 * anchors + i] = 0.20
      raw[(4 + i) * anchors + i] = 0.9
    }
    let mapped = IOSYoloDecoder.decode(values: raw, anchors: anchors, classes: primary.count,
      transposed: false, threshold: 0.3, inputSize: 640, sourceWidth: 640, sourceHeight: 320,
      scaledWidth: 640, scaledHeight: 320, padX: 0, padY: 160, classIds: primary, validateRawScores: true)
    XCTAssertEqual(mapped.detections.map(\.id), primary)
    for (i, box) in mapped.detections.enumerated() {
      XCTAssertEqual(box.cx, [0.2, 0.5, 0.8][i % 3], accuracy: 0.0001)
      XCTAssertEqual(box.cy, 0.5, accuracy: 0.0001)
      XCTAssertEqual(box.width, 0.10, accuracy: 0.0001)
      XCTAssertEqual(box.height, 0.40, accuracy: 0.0001)
    }

    let auxiliary = IOSObjectModelContract.auxiliary.ids
    let a = 5
    var coco = [Float32](repeating: 0, count: (80 + 4) * a)
    for i in 0..<a {
      coco[i] = i == 1 ? 0.8 : 0.2
      coco[a + i] = 0.5
      coco[2 * a + i] = 0.12
      coco[3 * a + i] = 0.20
    }
    coco[4 * a + 0] = 0.95         // person
    coco[5 * a + 1] = 0.90         // bicycle
    coco[4 * a + 2] = 0.85         // lower person score
    coco[(4 + 2) * a + 2] = 0.99   // car wins, not a lower-scoring person
    coco[4 * a + 3] = 0.85         // overlapping person
    coco[4 * a + 4] = 0.99
    coco[(4 + 79) * a + 4] = .nan  // invalid raw score, no false person
    let decoded = IOSYoloDecoder.decode(values: coco, anchors: a, classes: 80,
      transposed: false, threshold: 0.3, inputSize: 640, sourceWidth: 640, sourceHeight: 640,
      scaledWidth: 640, scaledHeight: 640, padX: 0, padY: 0, classIds: auxiliary, validateRawScores: true)
    XCTAssertEqual(decoded.detections.map(\.id), [6,11,57,6]) // raw 80-class argmax
    let published = IOSYoloDecoder.decode(values: coco, anchors: a, classes: 80,
      transposed: false, threshold: 0.45, inputSize: 640, sourceWidth: 640, sourceHeight: 640,
      scaledWidth: 640, scaledHeight: 640, padX: 0, padY: 0, classIds: auxiliary,
      validateRawScores: true, reportedIds: IOS26RuntimeOutput.auxiliarySet)
    XCTAssertEqual(published.detections.map(\.id), [6,11,6]) // no car and no runner-up person from its anchor
    XCTAssertEqual(published.maximumScore, 0.95, accuracy: 0.0001)
    XCTAssertEqual(IOS26RuntimeOutput.boxes(decoded.detections,auxiliary: true).map(\.id),[6,11,6])
    XCTAssertEqual(IOS26RuntimeOutput.boxes(mapped.detections,auxiliary: false).map(\.id), primary)
    XCTAssertEqual(decoded.invalidByReason["score_out_of_range"], 1)
    XCTAssertEqual(IOSYoloDecoder.nonMaximumSuppression(decoded.detections, iouThreshold: 0.45, maximum: 100).map(\.id), [57,6,11])
    let invalid = IOSYoloDecoder.decode(values: [0.5], anchors: a, classes: 80,
      transposed: false, threshold: 0.3, inputSize: 640, sourceWidth: 640, sourceHeight: 640,
      scaledWidth: 640, scaledHeight: 640, padX: 0, padY: 0, classIds: auxiliary, validateRawScores: true)
    XCTAssertTrue(invalid.detections.isEmpty)
    XCTAssertEqual(invalid.invalidByReason["invalid_tensor_size"], 1)
  }

  func testFullCocoSpeechConditionalPersistenceAndOverlap() {
    XCTAssertEqual(IOSObjectModelContract.auxiliary.ids.count, 80)
    XCTAssertEqual(Set(IOSObjectModelContract.auxiliary.ids).count, 80)
    XCTAssertEqual(IOSCocoPolicy.automatic.count, 6)
    XCTAssertEqual(IOSCocoPolicy.conditional.count, 23)
    let chair = IOSDetection(id: 111, score: 0.90, cx: 0.50, cy: 0.50, width: 0.1, height: 0.15)
    let left = IOSDetection(id: 111, score: 0.90, cx: 0.20, cy: 0.50, width: 0.1, height: 0.15)
    let phone = IOSDetection(id: 122, score: 0.99, cx: 0.50, cy: 0.50, width: 0.1, height: 0.15)
    var evidence = IOSConditionalSpeechEvidence()
    XCTAssertFalse(evidence.observe([chair,phone], at: 1, view: 1)[0].conditionalSpeechConfirmed)
    XCTAssertFalse(evidence.observe([chair,phone], at: 1, view: 1)[0].conditionalSpeechConfirmed)
    let confirmed = evidence.observe([chair,phone], at: 1.4, view: 1)
    XCTAssertTrue(confirmed[0].conditionalSpeechConfirmed)
    XCTAssertEqual(confirmed[0].conditionalSpeechScore, 0.90, accuracy: 0.0001)
    XCTAssertFalse(confirmed[1].conditionalSpeechConfirmed)
    XCTAssertFalse(evidence.observe([chair], at: 1.5, view: 2)[0].conditionalSpeechConfirmed)
    XCTAssertFalse(evidence.observe([left], at: 1.6, view: 2)[0].conditionalSpeechConfirmed)
    XCTAssertFalse(evidence.observe([chair], at: 1.8, view: 2)[0].conditionalSpeechConfirmed)
    XCTAssertFalse(evidence.observe([chair], at: 3, view: 2)[0].conditionalSpeechConfirmed)
    var sign = IOSDetection(id: 66, score: 0.9, cx: 0.5, cy: 0.5, width: 0.1, height: 0.1)
    sign.conditionalSpeechConfirmed = true
    let pictogram = IOSDetection(id: 20, score: 0.9, cx: 0.5, cy: 0.5, width: 0.1, height: 0.1)
    let merged = IOSCocoPolicy.suppressOverlappingConditionalSpeech([sign,pictogram])
    XCTAssertEqual(merged.map(\.id), [66,20])
    XCTAssertFalse(merged[0].conditionalSpeechConfirmed)
  }

  func testPilotRetentionCapPreservesCustomAndPriorityObjects() {
    let lowPriority: [IOSDetection] = (0..<100).map { i in
      IOSDetection(id: 122, score: 0.99, cx: Float32(i % 10) * 0.09 + 0.03,
        cy: Float32(i / 10) * 0.09 + 0.03, width: 0.01, height: 0.01)
    }
    let car = IOSDetection(id: 57, score: 0.7, cx: 0.5, cy: 0.5, width: 0.1, height: 0.1)
    let stairs = IOSDetection(id: 1, score: 0.4, cx: 0.5, cy: 0.5, width: 0.1, height: 0.1)
    let result = IOSYoloDecoder.nonMaximumSuppression(lowPriority + [car,stairs], iouThreshold: 0.45, maximum: 100, prioritizePilot: true)
    XCTAssertEqual(result.count, 100)
    XCTAssertTrue(result.contains { $0.id == 57 })
    XCTAssertTrue(result.contains { $0.id == 1 })
  }

  func testDualMergedSyntheticBicycleBarrierAndAdjacentPeopleRemainDistinct() {
    // This is a deterministic post-processing fixture, not model accuracy.
    let personLeft = IOSDetection(id: 6, score: 0.97, cx: 0.25, cy: 0.5, width: 0.20, height: 0.5)
    let personRight = IOSDetection(id: 6, score: 0.96, cx: 0.44, cy: 0.5, width: 0.20, height: 0.5)
    let duplicate = IOSDetection(id: 6, score: 0.75, cx: 0.26, cy: 0.5, width: 0.20, height: 0.5)
    let bicycle = IOSDetection(id: 11, score: 0.94, cx: 0.8, cy: 0.5, width: 0.2, height: 0.3)
    // Geometry overlaps the bicycle but a barrier is a separate class.
    let barrier = IOSDetection(id: 52, score: 0.89, cx: 0.8, cy: 0.5, width: 0.2, height: 0.3)
    let merged = IOSYoloDecoder.nonMaximumSuppression(
      [personLeft, personRight, duplicate, bicycle, barrier], iouThreshold: 0.45, maximum: 100)
    XCTAssertEqual(merged.map(\.id), [6, 6, 11, 52])
    XCTAssertEqual(merged.filter { $0.id == 6 }.map(\.cx), [0.25, 0.44])
  }

  func testPilotSanitizedAssetsLoadAndDecodeOnSimulator() throws {
    let base = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let synthetic = try gradientBuffer(width: 8, height: 6, fullRange: true)
    for spec in [IOSObjectModelContract.primary, IOSObjectModelContract.auxiliary] {
      let url = base.appendingPathComponent(spec.file)
      let manifestURL = url.deletingPathExtension().appendingPathExtension("json")
      let manifest = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
      let wire = try XCTUnwrap(manifest["tensorContract"] as? [String: Any])
      let ids = try XCTUnwrap(manifest["modelClassIds"] as? [Int])
      XCTAssertEqual(ids, spec.ids)
      XCTAssertThrowsError(try IOSObjectModel(path: url.path, ids: ids, threads: 2))
      let model = try IOSObjectModel(path: url.path, ids: ids, threads: 2, tensorContract: wire)
      XCTAssertEqual(model.inputSize, 640)
      XCTAssertEqual(model.modelClassCount, ids.count)
      XCTAssertEqual(model.anchorCount, 8400)
      XCTAssertFalse(model.transposed)
      let (prepared, output, decoded, candidates, ms) = try model.detect(synthetic, rotation: 90, threshold: 0.3)
      XCTAssertEqual(prepared.values.count, 640 * 640 * 3)
      XCTAssertEqual(output.count, (ids.count + 4) * 8400)
      XCTAssertTrue(output.allSatisfy { $0.isFinite })
      XCTAssertTrue(output.dropFirst(4 * 8400).allSatisfy { (0...1).contains($0) })
      XCTAssertTrue(candidates.allSatisfy { ids.contains($0.id) && $0.id >= 0 })
      print("F3_PILOT_NATIVE synthetic-only file=\(spec.file) output=\(output.count) decoded=\(decoded.detections.count) kept=\(candidates.count) ms=\(ms)")
    }
  }

  func testDualRouteFeedUsesExistingLeaseAndReportsActualCapabilities() throws {
    try exerciseSharedFeed(width: 8, height: 6)
  }

  func testSharedRouteObjectsOnFullSizeSyntheticCameraFrame() throws {
    try exerciseSharedFeed(width: 1280, height: 720)
  }

  private func exerciseSharedFeed(width: Int, height: Int) throws {
    let folder = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let ids = IOSObjectModelContract.primary.ids
    let driver = RouteTestDriver()
    func captureTime() -> CMTime { CMTime(seconds: ProcessInfo.processInfo.systemUptime, preferredTimescale: 1000000) }
    let plugin = RouteCameraPlugin(messenger: NavigationTestMessenger(),
      coordinator: CameraCoordinator(), driver: driver, authorization: { .authorized },
      now: captureTime, isActive: { true })
    var args = routeArgs(); args["trackWalking"] = true
    let started = expectation(description: "walking already active")
    plugin.handle(FlutterMethodCall(methodName: "start", arguments: args)) { _ in started.fulfill() }
    wait(for: [started], timeout: 3)
    let pixels = try gradientBuffer(width: width, height: height, fullRange: true)
    // Simulate a continuous preview (including during model initialization).
    func emitFrame() {
      let capture = captureTime()
      driver.frames[0](pixels, capture, capture)
    }
    emitFrame()
    let timer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { _ in emitFrame() }
    defer { timer.invalidate(); plugin.objectTimingProbe = nil }
    let fullSize = width == 1280
    // Same camera owner and real JPEG + Vision FeaturePrint both before and
    // during inference. A result here is evidence of processing, NOT place
    // recognition or safe navigation. Do not persist the synthetic images.
    let landmarkQueue = DispatchQueue(label: "hk.pathguide.test.landmark-comparison")
    func captureLandmark(_ phase: String, _ done: XCTestExpectation) {
      let start = ProcessInfo.processInfo.systemUptime
      plugin.handle(FlutterMethodCall(methodName: "captureKeyframe", arguments: self.routeArgs(request: phase))) { value in
        guard let reply = value as? [String: Any], reply["status"] as? String == "captured",
              let image = (reply["jpeg"] as? FlutterStandardTypedData)?.data,
              let w = reply["width"] as? Int, let h = reply["height"] as? Int,
              let header = reply["header"] as? [String: Any], let captured = header["capturedHostSeconds"] as? Double else {
          XCTFail("same route camera did not return a fresh landmark JPEG (\(phase))"); done.fulfill(); return
        }
        let jpegMs = (ProcessInfo.processInfo.systemUptime - start) * 1000
        landmarkQueue.async {
          do {
            let feature = try RouteLandmarkAnalyzer.analyze(jpeg: image, width: w, height: h, includeText: false)
            XCTAssertFalse(feature.feature.isEmpty)
            let age = (ProcessInfo.processInfo.systemUptime - captured) * 1000
            print("B66_LANDMARK phase=\(phase) jpegMs=\(jpegMs) captureToFeatureMs=\(age)")
            XCTAssertGreaterThanOrEqual(age, 0)
            XCTAssertLessThanOrEqual(age, 2000, "Do not turn an expired landmark into success")
          } catch { XCTFail("real Vision feature unavailable: \(error)") }
          done.fulfill()
        }
      }
    }
    var during: XCTestExpectation?
    if fullSize {
      let alone = expectation(description: "landmark on the leased camera without objects")
      captureLandmark("without-objects", alone)
      wait(for: [alone], timeout: 3)
      during = expectation(description: "landmark on the same lease during real inference")
    }
    var requestedConcurrent = false
    plugin.objectTimingProbe = { message in
      print("B66_SHARED_FEED \(width)x\(height) \(message)")
      if fullSize && message.hasPrefix("start seq=") {
        // Inference continues on its own queue. Do not suspend or fake it.
        DispatchQueue.main.async {
          if !requestedConcurrent, let during {
            requestedConcurrent = true
            captureLandmark("during-objects", during)
          }
        }
      }
    }
    args["model"] = folder.appendingPathComponent(IOSObjectModelContract.primary.file).path
    args["tensorContract"] = IOSObjectModelContract.primary.wire
    args["classIds"] = ids; args["threshold"] = 0.3; args["objectId"] = "pilot"
    args["dualTrialPaths"] = Dictionary(uniqueKeysWithValues: [IOSObjectModelContract.primary, .auxiliary].map {
      ($0.file, folder.appendingPathComponent($0.file).path)
    })
    let loaded = expectation(description: "actual dual loaded")
    plugin.handle(FlutterMethodCall(methodName: "startObjects", arguments: args)) { value in
      let reply = value as? [String: Any]
      XCTAssertEqual(reply?["loaded"] as? Bool, true)
      XCTAssertEqual(reply?["modelMode"] as? String, "dual_trial")
      XCTAssertEqual((reply?["supportedClassIds"] as? [Int])?.count, 98)
      loaded.fulfill()
    }
    wait(for: [loaded], timeout: 10)
    let event = expectation(description: "actual shared feed result")
    let secondGroup = fullSize ? expectation(description: "fresh auxiliary capability or fresh explicit primary-only evidence") : nil
    let primaryIDs = Set(IOSObjectModelContract.primary.ids)
    let auxiliaryIDs = Set(IOSObjectModelContract.auxiliary.ids)
    var gotResult = false, gotSecondGroup = false
    _ = plugin.onListen(withArguments: nil) { value in
      guard let result = value as? [String: Any], result["status"] as? String == "objects",
            let mode = result["modelMode"] as? String,
            let observed = result["observedClassIds"] as? [Int], !observed.isEmpty else { return }
      // A slow simulator may safely degrade; never report stale/partial groups
      // as full dual coverage. Either result must belong to the one lease.
      let actualSupported = Set(result["supportedClassIds"] as? [Int] ?? [])
      XCTAssertEqual(actualSupported, mode == "dual_trial" ? primaryIDs.union(auxiliaryIDs) :
        (mode == "dual_restricted" ? primaryIDs.union(IOS26RuntimeOutput.auxiliaryIds) : primaryIDs))
      let idsObserved = Set(observed)
      let supported = mode == "dual_trial"
        ? [primaryIDs, auxiliaryIDs, primaryIDs.union(auxiliaryIDs)].contains(idsObserved)
        : (mode == "dual_restricted" ? [primaryIDs,Set([6,11]),primaryIDs.union([6,11])].contains(idsObserved) :
           mode == "primary_only" && idsObserved == Set(ids))
      XCTAssertTrue(supported, "Count alone is not evidence of the advertised groups")
      XCTAssertNil(result["jpeg"])
      print("B66_OBSERVED \(width)x\(height) mode=\(mode) seq=\(result["sequence"] ?? -1) ids=\(idsObserved.sorted())")
      if !gotResult { gotResult = true; event.fulfill() }
      if !gotSecondGroup, let secondGroup,
         idsObserved.isSuperset(of: auxiliaryIDs) || (mode == "dual_restricted" && idsObserved.isSuperset(of: [6,11])) || mode == "primary_only" {
        gotSecondGroup = true
        secondGroup.fulfill()
      }
    }
    wait(for: [event] + [during, secondGroup].compactMap { $0 }, timeout: 10)
    timer.invalidate()
    XCTAssertEqual(driver.starts, 1)
    XCTAssertEqual(driver.stops, 0)
    plugin.handle(FlutterMethodCall(methodName: "stopObjects", arguments: args)) { _ in }
    stopRoute(plugin)
  }

  func testDualTrialMergesTwoFreshGroupsOnSameViewAndInvalidatesOldEvidence() throws {
    let folder = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let ids = IOSObjectModelContract.primary.ids
    let base = try IOSObjectModel.loadPrimary(path: folder.appendingPathComponent(IOSObjectModelContract.primary.file).path, ids: ids, threads: 2, contract: IOSObjectModelContract.primary.wire)
    let paths = Dictionary(uniqueKeysWithValues: [IOSObjectModelContract.primary, .auxiliary].map {
      ($0.file, folder.appendingPathComponent($0.file).path)
    })
    var now = 100.0
    let detector = IOSDualDetector(primary: base, auxiliaryPath: paths[IOSObjectModelContract.auxiliary.file], clock: { now })
    let pixels = try gradientBuffer(width: 8, height: 6, fullRange: true)
    _ = try XCTUnwrap(detector.infer(pixels, rotation: 90, threshold: 0.3,
      at: now, view: 1, thermal: .nominal))
    XCTAssertEqual((detector.metadata["observedClassIds"] as? [Int])?.count, 18)
    // Deterministic evidence timing; real CPU latency is measured separately.
    now += 0.2
    _ = try XCTUnwrap(detector.infer(pixels, rotation: 90, threshold: 0.3,
      at: now, view: 1, thermal: .nominal))
    XCTAssertEqual(Set(detector.metadata["observedClassIds"] as? [Int] ?? []), Set(detector.supportedIds))
    XCTAssertGreaterThan(detector.evidenceAgeMs, 120)
    XCTAssertLessThanOrEqual(detector.evidenceAgeMs, 850)
    detector.invalidate()
    XCTAssertEqual(detector.metadata["observedClassIds"] as? [Int], [])
    // Simulated clock only. Both actual bundled interpreters still execute.
    var work = 0.901, calls = [Int]()
    let slow = IOSDualDetector(primary: base, auxiliaryPath: paths[IOSObjectModelContract.auxiliary.file], clock: { now })
    slow.observeTimings { line in
      guard line.hasPrefix("model classes=") else { return }
      calls.append(line.hasPrefix("model classes=18 ") ? 18 : 80)
      now += work
    }
    func feed(_ t: Double) throws -> IOSDualDetector.Result? {
      now = t
      return try slow.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 1, thermal: .nominal)
    }
    for t in [200.0,202.0] { XCTAssertNil(try feed(t)) }
    XCTAssertEqual(slow.mode, "dual_trial")
    XCTAssertEqual(slow.metadata["observedClassIds"] as? [Int], [])
    work = 0.01; XCTAssertNotNil(try feed(204))
    // A healthy frame resets the decision streak, NOT the cooling score.
    XCTAssertNil(try feed(204.20)); XCTAssertNil(try feed(204.65))
    XCTAssertNotNil(try feed(204.67)); XCTAssertEqual(slow.mode, "dual_trial")
    work = 0.901
    for t in [207.0,209.0,211.0,213.0] { XCTAssertNil(try feed(t)) }
    XCTAssertEqual(slow.mode, "primary_only")
    XCTAssertEqual(slow.metadata["observedClassIds"] as? [Int], [])
    XCTAssertEqual(Set(slow.supportedIds), Set(ids))
    // Primary stays usable above the 700ms pressure mark if capture is fresh.
    work = 0.76
    for t in [215.0,217.0,219.0,221.0] {
      let primary = try XCTUnwrap(feed(t)); XCTAssertEqual(primary.1.count, 22*8400)
      XCTAssertEqual(calls.last,18); XCTAssertEqual(slow.mode,"primary_only")
    }
    // A noisy recovery probe is not published and cannot promote the badge.
    work = 0.01
    for t in [223.0,225.0,227.0,229.0] { XCTAssertNotNil(try feed(t)); XCTAssertEqual(calls.last,18) }
    work = 0.90; XCTAssertNil(try feed(231)); XCTAssertEqual(calls.last,80)
    XCTAssertEqual(slow.mode,"primary_only"); XCTAssertEqual(slow.metadata["observedClassIds"] as? [Int], [])
    work = 0.01
    for t in [233.0,235.0,237.0,239.0,241.0] { XCTAssertNotNil(try feed(t)); XCTAssertEqual(calls.last,18) }
    XCTAssertNil(try feed(243)); XCTAssertEqual(calls.last,80)
    XCTAssertEqual(slow.mode,"dual_restricted"); XCTAssertEqual(slow.metadata["observedClassIds"] as? [Int], [])
    XCTAssertNotNil(try feed(245)); XCTAssertEqual(calls.last,18)
    var limitedAux = 0
    for k in 1...20 {
      let t = 245 + Double(k) * 0.8
      let result = try feed(t)
      if slow.mode == "dual_restricted", calls.last == 80 {
        XCTAssertNotNil(result); limitedAux += 1
        XCTAssertTrue(Set(slow.metadata["observedClassIds"] as? [Int] ?? []).isSubset(of: Set(ids+[6,11])))
        XCTAssertTrue(Set(slow.metadata["observedClassIds"] as? [Int] ?? []).isSuperset(of: [6,11]))
      }
    }
    XCTAssertGreaterThanOrEqual(limitedAux,1)
    XCTAssertEqual(slow.mode,"dual_trial"); XCTAssertEqual(slow.supportedIds.count,98)
  }

  func testCriticalFallbackOnlyBypassesCoolingOnFirstTransition() throws {
    let folder = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let ids = IOSObjectModelContract.primary.ids
    let base = try IOSObjectModel.loadPrimary(path: folder.appendingPathComponent(IOSObjectModelContract.primary.file).path, ids: ids, threads: 2, contract: IOSObjectModelContract.primary.wire)
    let paths = Dictionary(uniqueKeysWithValues: [IOSObjectModelContract.primary, .auxiliary].map {
      ($0.file, folder.appendingPathComponent($0.file).path)
    })
    var now = 1.0
    let detector = IOSDualDetector(primary: base, auxiliaryPath: paths[IOSObjectModelContract.auxiliary.file], clock: { now })
    let pixels = try gradientBuffer(width: 8, height: 6, fullRange: true)
    XCTAssertNotNil(try detector.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 1, thermal: .nominal))
    var calls = 0; detector.observeTimings { if $0.hasPrefix("model classes=") { calls += 1 } }
    func feed(_ t: Double, _ h: ProcessInfo.ThermalState) throws -> IOSDualDetector.Result? {
      now = t; return try detector.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 1, thermal: h)
    }
    for t in [1.15,1.25,1.45,2.1,9.0] {
      XCTAssertNil(try feed(t,.critical)); XCTAssertEqual(detector.mode,"recognition_paused")
      XCTAssertEqual(detector.supportedIds,[]); XCTAssertEqual(detector.metadata["observedClassIds"] as? [Int],[])
    }
    XCTAssertEqual(calls,0)
    XCTAssertNil(try feed(10,.nominal)); XCTAssertNil(try feed(14.999,.nominal)); XCTAssertEqual(calls,0)
    XCTAssertNil(try feed(15.02,.nominal)); XCTAssertEqual(calls,1); XCTAssertEqual(detector.mode,"recognition_paused")
    XCTAssertNil(try feed(15.8,.nominal)); XCTAssertEqual(calls,2); XCTAssertEqual(detector.mode,"primary_only")
    XCTAssertEqual(detector.metadata["observedClassIds"] as? [Int],[])
    let primary = try XCTUnwrap(feed(16.6,.nominal)); XCTAssertEqual(primary.1.count,22*8400)
  }

  // Use the actual two bundled interpreters but drive the monotonic clock
  // through the timing probe; no claim about simulator or phone throughput.
  func testYOLO26InterruptedPressureAndBoundedCoolingDebt() throws {
    let folder = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let primary = IOSObjectModelContract.primary
    let base = try IOSObjectModel.loadPrimary(path: folder.appendingPathComponent(primary.file).path,
      ids: primary.ids, threads: 2, contract: primary.wire)
    let aux = folder.appendingPathComponent(IOSObjectModelContract.auxiliary.file).path
    let pixels = try gradientBuffer(width:8,height:6,fullRange:true)
    var time = 0.0, mainWork = 0.02, auxWork = 0.02
    func newDetector() -> IOSDualDetector {
      let d = IOSDualDetector(primary: base, auxiliaryPath: aux, clock: { time })
      d.observeTimings { line in
        if line.hasPrefix("model classes=18 ") { time += mainWork }
        if line.hasPrefix("model classes=80 ") { time += auxWork }
      }
      return d
    }
    func feed(_ d: IOSDualDetector, _ capture: Double) throws -> IOSDualDetector.Result? {
      time = capture
      return try d.infer(pixels, rotation:90,threshold:0.3,at:capture,view:1,thermal:.nominal)
    }

    let separated = newDetector()
    mainWork = 0.75; auxWork = 0.75
    for t in [0.0,10,20,30,40,50,60,70] { _ = try feed(separated,t) }
    XCTAssertEqual(separated.mode,"dual_trial","An idle camera gap is not sustained load.")

    let perModel = newDetector()
    mainWork = 0.02; auxWork = 0.76
    for k in 0..<8 { _ = try feed(perModel,80 + Double(k)*8) }
    XCTAssertEqual(perModel.mode,"dual_trial","Distant auxiliary observations do not form one streak.")

    let cooling = newDetector()
    var t = 150.0
    for _ in 0..<6 {
      mainWork = 0.75; auxWork = 0.75
      _ = try feed(cooling,t); t += 1.6
      _ = try feed(cooling,t); t += 1.6
      mainWork = 0.02; auxWork = 0.02
      _ = try feed(cooling,t); t += 1.6
      _ = try feed(cooling,t); t += 1.6
    }
    XCTAssertEqual(cooling.mode,"dual_trial")
    for _ in 0..<4 { XCTAssertNotNil(try feed(cooling,t)); t += 0.7 }
    XCTAssertNotNil(try feed(cooling,time+0.13),"Four healthy completions must repay bounded cooling.")
    XCTAssertEqual(cooling.mode,"dual_trial")

    let stalled = newDetector()
    mainWork = 3.2; auxWork = 0.02
    for t in [300.0,304,308,312] { XCTAssertNil(try feed(stalled,t)) }
    // The work itself lasted over the allowed inter-frame gap, but the next
    // primary invocation began promptly after each failed result.
    XCTAssertEqual(stalled.mode,"primary_only")
    XCTAssertEqual(stalled.metadata["observedClassIds"] as? [Int],[])
    for t in [316.0,320,324,328] { XCTAssertNil(try feed(stalled,t)) }
    XCTAssertEqual(stalled.mode,"recognition_paused")
    XCTAssertEqual(stalled.supportedIds,[])
  }

  func testG69DualFrameTimingChecksBothSidesOfEachBoundary() {
    func accepted(_ work: Double, _ gap: Double) -> Bool {
      let slow = DualFrameTiming.slow(work)
      return DualFrameTiming.fresh(work) &&
        gap >= DualFrameTiming.interval(dual: true, hot: false, overloaded: slow)
    }
    XCTAssertFalse(accepted(0.699999, 0.119999))
    XCTAssertTrue(accepted(0.699999, 0.120))
    XCTAssertTrue(accepted(0.700, 0.152))
    XCTAssertFalse(accepted(0.700001, 0.152))
    XCTAssertFalse(accepted(0.815, 0.649))
    XCTAssertTrue(accepted(0.815, 0.650))
    XCTAssertTrue(DualFrameTiming.fresh(0.850))
    XCTAssertFalse(DualFrameTiming.fresh(0.850001))
    XCTAssertFalse(DualFrameTiming.fresh(-0.000001))
  }

  func testG69ArchivedNineClassModelContractAndRealSyntheticInference() throws {
    let dir = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    // History remains in Git, not in the shipping app. Unknown cached legacy
    // paths also fail at the actual native method-channel loading boundary.
    let plugin = VisionPlugin(messenger: NavigationTestMessenger())
    for file in ["detector.json","detector.tflite","detector-hk9.json","detector-hk9.tflite"] {
      XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent(file).path))
    }
    let cache = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: cache) }
    let spec = IOSObjectModelContract.primary
    let valid = dir.appendingPathComponent(spec.file)
    let route = routePlugin(RouteTestDriver())
    var start = routeArgs(); start["trackWalking"] = true
    let started = expectation(description: "same route lease")
    route.handle(FlutterMethodCall(methodName:"start",arguments:start)) { _ in started.fulfill() }
    wait(for:[started],timeout:3)
    for file in ["detector.tflite", "detector-hk9.tflite", IOSObjectModelContract.auxiliary.file] {
      let alias = cache.appendingPathComponent(file)
      try FileManager.default.createSymbolicLink(at: alias,withDestinationURL: valid)
      XCTAssertTrue(FileManager.default.fileExists(atPath:alias.path)) // present, not a missing-file test
      let args: [String: Any] = ["model": alias.path,"classIds":spec.ids,"tensorContract":spec.wire]
      let refused: (Any?) -> Void = { raw in
        let reply = raw as? [String: Any]
        XCTAssertEqual(reply?["loaded"] as? Bool,false)
        XCTAssertEqual(reply?["modelMode"] as? String,"recognition_paused")
        XCTAssertEqual(reply?["supportedClassIds"] as? [Int],[])
      }
      let done = expectation(description: "reject nonprimary at vision entry")
      plugin.handle(FlutterMethodCall(methodName:"loadModel",arguments:args)) { refused($0); done.fulfill() }
      wait(for:[done],timeout:3)
      var routeLoad = start.merging(args) { _,new in new }; routeLoad["objectId"]="bad"; routeLoad["threshold"]=0.3
      let stopped = expectation(description:"reject same file at leased route entry")
      route.handle(FlutterMethodCall(methodName:"startObjects",arguments:routeLoad)) { refused($0); stopped.fulfill() }
      wait(for:[stopped],timeout:3)
      XCTAssertThrowsError(try IOSObjectModelContract.resolve(path:file, ids:spec.ids, wire:nil))
    }
    stopRoute(route)
  }

  func testDualTrialAlternatesAndFallsBackUsingBundledModels() throws {
    let folder = Bundle.main.bundleURL.appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models")
    let ids = IOSObjectModelContract.primary.ids
    let base = try IOSObjectModel.loadPrimary(path: folder.appendingPathComponent(IOSObjectModelContract.primary.file).path, ids: ids, threads: 2, contract: IOSObjectModelContract.primary.wire)
    let paths = Dictionary(uniqueKeysWithValues: [IOSObjectModelContract.primary, .auxiliary].map {
      ($0.file, folder.appendingPathComponent($0.file).path)
    })
    // Real bundled interpreters, controlled monotonic time. End at zero to
    // exercise the inclusive 650 ms boundary without epoch subtraction noise.
    var now = -0.815518
    let detector = IOSDualDetector(primary: base, auxiliaryPath: paths[IOSObjectModelContract.auxiliary.file], clock: { now })
    detector.observeTimings { measurement in
      if measurement.hasPrefix("model classes=18 ") { now = 0 }
    }
    XCTAssertEqual(detector.mode, "dual_trial")
    XCTAssertEqual(detector.supportedIds.count, 98)
    let pixels = try gradientBuffer(width: 8, height: 6, fullRange: true)
    let primaryCapture = now
    let a = try XCTUnwrap(detector.infer(pixels, rotation: 90, threshold: 0.3, at: primaryCapture, view: 1, thermal: .nominal))
    XCTAssertEqual(a.1.count, 22 * 8400)
    XCTAssertNil(try detector.infer(pixels, rotation: 90, threshold: 0.3, at: primaryCapture, view: 1, thermal: .nominal))
    now = 0.152053
    XCTAssertNil(try detector.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 2, thermal: .nominal))
    now = 0.64999
    XCTAssertNil(try detector.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 2, thermal: .nominal))
    now = 0.65
    let b = try XCTUnwrap(detector.infer(pixels, rotation: 90, threshold: 0.3,
      at: now, view: 2, thermal: .nominal))
    XCTAssertEqual(b.1.count, 84 * 8400)
    now += 0.01
    XCTAssertNil(try detector.infer(pixels, rotation: 90, threshold: 0.3, at: now, view: 3, thermal: .critical))
    XCTAssertEqual(detector.mode, "recognition_paused")
    XCTAssertEqual(detector.supportedIds, [])
    // Independent session and model in this fixture, just as after a real
    // release and re-entry. The first model still owns a probe that forces
    // its test clock to zero after inference.
    let primaryOnlyBase = try IOSObjectModel.loadPrimary(
      path: folder.appendingPathComponent(IOSObjectModelContract.primary.file).path,
      ids: ids, threads: 2, contract: IOSObjectModelContract.primary.wire)
    var primaryOnlyNow = 1.0
    let missing = IOSDualDetector(primary: primaryOnlyBase, auxiliaryPath: nil, clock: { primaryOnlyNow })
    missing.observeTimings { if $0.hasPrefix("model classes=18") { primaryOnlyNow += 0.01 } }
    XCTAssertEqual(missing.mode, "primary_only")
    let d = try XCTUnwrap(missing.infer(pixels, rotation: 90, threshold: 0.3,
      at: primaryOnlyNow, view: 1, thermal: .nominal))
    XCTAssertEqual(d.1.count, 22 * 8400)
    XCTAssertEqual(Set(missing.supportedIds), Set(ids))
    XCTAssertEqual(Set(missing.metadata["observedClassIds"] as? [Int] ?? []), Set(ids))
    XCTAssertGreaterThanOrEqual(primaryOnlyNow, 1.0)
    // If the remaining primary itself cannot deliver fresh data, do not use auxiliary-only output.
    missing.observeTimings { if $0.hasPrefix("model classes=18") { primaryOnlyNow += 0.91 } }
    for t in [4.0,6.0,8.0,10.0] {
      primaryOnlyNow=t
      XCTAssertNil(try missing.infer(pixels,rotation:90,threshold:0.3,at:primaryOnlyNow,view:1,thermal:.nominal))
    }
    XCTAssertEqual(missing.mode,"recognition_paused"); XCTAssertEqual(missing.supportedIds,[])
    XCTAssertEqual(missing.metadata["observedClassIds"] as? [Int],[])
  }

  func testBundledModelShape() throws {
    let modelURL = Bundle.main.bundleURL
      .appendingPathComponent("Frameworks/App.framework/flutter_assets/assets/models/yolo26s-pathguide.tflite")
    XCTAssertTrue(FileManager.default.fileExists(atPath: modelURL.path), "Flutter model asset missing")
    let interpreter = try TFLiteModelRunner(modelPath: modelURL.path, threadCount: 4)
    let manifestURL = modelURL.deletingPathExtension().appendingPathExtension("json")
    let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
    let classes = try XCTUnwrap(manifest["modelClassCount"] as? Int)
    let bytes = try Data(contentsOf: modelURL)
    XCTAssertEqual(bytes.count, manifest["bytes"] as? Int)
    XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), manifest["sha256"] as? String)
    XCTAssertEqual(interpreter.inputShape, [1, 3, 640, 640])
    XCTAssertEqual(interpreter.outputShape, [1, classes + 4, 8400])
    let output = try interpreter.invoke(input: [Float32](repeating: 114.0 / 255.0, count: 640 * 640 * 3))
    XCTAssertEqual(output.count, (classes + 4) * 8400)
    XCTAssertTrue(output.allSatisfy { $0.isFinite })
    XCTAssertTrue(output.dropFirst(4 * 8400).allSatisfy { $0 >= 0 && $0 <= 1 })
  }

  func testCameraPreprocessingSeparatesFullAndVideoRange() throws {
    func make(_ format: OSType) throws -> CVPixelBuffer {
      var value: CVPixelBuffer?
      XCTAssertEqual(CVPixelBufferCreate(nil, 4, 4, format, nil, &value), kCVReturnSuccess)
      let buffer = try XCTUnwrap(value)
      CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
        kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
      CVPixelBufferLockBaseAddress(buffer, [])
      for plane in 0..<2 {
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, plane))
        memset(base, plane == 0 ? 16 : 128,
          CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane))
      }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      return buffer
    }
    let full = try IOSFramePreprocessor.prepare(pixelBuffer: make(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange), inputSize: 4, rotationDegrees: 90)
    let video = try IOSFramePreprocessor.prepare(pixelBuffer: make(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), inputSize: 4, rotationDegrees: 90)
    XCTAssertTrue(full.values.allSatisfy { abs($0 - 16 / 255) < 0.00001 })
    XCTAssertTrue(video.values.allSatisfy { $0 == 0 })
  }

  private func gradientBuffer(width: Int, height: Int, fullRange: Bool) throws -> CVPixelBuffer {
    var value: CVPixelBuffer?
    let format = fullRange ? kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
      : kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
    XCTAssertEqual(CVPixelBufferCreate(nil, width, height, format, nil, &value), kCVReturnSuccess)
    let buffer = try XCTUnwrap(value)
    CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey,
      kCVImageBufferYCbCrMatrix_ITU_R_601_4, .shouldPropagate)
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    let y = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 0)).assumingMemoryBound(to: UInt8.self)
    for row in 0..<height {
      for col in 0..<width {
        y[row * CVPixelBufferGetBytesPerRowOfPlane(buffer, 0) + col] =
          UInt8(truncatingIfNeeded: (fullRange ? 0 : 16) + row * 20 + col * 10)
      }
    }
    let uv = try XCTUnwrap(CVPixelBufferGetBaseAddressOfPlane(buffer, 1))
    memset(uv, 128, CVPixelBufferGetBytesPerRowOfPlane(buffer, 1) * CVPixelBufferGetHeightOfPlane(buffer, 1))
    return buffer
  }

  func testCameraResizeUsesBilinearPixelCentresBeforeModelPacking() throws {
    for fullRange in [true, false] {
      // Half-pixel resize samples x/y=.5,2.5,...; the old nearest path
      // incorrectly selected x/y=0,2,... and returned zero for this pixel.
      let expectedByRotation: [Int: [Float32]] = [
        0: [15,35,55,75,55,75,95,115,95,115,135,155],
        90: [95,55,15,115,75,35,135,95,55,155,115,75],
        180: [155,135,115,95,115,95,75,55,75,55,35,15],
        270: [75,115,155,55,95,135,35,75,115,15,55,95],
      ]
      for rotation in [0, 90, 180, 270] {
        let prepared = try IOSFramePreprocessor.prepare(
          pixelBuffer: gradientBuffer(width: 8, height: 6, fullRange: fullRange),
          inputSize: 4, rotationDegrees: rotation)
        let portrait = rotation == 90 || rotation == 270
        XCTAssertEqual(prepared.scaledWidth, portrait ? 3 : 4)
        XCTAssertEqual(prepared.scaledHeight, portrait ? 4 : 3)
        let divisor: Float32 = fullRange ? 255 : 219
        let expected = try XCTUnwrap(expectedByRotation[rotation])
        for row in 0..<4 {
          for col in 0..<4 {
            let padding = row >= prepared.scaledHeight || col >= prepared.scaledWidth
            let value = padding ? Float32(114.0 / 255.0) : expected[row * prepared.scaledWidth + col] / divisor
            for channel in 0..<3 {
              XCTAssertEqual(prepared.values[(row * 4 + col) * 3 + channel], value, accuracy: 0.00001)
            }
          }
        }
      }
    }
  }

  func testLetterboxRoundsDimensionsAndRejectsUnsupportedRotation() throws {
    let buffer = try gradientBuffer(width: 10, height: 8, fullRange: true)
    let prepared = try IOSFramePreprocessor.prepare(pixelBuffer: buffer, inputSize: 6, rotationDegrees: 0)
    XCTAssertEqual(prepared.scaledWidth, 6)
    XCTAssertEqual(prepared.scaledHeight, 5) // 8 * .6 = 4.8, not four rows.
    XCTAssertEqual(prepared.padY, 0)
    XCTAssertTrue(prepared.values.suffix(18).allSatisfy { abs($0 - 114 / 255) < 0.00001 })
    XCTAssertThrowsError(try IOSFramePreprocessor.prepare(pixelBuffer: buffer, inputSize: 6, rotationDegrees: 45))
  }

}

private final class RouteTestDriver: RouteCaptureDriving {
  var previewSession: AVCaptureSession?
  var starts = 0
  var stops = 0
  var frames: [(CVPixelBuffer, CMTime, CMTime?) -> Void] = []
  var onStop: (() -> Void)?
  func start(frame: @escaping (CVPixelBuffer, CMTime, CMTime?) -> Void) throws -> Bool {
    starts += 1; frames.append(frame); return true
  }
  func stop() { stops += 1; onStop?() }
}

private final class RouteTestScheduler: CameraTimeoutScheduler {
  private final class Token: CameraTimerToken {
    var cancelled = false
    let callback: () -> Void
    init(_ callback: @escaping () -> Void) { self.callback = callback }
    func cancel() { cancelled = true }
  }
  private var token: Token?
  func schedule(after seconds: TimeInterval, _ callback: @escaping () -> Void) -> CameraTimerToken {
    let next = Token(callback); token = next; return next
  }
  func fire() { if let token, !token.cancelled { token.callback() } }
}

private final class NavigationTestMessenger: NSObject, FlutterBinaryMessenger {
  func send(onChannel channel: String, message: Data?) {}
  func send(onChannel channel: String, message: Data?, binaryReply callback: FlutterBinaryReply?) {}
  func setMessageHandlerOnChannel(
    _ channel: String, binaryMessageHandler handler: FlutterBinaryMessageHandler?
  ) -> FlutterBinaryMessengerConnection { 1 }
  func cleanUpConnection(_ connection: FlutterBinaryMessengerConnection) {}
}

private final class NavigationTestLocationManager: CLLocationManager {
  var status: CLAuthorizationStatus = .authorizedWhenInUse
  var accuracy: CLAccuracyAuthorization = .fullAccuracy
  var starts = 0, stops = 0, authorizationRequests = 0

  // This receiver already fakes start/stop and authorization; it must also
  // model the automatic-pause control. Core Location's simulator getter can
  // report false even after a true setter while no real receiver is running.
  // Keep the requested policy so tests verify every production setter call,
  // still exercise the real SDK setter, and expose the SDK readback separately.
  private var requestedAutomaticPause = false
  override var pausesLocationUpdatesAutomatically: Bool {
    get { requestedAutomaticPause }
    set {
      requestedAutomaticPause = newValue
      super.pausesLocationUpdatesAutomatically = newValue
      let sdkValue = super.pausesLocationUpdatesAutomatically
      if sdkValue != newValue {
        print("NavigationTestLocationManager: requested automatic pause=\(newValue), SDK readback=\(sdkValue) (synthetic receiver)")
      }
    }
  }
  override var authorizationStatus: CLAuthorizationStatus { status }
  override var accuracyAuthorization: CLAccuracyAuthorization { accuracy }
  override func requestWhenInUseAuthorization() { authorizationRequests += 1 }
  override func startUpdatingLocation() { starts += 1 }
  override func stopUpdatingLocation() { stops += 1 }
}


extension RunnerTests {
  func testMallLandmarkTransportRetains64NativeCapAndSameQueryAcrossBatches() throws {
    let plugin = RouteLandmarkPlugin()
    let jpeg = RouteLandmarkProbe.fixtureJPEG()
    let analysis = try RouteLandmarkAnalyzer.analyze(jpeg: jpeg, width: 320, height: 240,
      includeText: false, cancelled: { false }, publish: { _ in })
    let query = FlutterStandardTypedData(bytes: analysis.feature)
    let hash = SHA256.hash(data: analysis.feature).map { String(format: "%02x", $0) }.joined()
    func compare(_ id: String, count: Int, valid: Bool) {
      let done = expectation(description: id)
      plugin.handle(FlutterMethodCall(methodName: "compare", arguments: [
        "requestId": id, "inputSha": hash, "query": query,
        "references": Array(repeating: query, count: count),
        "featureRevision": RouteLandmarkAnalyzer.featureRevision,
        "preprocessRevision": RouteLandmarkAnalyzer.preprocessRevision
      ])) { value in
        let reply = value as? [String: Any]
        XCTAssertEqual(reply?["requestId"] as? String, id)
        XCTAssertEqual(reply?["inputSha"] as? String, hash)
        XCTAssertEqual(reply?["status"] as? String, valid ? "ok" : "invalid")
        if valid {
          let distances = reply?["distances"] as? [Double]
          XCTAssertEqual(distances?.count, count)
          XCTAssertTrue(distances?.allSatisfy { $0.isFinite && $0 >= 0 } == true)
        } else {
          XCTAssertNil(reply?["distances"])
        }
        done.fulfill()
      }
      wait(for: [done], timeout: 15)
    }
    // Native still limits one operation to 64. Mall's Dart aggregator
    // must consume both complete batches of the exact same query feature.
    compare("first-64", count: 64, valid: true)
    compare("second-64", count: 64, valid: true)
    compare("non-mall-65", count: 65, valid: false)
  }

  func testLandmarkChannelBindsIdentityAndRejectsInvalidHash() {
    let plugin = RouteLandmarkPlugin()
    let done = expectation(description: "invalid image hash replied")
    plugin.handle(FlutterMethodCall(methodName: "analyze", arguments: [
      "requestId": "hash-check", "inputSha": "wrong", "jpeg": FlutterStandardTypedData(bytes: Data([1])),
      "width": 1, "height": 1,
      "featureRevision": RouteLandmarkAnalyzer.featureRevision,
      "preprocessRevision": RouteLandmarkAnalyzer.preprocessRevision])) { value in
      let reply = value as? [String: Any]
      XCTAssertEqual(reply?["requestId"] as? String, "hash-check")
      XCTAssertEqual(reply?["status"] as? String, "invalid")
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
  }
  func testLandmarkChannelSingleFlightAndExactCancellation() {
    let plugin = RouteLandmarkPlugin()
    let jpeg = RouteLandmarkProbe.fixtureJPEG()
    let args: [String: Any] = ["requestId": "first", "inputSha": SHA256.hash(data: jpeg).map { String(format: "%02x", $0) }.joined(),
      "jpeg": FlutterStandardTypedData(bytes: jpeg), "width": 320, "height": 240,
      "featureRevision": RouteLandmarkAnalyzer.featureRevision, "preprocessRevision": RouteLandmarkAnalyzer.preprocessRevision]
    let done = expectation(description: "cancelled analysis drained")
    plugin.handle(FlutterMethodCall(methodName: "analyze", arguments: args)) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "cancelled")
      done.fulfill()
    }
    plugin.handle(FlutterMethodCall(methodName: "cancel", arguments: ["requestId": "other"])) { _ in }
    plugin.handle(FlutterMethodCall(methodName: "analyze", arguments: args)) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "busy")
    }
    plugin.handle(FlutterMethodCall(methodName: "cancel", arguments: ["requestId": "first"])) { _ in }
    plugin.handle(FlutterMethodCall(methodName: "analyze", arguments: args)) { value in
      XCTAssertEqual((value as? [String: Any])?["status"] as? String, "busy")
    }
    wait(for: [done], timeout: 10)
  }
}

extension RunnerTests {
  func testG72CameraFacingWindowWithdrawsOldSensorEvidenceAndRequiresNewStableWindow() {
    var watch = CameraFacingWatchWindow(startedAt: 10)
    func sample(_ t: Double, _ degrees: Double = 90, calibrated: Bool = true,
                still: Bool = true, age: Double = 0, upright: Bool = true) -> Double? {
      let a = degrees * .pi / 180
      let matrix = CMRotationMatrix(m11: -sin(a), m12: -cos(a), m13: 0,
                                    m21: 0, m22: 0, m23: 1,
                                    m31: -cos(a), m32: sin(a), m33: 0)
      return watch.add(matrix: matrix, gravity: CMAcceleration(x: 0, y: upright ? -1 : 0, z: 0),
                       calibrated: calibrated, still: still, time: t, now: t + age)
    }
    XCTAssertNil(sample(9.99)) // captured before this request
    for i in 0...5 { XCTAssertNil(sample(10 + Double(i) / 10)) }
    XCTAssertEqual(sample(10.7) ?? -1, 90, accuracy: 0.001)
    XCTAssertNil(sample(10.7)) // duplicate withdraws rather than renewing
    XCTAssertNil(sample(10.69)) // out of order
    for i in 8...13 { XCTAssertNil(sample(10 + Double(i) / 10)) }
    XCTAssertEqual(sample(11.5) ?? -1, 90, accuracy: 0.001)
    XCTAssertNil(sample(11.6, 180)) // camera actually turned, no new GPS required
    XCTAssertNil(sample(11.7, 180, still: false))
    XCTAssertNil(sample(11.8, 180, calibrated: false))
    XCTAssertNil(sample(11.9, 180, upright: false))
    XCTAssertNil(sample(12, 180, age: 0.301))
    XCTAssertNil(sample(12.1, 180, age: -0.001))
    XCTAssertNil(sample(.nan, 180))
    for i in 2...7 { XCTAssertNil(sample(12 + Double(i) / 10, 180)) }
    XCTAssertEqual(sample(12.9, 180) ?? -1, 180, accuracy: 0.001)
  }

  func testG72NativeGPSWirePreservesCourseAccuracyWithoutManufacturingCourse() throws {
    let manager = NavigationTestLocationManager()
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true }, isForeground: { true })
    var values: [[String: Any]] = []
    let owner = ["navigationSession": "gps-g72-course"]
    XCTAssertNil(plugin.onListen(withArguments: owner, eventSink: {
      if let row = $0 as? [String: Any] { values.append(row) }
    }))
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: owner),
                  result: { XCTAssertNil($0) })
    func emit(course: Double, error: Double, speed: Double) {
      let sample = CLLocation(coordinate: CLLocationCoordinate2D(latitude: 22.3, longitude: 114.2),
                              altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5,
                              course: course, courseAccuracy: error, speed: speed, speedAccuracy: 0.2,
                              timestamp: Date())
      plugin.locationManager(manager, didUpdateLocations: [sample])
    }
    emit(course: 90, error: 6, speed: 1.4)
    XCTAssertEqual(values.last?["course"] as? Double, 90)
    XCTAssertEqual(values.last?["courseAccuracy"] as? Double, 6)
    emit(course: 90, error: -1, speed: 1.4)
    XCTAssertEqual(values.last?["course"] as? Double, 90)
    XCTAssertNil(values.last?["courseAccuracy"])
    emit(course: 90, error: 25, speed: 1.4)
    XCTAssertEqual(values.last?["courseAccuracy"] as? Double, 25, "Carry actual uncertainty, not a fabricated smaller error")
    emit(course: 90, error: 2, speed: 0)
    XCTAssertNil(values.last?["course"])
    XCTAssertNil(values.last?["courseAccuracy"])
    XCTAssertEqual(values.last?["speed"] as? Double, 0)
    _ = plugin.onCancel(withArguments: owner)
  }

  func testG72CameraFacingRequestsRequireCurrentOrdinaryOwnerAndForegroundPrecision() {
    let manager = NavigationTestLocationManager()
    var foreground = true
    let plugin = NavigationPlugin(messenger: NavigationTestMessenger(), locationManager: manager,
                                  locationServicesEnabled: { true }, isForeground: { foreground })
    let oldOwner = ["navigationSession": "gps-old"]
    let owner = ["navigationSession": "gps-new"]
    let request = ["navigationSession": "gps-new", "requestId": "facing-1"]
    var emitted = 0
    XCTAssertEqual(plugin.onFacingListen(request, events: { _ in emitted += 1 })?.code, "facing_unavailable")
    XCTAssertNil(plugin.onListen(withArguments: owner, eventSink: { _ in }))
    plugin.handle(FlutterMethodCall(methodName: "startLocation", arguments: owner),
                  result: { XCTAssertNil($0) })
    XCTAssertEqual(plugin.onFacingListen(["navigationSession": "gps-old", "requestId": "facing-1"],
                                         events: { _ in emitted += 1 })?.code, "facing_unavailable")
    XCTAssertEqual(plugin.onFacingListen(owner, events: { _ in emitted += 1 })?.code, "facing_unavailable")
    XCTAssertEqual(emitted, 0)
    foreground = false
    XCTAssertEqual(plugin.onFacingListen(request, events: { _ in emitted += 1 })?.code, "facing_unavailable")
    foreground = true
    manager.accuracy = .reducedAccuracy
    XCTAssertEqual(plugin.onFacingListen(request, events: { _ in emitted += 1 })?.code, "facing_unavailable")
    manager.accuracy = .fullAccuracy
    // Correct owner can request the sensor. Simulator motion unavailability
    // is legal and returns withdrawal/end; neither case creates a GPS fix.
    XCTAssertNil(plugin.onFacingListen(request, events: { _ in emitted += 1 }))
    plugin.onFacingCancel(["navigationSession": "gps-old", "requestId": "facing-1"])
    plugin.onFacingCancel(request)
    _ = plugin.onCancel(withArguments: oldOwner)
    XCTAssertEqual(manager.stops, 0)
    _ = plugin.onCancel(withArguments: owner)
    XCTAssertGreaterThan(manager.stops, 0)
  }
}
