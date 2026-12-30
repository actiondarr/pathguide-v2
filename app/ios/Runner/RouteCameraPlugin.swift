import ARKit
import AVFoundation
import CoreImage
import CoreMotion
import CryptoKit
import Flutter
import ImageIO
import UIKit

/// Camera-only source. Driver start/stop run on the plugin's serial session
/// queue; frames never queue work on main or initialize a model/AR session.
protocol RouteCaptureDriving: AnyObject {
  var previewSession: AVCaptureSession? { get }
  func start(frame: @escaping (CVPixelBuffer, CMTime, CMTime?) -> Void) throws -> Bool
  func stop()
}

private final class RouteFrameReceiver: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
  let deliver: (CVPixelBuffer, CMTime, CMTime?) -> Void
  let clock: () -> CMClock?
  init(clock: @escaping () -> CMClock?, deliver: @escaping (CVPixelBuffer, CMTime, CMTime?) -> Void) {
    self.clock = clock
    self.deliver = deliver
  }
  func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer,
                     from connection: AVCaptureConnection) {
    guard CMSampleBufferDataIsReady(sample), let pixels = CMSampleBufferGetImageBuffer(sample) else { return }
    let pts = CMSampleBufferGetPresentationTimeStamp(sample)
    let mapped = clock().map { CMSyncConvertTime(pts, from: $0, to: CMClockGetHostTimeClock()) }
    deliver(pixels, pts, mapped)
  }
}

final class AVRouteCaptureDriver: RouteCaptureDriving {
  let captureSession = AVCaptureSession()
  var previewSession: AVCaptureSession? { captureSession }
  private let frames = DispatchQueue(label: "hk.pathguide.route-camera.frames")
  private var receiver: RouteFrameReceiver?
  private let preset: AVCaptureSession.Preset

  init(preset: AVCaptureSession.Preset = .hd1280x720) {
    self.preset = preset
  }

  func start(frame: @escaping (CVPixelBuffer, CMTime, CMTime?) -> Void) throws -> Bool {
    try configure(frame: frame)
    captureSession.startRunning()
    return captureSession.isRunning
  }

  private func configure(frame: @escaping (CVPixelBuffer, CMTime, CMTime?) -> Void) throws {
    captureSession.beginConfiguration()
    defer { captureSession.commitConfiguration() }
    for output in captureSession.outputs { captureSession.removeOutput(output) }
    for input in captureSession.inputs { captureSession.removeInput(input) }
    captureSession.sessionPreset = captureSession.canSetSessionPreset(preset) ? preset : .hd1280x720
    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
      throw RouteCameraError.unavailable
    }
    let input = try AVCaptureDeviceInput(device: camera)
    guard captureSession.canAddInput(input) else { throw RouteCameraError.unavailable }
    captureSession.addInput(input)
    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
      Int(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange)]
    let receiver = RouteFrameReceiver(clock: { [weak self] in
      guard let self else { return nil }
      if #available(iOS 15.4, *) { return self.captureSession.synchronizationClock }
      return self.captureSession.masterClock
    }, deliver: frame)
    self.receiver = receiver
    output.setSampleBufferDelegate(receiver, queue: frames)
    guard captureSession.canAddOutput(output) else { throw RouteCameraError.unavailable }
    captureSession.addOutput(output)
    if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
      connection.videoOrientation = .landscapeRight
      if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
    }
  }

  // Called on the owning camera's serial session queue only.
  var hasTorch: Bool {
    captureSession.inputs.compactMap { ($0 as? AVCaptureDeviceInput)?.device }
      .contains { $0.hasTorch && $0.isTorchAvailable }
  }

  @discardableResult
  func setTorch(_ enabled: Bool) -> Bool {
    guard let device = captureSession.inputs.compactMap({ ($0 as? AVCaptureDeviceInput)?.device })
      .first(where: { $0.hasTorch && $0.isTorchAvailable }) else { return false }
    let mode: AVCaptureDevice.TorchMode = enabled ? .on : .off
    guard device.isTorchModeSupported(mode) else { return false }
    do {
      try device.lockForConfiguration()
      defer { device.unlockForConfiguration() }
      device.torchMode = mode
      return device.torchMode == mode
    } catch { return false }
  }

  func stop() {
    setTorch(false)
    if captureSession.isRunning { captureSession.stopRunning() }
    for output in captureSession.outputs {
      (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
    }
    frames.sync {} // No old delegate callback survives the stop acknowledgment.
    captureSession.beginConfiguration()
    for output in captureSession.outputs { captureSession.removeOutput(output) }
    for input in captureSession.inputs { captureSession.removeInput(input) }
    captureSession.commitConfiguration()
    receiver = nil
  }
}

enum RouteCameraError: Error { case unavailable, encoding }

struct RouteCaptureContext {
  let requestID: String
  let session: String
  let generation: Int
  let routeID: String
  let routeVersion: Int
  let epoch = UUID()
}

struct RouteCameraFrame {
  let pixels: CVPixelBuffer
  let context: RouteCaptureContext
  let sequence: Int64
  let pts: CMTime
  let hostTime: CMTime?
  let rotation: Int
  var health: String? = nil
  var viewEpoch: Int64 = 0

  func header(requestID: String, now: CMTime) -> [String: Any] {
    let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
    let portrait = rotation == 90 || rotation == 270
    var result: [String: Any] = [
      "requestId": requestID, "startRequestId": context.requestID,
      "session": context.session, "generation": context.generation,
      "routeId": context.routeID, "routeVersion": context.routeVersion,
      "sequence": sequence, "captureClockId": "avcapture-session-\(context.epoch.uuidString)",
      "clockEpoch": context.epoch.uuidString, "rawTimestampValue": pts.value,
      "rawTimestampTimescale": pts.timescale, "rawTimestampEpoch": pts.epoch,
      "source": "avfoundation-back-wide", "profile": "route-camera-engineering-v1",
      "rawWidth": width, "rawHeight": height, "uprightWidth": portrait ? height : width,
      "uprightHeight": portrait ? width : height, "rotationDegrees": rotation,
      "mirrored": false, "clockMapping": "unknown", "walkingValidated": false,
      "viewEpoch": viewEpoch,
    ]
    if pts.isNumeric, let hostTime, hostTime.isNumeric, now.isNumeric,
       hostTime.epoch == now.epoch {
      let captured = CMTimeGetSeconds(hostTime), current = CMTimeGetSeconds(now)
      if captured.isFinite, current.isFinite {
        result["clockMapping"] = "coremedia-host"
        result["capturedHostSeconds"] = captured
        result["nativeNowHostSeconds"] = current
        result["ageMs"] = (current - captured) * 1000
      }
    }
    if let health { result["cameraHealth"] = health }
    return result
  }
}

/// One latest buffer, protected without dispatching a main-queue task per frame.
final class RouteFrameMailbox {
  private let lock = NSLock()
  private var context: RouteCaptureContext?
  private var latest: RouteCameraFrame?
  private var sequence: Int64 = 0
  private var rotation = 90
  private var healthMonitor: CameraViewHealthMonitor?

  func activate(_ context: RouteCaptureContext, monitorHealth: Bool = false) {
    lock.lock(); defer { lock.unlock() }
    self.context = context; latest = nil; sequence = 0; rotation = 90
    healthMonitor = monitorHealth ? CameraViewHealthMonitor() : nil
  }
  func invalidate() {
    lock.lock(); defer { lock.unlock() }
    context = nil; latest = nil; healthMonitor = nil
  }
  func orient(_ rotation: Int) {
    lock.lock(); defer { lock.unlock() }
    if self.rotation != rotation { self.rotation = rotation; latest = nil }
  }
  func put(_ pixels: CVPixelBuffer, pts: CMTime, hostTime: CMTime?, epoch: UUID) {
    lock.lock(); defer { lock.unlock() }
    guard let context, context.epoch == epoch else { return }
    sequence += 1
    let health = healthMonitor?.sample(pixels)
    latest = RouteCameraFrame(pixels: pixels, context: context, sequence: sequence,
      pts: pts, hostTime: hostTime, rotation: rotation, health: health,
      viewEpoch: healthMonitor?.viewEpoch ?? -sequence)
  }
  func snapshot(epoch: UUID) -> RouteCameraFrame? {
    lock.lock(); defer { lock.unlock() }
    guard context?.epoch == epoch else { return nil }
    return latest
  }
  var currentEpoch: UUID? {
    lock.lock(); defer { lock.unlock() }
    return context?.epoch
  }
}

struct RouteEncodedKeyframe {
  let data: Data
  let width: Int
  let height: Int
}

enum RouteKeyframeEncoder {
  static let maxSide = 1280
  static let maxBytes = 512 * 1024
  static func encode(_ frame: RouteCameraFrame) throws -> RouteEncodedKeyframe {
    let orientation: CGImagePropertyOrientation
    switch frame.rotation {
    case 0: orientation = .up
    case 90: orientation = .right
    case 180: orientation = .down
    case 270: orientation = .left
    default: throw RouteCameraError.encoding
    }
    let image = CIImage(cvPixelBuffer: frame.pixels).oriented(orientation)
    let factor = min(1, Double(maxSide) / max(image.extent.width, image.extent.height))
    let resized = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
    let context = CIContext(options: [.cacheIntermediates: false])
    guard let cg = context.createCGImage(resized, from: resized.extent),
      cg.width > 0, cg.height > 0, max(cg.width, cg.height) <= maxSide else {
      throw RouteCameraError.encoding
    }
    // At most three bounded attempts; never save a temporary file or video.
    for quality in [0.8, 0.6, 0.4] {
      if let bytes = UIImage(cgImage: cg).jpegData(compressionQuality: quality), bytes.count <= maxBytes {
        return RouteEncodedKeyframe(data: bytes, width: cg.width, height: cg.height)
      }
    }
    throw RouteCameraError.encoding
  }
}

/// Sample times use the same host clock as the camera. Gaps and motion break
/// the interval, and a frame can only use observations at or before exposure.
struct MallStillnessWindow {
  private var lastTime: Double?
  private var quietSince: Double?
  private var samples: [(time: Double, quiet: Bool)] = []

  mutating func add(time: Double, accelerationSquared: Double, rotationSquared: Double) {
    guard time.isFinite, time >= 0, lastTime.map({ time > $0 }) ?? true else { return }
    if let lastTime, time - lastTime > 0.3 { quietSince = nil }
    lastTime = time
    // Engineering thresholds for the chest-mounted pilot.
    let quiet = (0..<(0.04 * 0.04)).contains(accelerationSquared)
      && (0..<(0.1 * 0.1)).contains(rotationSquared)
    quietSince = quiet ? (quietSince ?? time) : nil
    samples.append((time, quietSince.map { time - $0 >= 1.5 } ?? false))
    if samples.count > 30 { samples.removeFirst() }
  }

  func stationarySample(at captured: Double) -> Double? {
    guard let sample = samples.last(where: { $0.time <= captured }),
      captured - sample.time <= 0.3, sample.quiet else { return nil }
    return sample.time
  }
}

/// Cumulative steps from this explicitly started session. The last few
/// samples are timestamped on the same host clock as the camera frames.
private final class RouteWalkingSamples {
  private let pedometer = CMPedometer()
  private let motion = CMMotionManager()
  private var stillness = MallStillnessWindow()
  private let started = CMClockGetTime(CMClockGetHostTimeClock()).seconds
  private var samples: [(time: Double, steps: Int)] = []
  private var active = true

  init() {
    guard CMPedometer.isStepCountingAvailable() else { return }
    if motion.isDeviceMotionAvailable {
      motion.deviceMotionUpdateInterval = 0.1
      motion.startDeviceMotionUpdates(to: .main) { [weak self] value, _ in
        guard let self, self.active, let value else { return }
        let t = value.timestamp, a = value.userAcceleration, r = value.rotationRate
        guard t >= self.started else { return }
        self.stillness.add(time: t,
          accelerationSquared: a.x * a.x + a.y * a.y + a.z * a.z,
          rotationSquared: r.x * r.x + r.y * r.y + r.z * r.z)
      }
    }
    pedometer.startUpdates(from: Date()) { [weak self] data, _ in
      guard let data else { return }
      let delay = Date().timeIntervalSince(data.endDate)
      guard delay.isFinite, (0...4).contains(delay) else { return }
      let time = CMClockGetTime(CMClockGetHostTimeClock()).seconds - delay
      let steps = data.numberOfSteps.intValue
      DispatchQueue.main.async {
        guard let self, self.active, time >= self.started, steps >= 0,
          self.samples.last.map({ $0.time < time && $0.steps <= steps }) ?? true else { return }
        self.samples.append((time, steps))
        if self.samples.count > 16 { self.samples.removeFirst() }
      }
    }
  }

  var status: String {
    guard CMPedometer.isStepCountingAvailable() else { return "unavailable" }
    switch CMPedometer.authorizationStatus() {
    case .authorized: return "available"
    case .denied, .restricted: return "denied"
    default: return "pending"
    }
  }

  func steps(at captured: Double) -> Int? {
    guard status == "available", captured >= started else { return nil }
    if let sample = samples.last(where: { $0.time <= captured }) {
      return captured - sample.time <= 4 ? sample.steps : nil
    }
    return samples.isEmpty && captured - started <= 4 ? 0 : nil
  }

  func stationarySample(at captured: Double) -> Double? {
    status == "available" ? stillness.stationarySample(at: captured) : nil
  }

  func stop() {
    active = false
    samples.removeAll()
    motion.stopDeviceMotionUpdates()
    stillness = MallStillnessWindow()
    pedometer.stopUpdates()
  }
}

/// One low-priority consumer of the existing mailbox. Never owns a camera.
/// Schedule the next read only after delivery, so slow inference cannot build a queue.
final class RouteObjectTask {
  typealias Detect = (CVPixelBuffer, Int) throws -> ([IOSDetection], Double)
  typealias Load = (String, [Int], Float, [String: Any]?) throws -> (Int, Int, Detect)
  static func load(path: String, ids: [Int], threshold: Float, tensorContract: [String: Any]? = nil) throws -> (Int, Int, Detect) {
    let model = try IOSObjectModel.loadPrimary(path: path, ids: ids, threads: 2, contract: tensorContract)
    return (model.modelClassCount, model.inputSize, { pixels, rotation in
      let (_, _, _, boxes, ms) = try model.detect(pixels, rotation: rotation, threshold: threshold)
      return (boxes, ms)
    })
  }
  let id: String
  let epoch: UUID
  var lastSequence: Int64
  var dual: IOSDualDetector?
  var lastViewEpoch: Int64?
  init(id: String, epoch: UUID, after sequence: Int64) {
    self.id = id; self.epoch = epoch; lastSequence = sequence
  }
}

final class RouteCameraPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private let methods: FlutterMethodChannel
  private let events: FlutterEventChannel
  private let coordinator: CameraCoordinator
  private let driver: RouteCaptureDriving
  private let authorization: () -> AVAuthorizationStatus
  private let requestPermission: (@escaping (Bool) -> Void) -> Void
  private let capabilities: () -> [String: Any]
  private let now: () -> CMTime
  private let encoder: (RouteCameraFrame) throws -> RouteEncodedKeyframe
  private let isActive: () -> Bool
  private let sessionQueue = DispatchQueue(label: "hk.pathguide.route-camera.session")
  private let imageQueue = DispatchQueue(label: "hk.pathguide.route-camera.jpeg", qos: .userInitiated)
  private let mailbox = RouteFrameMailbox()
  // This is a live camera consumer with a strict capture-to-result deadline,
  // not deferrable background work. Use regular QoS, below userInitiated
  // landmark JPEG work. One in-flight task, thermal pacing and expiry stay
  // mandatory. Never make camera capture or navigation wait for inference.
  private let objectQueue = DispatchQueue(label: "hk.pathguide.route.objects", qos: .default)
  // Optional local diagnostic observer. Never contains images, boxes, locations or route IDs.
  var objectTimingProbe: ((String) -> Void)?
  private let loadObjects: RouteObjectTask.Load?
  private var objects: RouteObjectTask?
  private let sceneQueue = DispatchQueue(label: "hk.pathguide.route.scene", qos: .utility)
  private let sceneMotion = CMMotionManager()
  private var sceneToken: UUID?
  private var sceneEncoding = false
  private var sceneSequence: Int64 = 0

  private var walkingRequested = false
  private var access: CameraLeaseClient?
  private var context: RouteCaptureContext?
  private var state = "stopped"
  private var sink: FlutterEventSink?
  private var subscriber: String?
  private var pending: (id: String, token: UUID, reply: CameraOnceReply<Any?>)?
  // Remains busy through cancellation until the old encoder actually drains.
  private var encodingToken: UUID?
  private weak var preview: RouteCameraPreviewView?
  private var walking: RouteWalkingSamples?
  static let maxAgeMs = 1000.0 // Capture-only engineering profile, not a walking threshold.

  init(messenger: FlutterBinaryMessenger, coordinator: CameraCoordinator = .shared,
       driver: RouteCaptureDriving = AVRouteCaptureDriver(),
       authorization: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
       requestPermission: @escaping (@escaping (Bool) -> Void) -> Void = {
         AVCaptureDevice.requestAccess(for: .video, completionHandler: $0)
       }, capabilities: @escaping () -> [String: Any] = {
         ["camera": AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) != nil,
          "arTracking": ARWorldTrackingConfiguration.isSupported,
          "sceneDepth": ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth)]
       }, now: @escaping () -> CMTime = { CMClockGetTime(CMClockGetHostTimeClock()) },
       encoder: @escaping (RouteCameraFrame) throws -> RouteEncodedKeyframe = RouteKeyframeEncoder.encode,
       loadObjects: RouteObjectTask.Load? = nil,
       isActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active }) {
    self.coordinator = coordinator; self.driver = driver; self.authorization = authorization
    self.requestPermission = requestPermission; self.capabilities = capabilities
    self.loadObjects = loadObjects
    self.now = now; self.encoder = encoder; self.isActive = isActive
    methods = FlutterMethodChannel(name: "hk.pathguide/route_camera", binaryMessenger: messenger)
    events = FlutterEventChannel(name: "hk.pathguide/route_camera/events", binaryMessenger: messenger)
    super.init()
    methods.setMethodCallHandler { [weak self] call, result in self?.handle(call, result: result) }
    events.setStreamHandler(self)
    NotificationCenter.default.addObserver(self, selector: #selector(background),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    if let session = driver.previewSession {
      NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
        name: .AVCaptureSessionWasInterrupted, object: session)
      NotificationCenter.default.addObserver(self, selector: #selector(interrupted),
        name: .AVCaptureSessionRuntimeError, object: session)
    }
  }
  deinit { NotificationCenter.default.removeObserver(self) }

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = RouteCameraPlugin(messenger: registrar.messenger())
    registrar.register(RouteCameraPreviewFactory(plugin), withId: "hk.pathguide/route_camera/preview")
  }
  func onListen(withArguments args: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    subscriber = (args as? [String: Any])?["subscriber"] as? String
    sink = events; return nil
  }
  func onCancel(withArguments args: Any?) -> FlutterError? {
    guard (args as? [String: Any])?["subscriber"] as? String == subscriber else { return nil }
    sink = nil; subscriber = nil; stop(status: "stopped") { _ in }; return nil
  }
  @objc private func background() { stop(status: "paused") { _ in } }
  @objc private func interrupted() {
    // Capture notifications may arrive on an AVFoundation queue.
    guard let epoch = mailbox.currentEpoch else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self, self.context?.epoch == epoch else { return }
      self.stop(status: "interrupted") { _ in }
    }
  }
  func attach(_ view: RouteCameraPreviewView) {
    preview = view
    // A retained view may be created before start finishes. Bind only after
    // configuration/start has drained, and detach on main before physical stop.
    view.captureLayer.session = state == "running" ? driver.previewSession : nil
    view.orientationChanged = { [weak self] rotation in self?.mailbox.orient(rotation) }
  }

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    precondition(Thread.isMainThread)
    if call.method == "capabilities" {
      var value = capabilities()
      switch authorization() {
      case .authorized: value["authorization"] = "authorized"
      case .notDetermined: value["authorization"] = "not_determined"
      case .restricted: value["authorization"] = "restricted"
      default: value["authorization"] = "denied"
      }
      value["profile"] = "route-camera-engineering-v1"
      value["maxKeyframeBytes"] = RouteKeyframeEncoder.maxBytes
      value["maxKeyframeSide"] = RouteKeyframeEncoder.maxSide
      value["maxFrameAgeMs"] = Self.maxAgeMs
      value["walkingValidated"] = false
      result(value); return
    }
    guard let args = call.arguments as? [String: Any] else { result(failure("bad_args")); return }
    if call.method == "start" { start(args, result: result); return }
    guard let context, args["session"] as? String == context.session,
      args["generation"] as? Int == context.generation else { result(failure("stale_request")); return }
    switch call.method {
    case "startObjects":
      startObjects(args, context: context, result: result)
    case "stopObjects":
      if let token = args["objectId"] as? String, token == objects?.id { objects = nil }
      result(failure("stopped"))
    case "setRouteSceneObservation":
      stopScene()
      if args["enabled"] as? Bool != true {
        result(failure("scene_off")); return
      }
      guard state == "running", access?.isCurrent == true, sceneMotion.isDeviceMotionAvailable,
        isActive(), authorization() == .authorized else { result(failure("scene_unavailable")); return }
      let token = UUID()
      sceneToken = token
      sceneSequence = 0
      sceneMotion.deviceMotionUpdateInterval = 0.1
      sceneMotion.startDeviceMotionUpdates(using: .xArbitraryZVertical)
      scheduleScene(token: token, epoch: context.epoch)
      result(failure("scene_on"))
    case "captureRouteSceneFrame":
      guard let token = sceneToken, state == "running", access?.isCurrent == true,
        isActive(), authorization() == .authorized, !sceneEncoding,
        let frame = mailbox.snapshot(epoch: context.epoch), frame.rotation == 90,
        valid(frame.header(requestID: "scene", now: now())) else {
        result(failure("scene_unavailable")); return
      }
      sceneEncoding = true
      let epoch = context.epoch
      let reply = CameraOnceReply<Any?>(result)
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        reply.finish(["status": "scene_unavailable"])
      }
      sceneQueue.async { [weak self] in
        let bytes = autoreleasepool { IOSSceneSignal.jpeg(frame.pixels, context: CIContext()) }
        DispatchQueue.main.async {
          guard let self else { reply.finish(nil); return }
          self.sceneEncoding = false
          guard self.sceneToken == token, self.context?.epoch == epoch,
            self.access?.isCurrent == true, self.state == "running", self.isActive(),
            self.authorization() == .authorized,
            self.valid(frame.header(requestID: "scene", now: self.now())),
            let bytes else { reply.finish(self.failure("scene_unavailable")); return }
          var response = self.failure("scene_frame")
          response["bytes"] = FlutterStandardTypedData(bytes: bytes)
          reply.finish(response)
        }
      }
    case "status": result(failure(state))
    case "stop":
      let response = failure("stopped")
      stop(status: "stopped") { confirmed in
        var value = response
        if !confirmed { value["status"] = "stop_unconfirmed" }
        result(value)
      }
    case "cancelKeyframe":
      guard let id = args["requestId"] as? String, pending?.id == id else {
        result(failure("stale_request")); return
      }
      let response = failure("cancelled")
      cancelPending(); result(response)
    case "latestObservation", "captureKeyframe":
      guard let requestID = args["requestId"] as? String, !requestID.isEmpty else { result(failure("bad_args")); return }
      guard access?.isCurrent == true, state == "running", isActive() else { result(failure("paused")); return }
      guard let frame = mailbox.snapshot(epoch: context.epoch) else { result(failure("no_frame")); return }
      let header = frame.header(requestID: requestID, now: now())
      guard valid(header) else { result(["status": validity(header), "header": header]); return }
      if call.method == "latestObservation" { result(["status": "available", "header": header]); return }
      capture(frame, requestID: requestID, result: result)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func stopScene() {
    sceneToken = nil
    sceneMotion.stopDeviceMotionUpdates()
  }

  private func scheduleScene(token: UUID, epoch: UUID) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
      guard let self, self.sceneToken == token, self.context?.epoch == epoch,
        self.state == "running", self.access?.isCurrent == true else { return }
      let reschedule = { self.scheduleScene(token: token, epoch: epoch) }
      guard self.isActive(), self.authorization() == .authorized,
        let frame = self.mailbox.snapshot(epoch: epoch), frame.rotation == 90,
        frame.sequence > self.sceneSequence,
        self.valid(frame.header(requestID: "signal", now: self.now())) else {
        reschedule(); return
      }
      guard let motion = self.sceneMotion.deviceMotion, let host = frame.hostTime,
        abs(host.seconds - motion.timestamp) <= 0.20 else {
        var event = self.failure("route_scene_signal")
        event["issue"] = "waiting-motion"
        self.sink?(event)
        reschedule(); return
      }
      self.sceneSequence = frame.sequence
      let q = motion.attitude.quaternion
      let attitude = [q.x, q.y, q.z, q.w]
      let r = motion.rotationRate
      let rate = sqrt(r.x*r.x + r.y*r.y + r.z*r.z)
      self.sceneQueue.async { [weak self] in
        let luma = IOSSceneSignal.luminance(frame.pixels)
        DispatchQueue.main.async {
          guard let self, self.sceneToken == token, self.context?.epoch == epoch,
            self.access?.isCurrent == true, self.state == "running", self.isActive() else { return }
          if let luma {
            var event = self.failure("route_scene_signal")
            event["sequence"] = frame.sequence
            event["luma"] = luma
            event["attitude"] = attitude
            event["rotationRate"] = rate
            event["motionFresh"] = true
            self.sink?(event)
          }
          self.scheduleScene(token: token, epoch: epoch)
        }
      }
    }
  }

  // Capture can stall without an AVFoundation interruption notification.
  // Watch walking tasks even with the model switched off.
  private func checkCapture(_ epoch: UUID) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
      guard let self, self.context?.epoch == epoch, self.state == "running",
            self.access?.isCurrent == true else { return }
      if self.isActive() {
        guard self.authorization() == .authorized,
              let frame = self.mailbox.snapshot(epoch: epoch),
              self.valid(frame.header(requestID: "health", now: self.now())) else {
          self.stop(status: "interrupted") { _ in }; return
        }
      }
      self.checkCapture(epoch)
    }
  }

  private func startObjects(_ args: [String: Any], context: RouteCaptureContext,
                            result: @escaping FlutterResult) {
    guard walkingRequested, state == "running", isActive(), access?.isCurrent == true,
          authorization() == .authorized, let token = args["objectId"] as? String, !token.isEmpty,
          let path = args["model"] as? String, let ids = args["classIds"] as? [NSNumber],
          let threshold = (args["threshold"] as? NSNumber)?.floatValue,
          (0...1).contains(threshold) else { result(["loaded": false]); return }
    let tensorContract = args["tensorContract"] as? [String: Any]
    if args["tensorContract"] != nil && tensorContract == nil { result(["loaded": false]); return }
    let task = RouteObjectTask(id: token, epoch: context.epoch,
      after: mailbox.snapshot(epoch: context.epoch)?.sequence ?? 0)
    objects = task
    let load = loadObjects
    let probe = objectTimingProbe
    objectQueue.async { [weak task] in
      guard let task else { DispatchQueue.main.async { result(["loaded": false]) }; return }
      let loaded: (Int, Int, RouteObjectTask.Detect)?
      if let load {
        // Injected tests only. Production always uses the attested two-model scheduler.
        loaded = try? load(path, ids.map(\.intValue), threshold, tensorContract)
      } else if let base = try? IOSObjectModel.loadPrimary(path: path, ids: ids.map(\.intValue), threads: 2, contract: tensorContract) {
        let paths = args["dualTrialPaths"] as? [String: String]
        task.dual = IOSDualDetector(primary: base, auxiliaryPath: paths?[IOSObjectModelContract.auxiliary.file],
          dualRequested: paths != nil)
        task.dual?.observeTimings(probe)
        loaded = (base.modelClassCount, base.inputSize, { _, _ in
          // No un-timestamped raw inference path if the route mailbox loses its clock.
          throw NSError(domain: "PathGuide.RouteObjectTime", code: 1)
        })
      } else { loaded = nil }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.objects === task, let (count, side, detect) = loaded else {
          result(IOSDualDetector.pausedMetadata.merging(["loaded": false]) { _, new in new }); return
        }
        self.objectTimingProbe?("loaded mode=\(task.dual?.mode ?? "single")")
        var response: [String: Any] = ["loaded": true, "classes": count, "inputSize": side]
        if let dual = task.dual { response.merge(dual.metadata) { _, new in new } }
        result(response)
        self.scheduleObjects(task, detect: detect, threshold: threshold)
      }
    }
  }

  private func scheduleObjects(_ task: RouteObjectTask, detect: @escaping RouteObjectTask.Detect, threshold: Float) {
    // Back off on thermal pressure. Neither preview nor landmark work waits here.
    let hot = ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    DispatchQueue.main.asyncAfter(deadline: .now() + (hot ? 0.8 : 0.18)) { [weak self, weak task] in
      guard let self, let task, self.objects === task, self.state == "running",
            self.access?.isCurrent == true else { return }
      guard self.authorization() == .authorized else {
        self.stop(status: "interrupted") { _ in }; return
      }
      guard self.isActive(), let frame = self.mailbox.snapshot(epoch: task.epoch),
            frame.sequence > task.lastSequence, frame.rotation == 90,
            self.valid(frame.header(requestID: task.id, now: self.now())) else {
        if let probe = self.objectTimingProbe {
          let candidate = self.mailbox.snapshot(epoch: task.epoch)
          probe("wait seq=\(candidate?.sequence ?? -1) last=\(task.lastSequence) fresh=\(candidate.map { self.valid($0.header(requestID: task.id, now: self.now())) } ?? false) active=\(self.isActive())")
        }
        self.scheduleObjects(task, detect: detect, threshold: threshold); return
      }
      task.lastSequence = frame.sequence
      let turned = task.dual != nil && task.lastViewEpoch != nil &&
        task.lastViewEpoch != frame.viewEpoch && frame.viewEpoch >= 0
      task.lastViewEpoch = frame.viewEpoch
      if (frame.health != nil && frame.health != "clear") || turned {
        let health = CameraViewHealth.eventIssue(health: frame.health, turned: turned)
        let header = frame.header(requestID: task.id, now: self.now())
        if let age = header["ageMs"] as? Double {
          var event = self.failure("objects")
          event["objectId"] = task.id; event["sequence"] = frame.sequence
          event["rotationDegrees"] = frame.rotation
          event["observedAtMs"] = Int64(Date().timeIntervalSince1970 * 1000 - age)
          event["frameWidth"] = CVPixelBufferGetWidth(frame.pixels)
          event["frameHeight"] = CVPixelBufferGetHeight(frame.pixels)
          event["cameraHealth"] = health; event["detections"] = []; event["inferenceMs"] = 0
          self.sink?(event)
        }
        self.scheduleObjects(task, detect: detect, threshold: threshold); return
      }
      let probe = self.objectTimingProbe
      self.objectQueue.async { [weak task] in
        guard let task else { return }
        let observation: ([IOSDetection], Double)?
        let stamp = probe == nil ? nil : ProcessInfo.processInfo.systemUptime
        probe?("start seq=\(frame.sequence) capturedHostSeconds=\(frame.hostTime.map(CMTimeGetSeconds) ?? -1)")
        let beginAge = probe == nil ? nil :
          frame.hostTime.map { CMTimeGetSeconds(self.now()) - CMTimeGetSeconds($0) }
        var skipped = false
        var metadata: [String: Any] = [:]
        if let dual = task.dual, let host = frame.hostTime {
          let previousMode = dual.mode
          do {
            if let value = try dual.infer(frame.pixels, rotation: frame.rotation, threshold: threshold,
                                           at: ProcessInfo.processInfo.systemUptime - max(0, CMTimeGetSeconds(self.now()) - CMTimeGetSeconds(host)),
                                           view: frame.viewEpoch) {
              observation = (value.3, value.4)
            } else if previousMode != dual.mode { observation = ([], 0); metadata["modelStatusOnly"] = true }
            else { observation = nil; skipped = true }
          } catch { observation = nil }
          metadata.merge(dual.metadata) { _, new in new }
        } else if task.dual != nil { observation = nil; skipped = true }
        else { observation = autoreleasepool { try? detect(frame.pixels, frame.rotation) } }
        let wasSkipped = skipped
        let modelMetadata = metadata
        DispatchQueue.main.async { [weak self] in
          guard let self, self.objects === task, self.access?.isCurrent == true,
                self.context?.epoch == task.epoch else {
            probe?("drop seq=\(frame.sequence) reason=lease-or-task-changed")
            return
          }
          let header = frame.header(requestID: task.id, now: self.now())
          if let probe, let stamp {
            let mode = modelMetadata["modelMode"] as? String ?? "single"
            let n = (modelMetadata["observedClassIds"] as? [Int])?.count ?? 0
            let age = header["ageMs"] as? Double ?? -1
            let elapsed = (ProcessInfo.processInfo.systemUptime - stamp) * 1000
            probe(String(format: "complete seq=%lld startAgeMs=%.1f endAgeMs=%.1f workAndDispatchMs=%.1f mode=%@ observed=%d skipped=%d hot=%d", frame.sequence, (beginAge ?? -1) * 1000, age, elapsed, mode, n, wasSkipped ? 1 : 0, hot ? 1 : 0))
          }
          if modelMetadata["modelStatusOnly"] as? Bool == true {
            if self.isActive(), self.authorization() == .authorized {
              var e = self.failure("objects")
              e.merge(modelMetadata) { _, new in new }; e["objectId"] = task.id; e["sequence"] = frame.sequence
              e["observedClassIds"] = [Int](); e["detections"] = []; e["inferenceMs"] = 0
              e["frameWidth"] = CVPixelBufferGetWidth(frame.pixels); e["frameHeight"] = CVPixelBufferGetHeight(frame.pixels)
              e["rotationDegrees"] = frame.rotation
              let ms = Int64(Date().timeIntervalSince1970 * 1000)
              e["modelStateAtMs"] = ms; e["observedAtMs"] = ms // revocation only

              self.sink?(e)
            }
            self.scheduleObjects(task, detect: detect, threshold: threshold); return
          }
          guard self.isActive(), self.valid(header),
                let age = header["ageMs"] as? Double,
                task.dual == nil || DualFrameTiming.fresh((age + (modelMetadata["modelEvidenceAgeMs"] as? Double ?? 0)) / 1000),
                let latest = self.mailbox.snapshot(epoch: task.epoch),
                latest.rotation == frame.rotation,
                // A driver without a pose monitor uses negative per-frame
                // epochs to prevent multi-frame fusion; it has no known
                // turn to invalidate a still-fresh single-frame observation.
                task.dual == nil || latest.viewEpoch == frame.viewEpoch ||
                  (latest.viewEpoch < 0 && frame.viewEpoch < 0) else {
            if let probe {
              let freshness = self.validity(header)
              probe("drop seq=\(frame.sequence) reason=output-not-publishable active=\(self.isActive()) freshness=\(freshness)")
            }
            self.scheduleObjects(task, detect: detect, threshold: threshold); return
          }
          if let probe {
            let observed = modelMetadata["observedClassIds"] as? [Int] ?? []
            probe("result seq=\(frame.sequence) leaseValid=true taskValid=true observedClassIDs=\(observed) skipped=\(wasSkipped)")
          }
          var event = self.failure("objects")
          event["objectId"] = task.id
          if wasSkipped { self.scheduleObjects(task, detect: detect, threshold: threshold); return }
          guard let (boxes, ms) = observation else {
            self.objects = nil; event["error"] = "model_failed"; self.sink?(event); return
          }
          event["sequence"] = frame.sequence
          event["rotationDegrees"] = frame.rotation
          event["observedAtMs"] = Int64(Date().timeIntervalSince1970 * 1000 - age)
          event["frameWidth"] = CVPixelBufferGetWidth(frame.pixels)
          event["frameHeight"] = CVPixelBufferGetHeight(frame.pixels)
          event["inferenceMs"] = ms
          event["detections"] = boxes.map(\.dictionary)
          event.merge(modelMetadata) { _, new in new }
          if let health = frame.health { event["cameraHealth"] = health }
          self.sink?(event)
          self.scheduleObjects(task, detect: detect, threshold: threshold)
        }
      }
    }
  }

  private func failure(_ status: String) -> [String: Any] {
    var value: [String: Any] = ["status": status]
    if let context {
      value["session"] = context.session; value["generation"] = context.generation
      value["routeId"] = context.routeID; value["routeVersion"] = context.routeVersion
    }
    return value
  }
  private func publish(_ state: String) { self.state = state; sink?(failure(state)) }
  private func validity(_ header: [String: Any]) -> String {
    guard let age = header["ageMs"] as? Double, age.isFinite else { return "unknown_clock" }
    if age < 0 { return "future_frame" }
    return age <= Self.maxAgeMs ? "available" : "stale_frame"
  }
  private func valid(_ header: [String: Any]) -> Bool { validity(header) == "available" }

  private func start(_ args: [String: Any], result: @escaping FlutterResult) {
    guard let id = args["requestId"] as? String, !id.isEmpty,
      let session = args["session"] as? String, !session.isEmpty,
      let generation = args["generation"] as? Int, generation > 0,
      let route = args["routeId"] as? String, !route.isEmpty,
      let version = args["routeVersion"] as? Int, version > 0 else { result(failure("bad_args")); return }
    guard isActive() else { result(failure("paused")); return }
    if let context, session == context.session, generation <= context.generation {
      result(failure("stale_request")); return
    }
    stopScene()
    objects = nil
    walkingRequested = args["trackWalking"] as? Bool == true
    let monitorHealth = walkingRequested || args["monitorHealth"] as? Bool == true
    let previous = access
    walking?.stop()
    walking = nil
    let previousCapture = pending, cancelledCapture = failure("cancelled")
    pending = nil
    let next = RouteCaptureContext(requestID: id, session: session, generation: generation,
      routeID: route, routeVersion: version)
    let reply = CameraOnceReply<Any?>(result)
    let client = CameraLeaseClient(owner: .route, coordinator: coordinator) { [weak self] in
      reply.finish(["status": "paused", "session": next.session, "generation": next.generation])
      guard let self, self.context?.epoch == next.epoch else { return }
      self.stopScene()
      self.objects = nil
      self.walking?.stop()
      self.walking = nil
      self.mailbox.invalidate()
      if ["running", "starting"].contains(self.state) { self.publish("paused") }
      if self.context?.epoch == next.epoch { self.cancelPending() }
    }
    // Commit the new identity before exposing cancellation/event callbacks.
    // Either callback may synchronously start a newer generation.
    context = next; access = client; mailbox.invalidate(); state = "starting"
    previous?.cancel()
    previousCapture?.reply.finish(cancelledCapture)
    guard context?.epoch == next.epoch else { client.cancel(); return }
    publish("starting")
    guard context?.epoch == next.epoch else { client.cancel(); return }
    client.acquire(stop: { [weak self] acknowledge in
      guard let self else { acknowledge(true); return }
      self.preview?.captureLayer.session = nil
      self.sessionQueue.async {
        self.driver.stop()
        self.imageQueue.async { DispatchQueue.main.async { acknowledge(true) } }
      }
    }) { [weak self] granted in
      guard let self, granted, client.isCurrent else { return }
      func begin(_ allowed: Bool) {
        guard client.isCurrent, self.context?.epoch == next.epoch, self.isActive() else {
          reply.finish(["status": "paused"]); client.cancel(); return
        }
        guard allowed else {
          self.publish("permission"); reply.finish(self.failure("permission")); client.cancel(); return
        }
        self.mailbox.activate(next, monitorHealth: self.driver is AVRouteCaptureDriver && monitorHealth)
        self.sessionQueue.async {
          guard DispatchQueue.main.sync(execute: { client.isCurrent && self.isActive() }) else {
            DispatchQueue.main.async { reply.finish(["status": "paused"]); client.cancel() }
            return
          }
          do {
            let running = try self.driver.start { [weak self] pixels, pts, hostTime in
              self?.mailbox.put(pixels, pts: pts, hostTime: hostTime, epoch: next.epoch)
            }
            DispatchQueue.main.async {
              guard client.isCurrent, self.context?.epoch == next.epoch else { return }
              self.preview?.captureLayer.session = running ? self.driver.previewSession : nil
              self.preview?.setNeedsLayout()
              self.preview?.layoutIfNeeded()
              if running, args["trackWalking"] as? Bool == true {
                self.walking = RouteWalkingSamples()
                self.checkCapture(next.epoch)
              }
              self.publish(running ? "running" : "unavailable")
              reply.finish(self.failure(running ? "running" : "unavailable"))
              if !running { client.cancel() }
            }
          } catch {
            DispatchQueue.main.async {
              guard client.isCurrent, self.context?.epoch == next.epoch else { return }
              self.publish("unavailable"); reply.finish(self.failure("unavailable")); client.cancel()
            }
          }
        }
      }
      switch self.authorization() {
      case .authorized: begin(true)
      case .notDetermined:
        self.requestPermission { allowed in DispatchQueue.main.async { begin(allowed) } }
      default: begin(false)
      }
    }
  }

  private func stop(status: String, completion: @escaping (Bool) -> Void) {
    stopScene()
    objects = nil
    let stopping = access, epoch = context?.epoch
    let interim = status == "stopped" ? "stopping" : status
    walking?.stop()
    walking = nil
    mailbox.invalidate(); state = interim; cancelPending()
    if context?.epoch == epoch { publish(interim) }
    let finished: (Bool) -> Void = { confirmed in
      if self.context?.epoch == epoch { self.publish(confirmed ? status : "stop_unconfirmed") }
      completion(confirmed)
    }
    if let stopping { stopping.cancel(completion: finished) } else { finished(true) }
  }
  private func cancelPending() {
    let old = pending; pending = nil
    old?.reply.finish(failure("cancelled"))
  }
  private func capture(_ frame: RouteCameraFrame, requestID: String, result: @escaping FlutterResult) {
    guard encodingToken == nil else { result(failure("busy")); return }
    let token = UUID(), reply = CameraOnceReply<Any?>(result)
    pending = (requestID, token, reply); encodingToken = token
    imageQueue.async {
      let encoded = Result { try self.encoder(frame) }
      DispatchQueue.main.async {
        if self.encodingToken == token { self.encodingToken = nil }
        guard self.pending?.token == token else { return }
        self.pending = nil
        guard self.access?.isCurrent == true, self.context?.epoch == frame.context.epoch,
          self.isActive() else { reply.finish(self.failure("paused")); return }
        var header = frame.header(requestID: requestID, now: self.now())
        guard self.valid(header) else { reply.finish(["status": self.validity(header), "header": header]); return }
        if let walking = self.walking, let captured = header["capturedHostSeconds"] as? Double {
          header["walkingStatus"] = walking.status
          if let steps = walking.steps(at: captured) { header["walkingSteps"] = steps }
          if let time = walking.stationarySample(at: captured) { header["stationaryHostSeconds"] = time }
        }
        guard case .success(let value) = encoded, !value.data.isEmpty,
          value.data.count <= RouteKeyframeEncoder.maxBytes, value.width > 0, value.height > 0,
          max(value.width, value.height) <= RouteKeyframeEncoder.maxSide else {
          reply.finish(self.failure("encoding_failed")); return
        }
        reply.finish(["status": "captured", "header": header, "jpeg": FlutterStandardTypedData(bytes: value.data),
          "sha256": SHA256.hash(data: value.data).map { String(format: "%02x", $0) }.joined(),
          "width": value.width, "height": value.height, "orientation": "up", "byteCount": value.data.count])
      }
    }
  }
}

final class RouteCameraPreviewView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  var captureLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  var orientationChanged: ((Int) -> Void)?
  override func layoutSubviews() {
    super.layoutSubviews()
    guard let orientation = window?.windowScene?.interfaceOrientation else { return }
    let video: AVCaptureVideoOrientation, rotation: Int
    switch orientation {
    case .portrait: video = .portrait; rotation = 90
    case .portraitUpsideDown: video = .portraitUpsideDown; rotation = 270
    case .landscapeLeft: video = .landscapeLeft; rotation = 180
    case .landscapeRight: video = .landscapeRight; rotation = 0
    default: return
    }
    if let connection = captureLayer.connection, connection.isVideoOrientationSupported {
      connection.videoOrientation = video
    }
    orientationChanged?(rotation)
  }
}

private final class RouteCameraPlatformView: NSObject, FlutterPlatformView {
  let nativeView: RouteCameraPreviewView
  init(frame: CGRect, plugin: RouteCameraPlugin) {
    nativeView = RouteCameraPreviewView(frame: frame)
    super.init()
    nativeView.backgroundColor = .black
    nativeView.captureLayer.videoGravity = .resizeAspect
    nativeView.isAccessibilityElement = false; nativeView.accessibilityElementsHidden = true
    plugin.attach(nativeView)
  }
  func view() -> UIView { nativeView }
}

private final class RouteCameraPreviewFactory: NSObject, FlutterPlatformViewFactory {
  let plugin: RouteCameraPlugin
  init(_ plugin: RouteCameraPlugin) { self.plugin = plugin }
  func create(withFrame frame: CGRect, viewIdentifier _: Int64, arguments _: Any?) -> FlutterPlatformView {
    RouteCameraPlatformView(frame: frame, plugin: plugin)
  }
  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol { FlutterStandardMessageCodec.sharedInstance() }
}
