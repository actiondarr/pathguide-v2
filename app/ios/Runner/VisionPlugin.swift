import AVFoundation
import CoreVideo
import CoreImage
import CoreMotion
import CryptoKit
import Flutter
import TensorFlowLiteC
import UIKit

/// iOS camera + TensorFlow Lite implementation of lib/vision/platform_contract.dart.
final class VisionPlugin: NSObject, FlutterPlugin, FlutterStreamHandler,
  AVCaptureVideoDataOutputSampleBufferDelegate
{
  static weak var active: VisionPlugin?
  private enum Channel {
    static let method = "hk.pathguide/vision"
    static let frames = "hk.pathguide/vision/frame"
    static let scene = "hk.pathguide/vision/scene"
    static let preview = "hk.pathguide/vision/preview"
  }

  private let methodChannel: FlutterMethodChannel
  private let frameChannel: FlutterEventChannel
  private let sceneChannel: FlutterEventChannel
  private var sceneRelay: VisionSceneRelay?
  private var sceneSink: FlutterEventSink?
  private let captureQueue = DispatchQueue(label: "hk.pathguide.vision.capture")
  private let motionQueue: OperationQueue = {
    let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1
    queue.name = "hk.pathguide.vision.motion"; return queue
  }()
  private let motionAvailability: (() -> Bool)?
  private let recognitionWork: ((CVPixelBuffer) -> Void)?
  // Capture-queue state. At most one recognition job and one scene encoder.
  private var capturing = false, recognitionPending = false, sceneEncoding = false
  private var activeCaptureGeneration = 0
  private var motionTicket: UUID?
  private var latestSceneMotion: (attitude: [Double], rate: Double, time: Double)?
  private var lastSceneSample = -Double.infinity
  private var sceneMotionAvailable = false, sceneMotionResolved = false

  private let captureSession = AVCaptureSession()
  private let sessionQueue = DispatchQueue(label: "hk.pathguide.vision.session")
  private let inferenceQueue = DispatchQueue(label: "hk.pathguide.vision.inference")
  private let cameraAuthorizationStatus: () -> AVAuthorizationStatus
  private let requestCameraAccess: (@escaping (Bool) -> Void) -> Void
  private let captureStart: (() throws -> Bool)?
  private let captureStop: (() -> Void)?

  private var sessionConfigured = false
  // Main-queue generation invalidates permission and handoff completions.
  private var cameraGeneration = 0
  private var pendingPermissionGeneration: Int?
  private var cameraAccess: CameraLeaseClient?
  private let cameraCoordinator: CameraCoordinator
  private weak var previewView: VisionPreviewUIView?
  private var eventSink: FlutterEventSink?
  private var interpreter: IOSObjectModel?
  private var dualDetector: IOSDualDetector?
  private var cameraFrameSerial: Int64 = 0
  private var currentViewEpoch: Int64 = 0
  private var dualCaptureEnabled = false // captureQueue
  private var modelPath: String?
  private var inputSize = 0
  private var modelClassCount = 0
  private var anchorCount = 0
  private var channels = 0
  private var transposed = false
  private var threshold: Float = 0.30
  private var busy = false
  private let photoQueue = DispatchQueue(label: "hk.pathguide.vision.photos")
  private let photoContext = CIContext(options: [.cacheIntermediates: false])
  private var pendingPhoto: (id: UUID, result: FlutterResult, trigger: String, deadline: CFAbsoluteTime)?
  private var viewHealth: CameraViewHealthMonitor? // captureQueue
  private let sceneMotion = CMMotionManager()
  private var sceneObservation = false // captureQueue
  private var pendingScene: (id: UUID, result: FlutterResult)? // captureQueue
  private var sceneEpoch = 0 // captureQueue; fences encoders after stop
  private var sceneSequence: Int64 = 0
  private var lowCandidate: IOSDetection?
  private var lowSince: CFAbsoluteTime?


  // Diagnostics mirror Android so the existing Flutter HUD can inspect either platform.
  private var analyzedFrames: Int64 = 0
  private var analyzeErrors: Int64 = 0
  private var skippedReason = "尚未收到任何幀"
  private var analyzeError = ""
  private var frameWidth = 0
  private var frameHeight = 0
  private var frameFormat = ""
  private var frameMaxScore: Float = 0
  private var frameMinScore: Float = 0
  private var detectionCount = 0
  private var invalidDetections: Int64 = 0
  private var invalidSample = ""
  private var invalidByReason: [String: Int64] = [:]
  private var inputStats = ""
  private var outputStats = ""
  private var completedStatsFrames: Int64 = 0
  private var decodeStats = ""
  private var bufferState = ""

  init(messenger: FlutterBinaryMessenger,
       cameraAuthorizationStatus: @escaping () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .video) },
       requestCameraAccess: @escaping (@escaping (Bool) -> Void) -> Void = { AVCaptureDevice.requestAccess(for: .video, completionHandler: $0) },
       cameraCoordinator: CameraCoordinator = .shared,
       captureStart: (() throws -> Bool)? = nil,
       captureStop: (() -> Void)? = nil,
       motionAvailability: (() -> Bool)? = nil,
       recognitionWork: ((CVPixelBuffer) -> Void)? = nil) {
    self.motionAvailability = motionAvailability
    self.recognitionWork = recognitionWork
    self.captureStart = captureStart
    self.captureStop = captureStop
    self.cameraCoordinator = cameraCoordinator
    self.cameraAuthorizationStatus = cameraAuthorizationStatus
    self.requestCameraAccess = requestCameraAccess
    methodChannel = FlutterMethodChannel(name: Channel.method, binaryMessenger: messenger)
    frameChannel = FlutterEventChannel(name: Channel.frames, binaryMessenger: messenger)
    sceneChannel = FlutterEventChannel(name: Channel.scene, binaryMessenger: messenger)
    super.init()
    Self.active = self
    NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground),
      name: UIApplication.didEnterBackgroundNotification, object: nil)
    for name in [Notification.Name.AVCaptureSessionWasInterrupted, .AVCaptureSessionRuntimeError] {
      NotificationCenter.default.addObserver(self, selector: #selector(captureInterrupted),
        name: name, object: captureSession)
    }
    methodChannel.setMethodCallHandler { [weak self] call, result in
      self?.handle(call, result: result)
    }
    frameChannel.setStreamHandler(self)
    let relay = VisionSceneRelay { [weak self] sink in self?.sceneSink = sink }
    sceneRelay = relay; sceneChannel.setStreamHandler(relay)
  }

  deinit { sceneMotion.stopDeviceMotionUpdates(); NotificationCenter.default.removeObserver(self) }

  @objc func captureInterrupted() {
    DispatchQueue.main.async { [weak self] in
      guard let self, self.cameraAccess?.isCurrent == true else { return }
      // AVFoundation can emit a runtime notification while the OS permission
      // sheet is open, before we have started capture. Keep the pending
      // permission reply authoritative; background/handoff still cancels it.
      guard self.pendingPermissionGeneration != self.cameraGeneration else { return }
      self.eventSink?(FlutterError(code: "camera_interrupted", message: nil, details: nil))
      self.release { _ in }
    }
  }

  @objc private func enteredBackground() { release { _ in } }

  static func register(with registrar: FlutterPluginRegistrar) {
    let plugin = VisionPlugin(messenger: registrar.messenger())
    registrar.register(
      VisionPreviewFactory(plugin: plugin),
      withId: Channel.preview
    )
  }

  // MARK: Flutter channels

  func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "setSceneObservation":
      let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
      guard !enabled || cameraAccess?.isCurrent == true else {
        result(FlutterError(code: "not_running", message: "請先開始即時辨識", details: nil)); return
      }
      let ticket = UUID()
      captureQueue.async { [weak self] in
        guard let self else { DispatchQueue.main.async { result(nil) }; return }
        self.sceneObservation = enabled
        self.sceneMotionAvailable = false; self.sceneMotionResolved = false
        self.motionTicket = ticket
        self.latestSceneMotion = nil
        self.sceneEpoch += 1
        self.lastSceneSample = -Double.infinity
        if let pending = self.pendingScene {
          self.pendingScene = nil
          DispatchQueue.main.async { pending.result(nil) }
        }
        let acknowledgement: [String: Any] = ["enabled": enabled, "epoch": self.sceneEpoch]
        // Preparation never queues behind model inference or diagnostics.
        DispatchQueue.main.async { result(acknowledgement) }
      }
      motionQueue.addOperation { [weak self] in
        guard let self else { return }
        let available = enabled && (self.motionAvailability?() ?? self.sceneMotion.isDeviceMotionAvailable)
        self.captureQueue.async {
          guard self.motionTicket == ticket else { return }
          self.sceneMotionAvailable = available; self.sceneMotionResolved = true
        }
        if available {
          self.sceneMotion.stopDeviceMotionUpdates()
          self.sceneMotion.deviceMotionUpdateInterval = 0.1
          self.sceneMotion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: self.motionQueue) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let q = motion.attitude.quaternion, rate = motion.rotationRate
            let sample = ([q.x, q.y, q.z, q.w], sqrt(rate.x*rate.x + rate.y*rate.y + rate.z*rate.z), motion.timestamp)
            self.captureQueue.async {
              guard self.sceneObservation, self.motionTicket == ticket else { return }
              self.latestSceneMotion = sample
            }
          }
        } else { self.sceneMotion.stopDeviceMotionUpdates() }
      }
    case "captureSceneFrame":
      let id = UUID(), reply = CameraOnceReply<Any?>(result)
      // The deadline includes time waiting for the shared photo encoder.
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) { reply.finish(nil) }
      captureQueue.async { [weak self] in
        guard let self, self.sceneObservation, self.capturing, !self.sceneEncoding,
          self.pendingScene == nil else {
          DispatchQueue.main.async { reply.finish(nil) }; return
        }
        self.pendingScene = (id, { reply.finish($0) })
        self.captureQueue.asyncAfter(deadline: .now() + 2) { [weak self] in
          guard let self, let pending = self.pendingScene, pending.id == id else { return }
          self.pendingScene = nil
          DispatchQueue.main.async { pending.result(nil) }
        }
      }
    case "captureFrame":
      guard let args = call.arguments as? [String: Any],
        let trigger = args["trigger"] as? String,
        ["manual_report", "low_confidence", "scene_sample"].contains(trigger) else {
        result(FlutterError(code: "bad_args", message: "擷取來源無效", details: nil)); return
      }
      let id = UUID()
      inferenceQueue.async { [weak self] in
        guard let self, self.interpreter != nil, self.dualDetector?.mode != "recognition_paused", self.captureSession.isRunning else {
          DispatchQueue.main.async { result(FlutterError(code: "not_running", message: "請先開始即時辨識", details: nil)) }; return
        }
        guard self.pendingPhoto == nil else {
          DispatchQueue.main.async { result(FlutterError(code: "busy", message: "正在擷取照片", details: nil)) }; return
        }
        self.lowSince = nil; self.lowCandidate = nil
        self.pendingPhoto = (id, result, trigger, CFAbsoluteTimeGetCurrent() + 4)
        self.inferenceQueue.asyncAfter(deadline: .now() + 4.1) { [weak self] in
          guard let self, let pending = self.pendingPhoto, pending.id == id else { return }
          self.pendingPhoto = nil
          DispatchQueue.main.async { pending.result(nil) }
        }
      }
    case "cancelCapture":
      inferenceQueue.async { [weak self] in
        if let pending = self?.pendingPhoto {
          self?.pendingPhoto = nil
          DispatchQueue.main.async { pending.result(nil) }
        }
        DispatchQueue.main.async { result(nil) }
      }
    case "cameraAuthorizationStatus":
      switch cameraAuthorizationStatus() {
      case .authorized: result("authorized")
      case .denied: result("denied")
      case .restricted: result("restricted")
      case .notDetermined: result("notDetermined")
      @unknown default: result("unknown")
      }
    case "openCameraSettings":
      guard let url = URL(string: UIApplication.openSettingsURLString) else { result(false); return }
      UIApplication.shared.open(url, options: [:]) { opened in result(opened) }
    case "startPreview":
      requestPermissionAndStart(result)
    case "loadModel":
      loadModel(call.arguments, result: result)
    case "setThreshold":
      guard let args = call.arguments as? [String: Any],
        let value = args["threshold"] as? NSNumber
      else {
        result(FlutterError(code: "bad_args", message: "缺少 threshold", details: nil))
        return
      }
      inferenceQueue.async { [weak self] in
        self?.threshold = min(1, max(0, value.floatValue))
        DispatchQueue.main.async { result(nil) }
      }
    case "modelDir":
      do {
        let url = try modelDirectory()
        result(url.path)
      } catch {
        result(FlutterError(code: "model_dir_failed", message: error.localizedDescription, details: nil))
      }
    case "writeFile":
      writeFile(call.arguments, result: result)
    case "fileSize":
      guard let args = call.arguments as? [String: Any], let path = args["path"] as? String else {
        result(-1)
        return
      }
      let attributes = try? FileManager.default.attributesOfItem(atPath: path)
      result((attributes?[.size] as? NSNumber)?.int64Value ?? -1)
    case "status":
      inferenceQueue.async { [weak self] in
        guard let self else { DispatchQueue.main.async { result([:]) }; return }
        let model = self.statusSnapshot()
        self.captureQueue.async {
          var snapshot = model
          snapshot["sceneObservationEnabled"] = self.sceneObservation
          snapshot["sceneMotionAvailable"] = self.sceneMotionAvailable
          snapshot["sceneSignalSequence"] = self.sceneSequence
          DispatchQueue.main.async { result(snapshot) }
        }
      }
    case "release":
      release(result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  func onListen(withArguments _: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    eventSink = events
    return nil
  }

  func onCancel(withArguments _: Any?) -> FlutterError? {
    eventSink = nil
    return nil
  }

  func attach(preview: VisionPreviewUIView) {
    previewView = preview
    preview.session = captureSession
  }

  // MARK: Camera

  private func requestPermissionAndStart(_ result: @escaping FlutterResult) {
    cameraAccess?.cancel()
    cameraGeneration += 1
    pendingPermissionGeneration = nil
    let expected = cameraGeneration
    let reply = CameraOnceReply<Any?>(result)
    let access = CameraLeaseClient(owner: .vision, coordinator: cameraCoordinator) {
      reply.finish(["started": false, "error": "辨識已取消，請重新開始"])
    }
    cameraAccess = access
    func begin(_ granted: Bool) {
      guard expected == self.cameraGeneration, access.isCurrent else {
        reply.finish(["started": false, "error": "辨識已取消，請重新開始"]); return
      }
      self.pendingPermissionGeneration = nil
      if granted {
        self.startSession({ value in
          reply.finish(value)
          if (value as? [String: Any])?["started"] as? Bool != true { access.cancel() }
        }, expected: expected)
      } else {
        reply.finish(["started": false, "errorCode": "camera_denied", "error": "相機權限已被拒絕；可在設定的私隱與保安中重新允許"])
        access.cancel()
      }
    }
    access.acquire(stop: { [weak self] acknowledge in
      guard let self else { acknowledge(true); return }
      self.stopCaptureHardware { acknowledge(true) }
    }) { [weak self] acquired in
      guard let self, acquired, access.isCurrent else { return }
      switch self.cameraAuthorizationStatus() {
      case .authorized:
        begin(true)
      case .notDetermined:
        self.pendingPermissionGeneration = expected
        self.requestCameraAccess { [weak self] granted in
          guard self != nil else { return }
          DispatchQueue.main.async { begin(granted) }
        }
      case .denied, .restricted:
        begin(false)
      @unknown default:
        begin(false)
      }
    }
  }

  private func startSession(_ result: @escaping FlutterResult, expected: Int) {
    guard expected == self.cameraGeneration, self.cameraAccess?.isCurrent == true else {
      result(["started": false, "error": "辨識已取消，請重新開始"]); return
    }
    self.startCaptureSession(result)
  }

  private func startCaptureSession(_ result: @escaping FlutterResult) {
    let access = cameraAccess
    sessionQueue.async { [weak self] in
      guard let self else { return }
      let authorized = DispatchQueue.main.sync { access?.isCurrent == true }
      guard authorized else {
        DispatchQueue.main.async { result(["started": false, "error": "辨識已取消，請重新開始"]) }
        return
      }
      do {
        let started: Bool
        if let captureStart = self.captureStart { started = try captureStart() }
        else {
          try self.configureSessionIfNeeded()
          if !self.captureSession.isRunning { self.captureSession.startRunning() }
          started = self.captureSession.isRunning
        }
        DispatchQueue.main.async {
          let valid = started && access?.isCurrent == true
          let generation = self.cameraGeneration
          self.captureQueue.async {
            self.capturing = valid; self.activeCaptureGeneration = generation
            self.viewHealth = valid && self.captureStart == nil ? CameraViewHealthMonitor() : nil
          }
          result(["started": valid])
        }
      } catch {
        DispatchQueue.main.async {
          result(["started": false, "error": error.localizedDescription])
        }
      }
    }
  }

  private func configureSessionIfNeeded() throws {
    if sessionConfigured { return }
    captureSession.beginConfiguration()
    defer { captureSession.commitConfiguration() }
    captureSession.sessionPreset = .hd1280x720

    guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
    else { throw VisionError.cameraUnavailable }
    let input = try AVCaptureDeviceInput(device: camera)
    guard captureSession.canAddInput(input) else { throw VisionError.cameraInputRejected }
    captureSession.addInput(input)

    let output = AVCaptureVideoDataOutput()
    output.alwaysDiscardsLateVideoFrames = true
    output.videoSettings = [
      kCVPixelBufferPixelFormatTypeKey as String:
        Int(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    ]
    output.setSampleBufferDelegate(self, queue: captureQueue)
    guard captureSession.canAddOutput(output) else { throw VisionError.cameraOutputRejected }
    captureSession.addOutput(output)

    // Keep analysis buffers in the sensor's landscape coordinate system. The
    // preprocessor rotates them clockwise into portrait; Flutter uses the same 90° contract.
    if let connection = output.connection(with: .video), connection.isVideoOrientationSupported {
      connection.videoOrientation = .landscapeRight
    }
    sessionConfigured = true
  }

  func release(_ result: @escaping FlutterResult) {
    cameraGeneration += 1
    pendingPermissionGeneration = nil
    if let access = cameraAccess {
      cameraAccess = nil
      access.cancel { confirmed in
        result(confirmed ? nil : FlutterError(code: "camera_stop_unconfirmed", message: "相機停止尚未確認", details: nil))
      }
    } else {
      stopCaptureHardware { result(nil) }
    }
  }

  private func stopCaptureHardware(_ completion: @escaping () -> Void) {
    motionQueue.addOperation { [weak self] in self?.sceneMotion.stopDeviceMotionUpdates() }
    let group = DispatchGroup()
    group.enter()
    sessionQueue.async { [weak self] in
      if let captureStop = self?.captureStop { captureStop() }
      else if self?.captureSession.isRunning == true { self?.captureSession.stopRunning() }
      group.leave()
    }
    group.enter()
    inferenceQueue.async { [weak self] in
      if let pending = self?.pendingPhoto {
        self?.pendingPhoto = nil
        DispatchQueue.main.async { pending.result(nil) }
      }
      self?.interpreter = nil
      self?.dualDetector = nil
      self?.modelPath = nil
      self?.busy = false
      self?.analyzedFrames = 0
      self?.completedStatsFrames = 0
      self?.outputStats = ""
      self?.analyzeErrors = 0
      self?.skippedReason = "相機已停止"
      group.leave()
    }
    group.enter()
    captureQueue.async { [weak self] in
      self?.capturing = false
      self?.viewHealth = nil
      self?.sceneObservation = false
      self?.sceneEpoch += 1
      self?.motionTicket = nil; self?.latestSceneMotion = nil
      if let pending = self?.pendingScene {
        self?.pendingScene = nil
        DispatchQueue.main.async { pending.result(nil) }
      }
      group.leave()
    }
    group.notify(queue: .main, execute: completion)
  }

  // MARK: Model and files

  private func loadModel(_ arguments: Any?, result: @escaping FlutterResult) {
    let args = arguments as? [String: Any] ?? [:]
    let path = args["model"] as? String ?? ""
    let ids = (args["classIds"] as? [NSNumber])?.map(\.intValue) ?? []
    let tensorContract = args["tensorContract"] as? [String: Any]
    inferenceQueue.async { [weak self] in
      guard let self else { return }
      do {
        // Keep the verified YOLO26 pilot's original inference thread count.
        let next = try IOSObjectModel.loadPrimary(path: path, ids: ids, threads: 2, contract: tensorContract)
        self.interpreter = next
        let paths = args["dualTrialPaths"] as? [String: String]
        self.dualDetector = IOSDualDetector(primary: next, auxiliaryPath: paths?[IOSObjectModelContract.auxiliary.file],
          dualRequested: paths != nil)
        self.captureQueue.async { self.dualCaptureEnabled = true }
        self.modelPath = path
        self.inputSize = next.inputSize
        self.modelClassCount = next.modelClassCount
        self.anchorCount = next.anchorCount
        self.channels = next.channels
        self.transposed = next.transposed
        self.skippedReason = "等待相機畫面"
        self.bufferState = next.bufferState
        var reply: [String: Any] = [
          "loaded": true,
          "classes": next.modelClassCount,
          "inputSize": next.inputSize,
        ]
        if let dual = self.dualDetector { reply.merge(dual.metadata) { _, new in new } }
        let response = reply
        DispatchQueue.main.async { result(response) }
      } catch {
        self.interpreter = nil
        self.dualDetector = nil
        self.modelPath = nil
        DispatchQueue.main.async {
          result(IOSDualDetector.pausedMetadata.merging(["loaded": false, "error": error.localizedDescription]) { _, new in new })
        }
      }
    }
  }

  private func writeFile(_ arguments: Any?, result: @escaping FlutterResult) {
    guard let args = arguments as? [String: Any], let path = args["path"] as? String else {
      result(FlutterError(code: "bad_args", message: "缺少 path", details: nil))
      return
    }
    let data: Data?
    if let typed = args["bytes"] as? FlutterStandardTypedData {
      data = typed.data
    } else {
      data = args["bytes"] as? Data
    }
    guard let data else {
      result(FlutterError(code: "bad_args", message: "缺少 bytes", details: nil))
      return
    }
    do {
      try FileManager.default.createDirectory(
        at: URL(fileURLWithPath: path).deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      try data.write(to: URL(fileURLWithPath: path), options: .atomic)
      result(nil)
    } catch {
      result(FlutterError(code: "write_failed", message: error.localizedDescription, details: nil))
    }
  }

  private func modelDirectory() throws -> URL {
    let root = try FileManager.default.url(
      for: .applicationSupportDirectory,
      in: .userDomainMask,
      appropriateFor: nil,
      create: true
    )
    let directory = root.appendingPathComponent("PathGuideModels", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  // MARK: Frame analysis

  func captureOutput(
    _: AVCaptureOutput,
    didOutput sampleBuffer: CMSampleBuffer,
    from _: AVCaptureConnection
  ) {
    guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    enqueueCameraFrame(pixelBuffer)
  }

  func enqueueCameraFrame(_ pixels: CVPixelBuffer) {
    let observedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
    let captured = ProcessInfo.processInfo.systemUptime
    captureQueue.async { [weak self] in
      self?.processCameraFrame(pixels, observedAtMs: observedAtMs, capturedAt: captured)
    }
  }

  /// Called on captureQueue. Scene sampling does not wait for an interpreter,
  /// detection, or an earlier model invocation to complete.
  func processCameraFrame(_ pixelBuffer: CVPixelBuffer, observedAtMs: Int64, capturedAt: Double = ProcessInfo.processInfo.systemUptime) {
    guard capturing else { return }
    if sceneObservation {
      let now = ProcessInfo.processInfo.systemUptime
      if now - lastSceneSample >= 0.15 {
        lastSceneSample = now; sceneSequence += 1
        var event: [String: Any] = ["epoch": sceneEpoch, "sequence": sceneSequence]
        if let luma = IOSSceneSignal.luminance(pixelBuffer), let motion = latestSceneMotion {
          let age = now - motion.time
          event.merge(["luma": luma, "attitude": motion.attitude, "rotationRate": motion.rate,
            "motionFresh": age >= 0 && age <= 0.5,
            "issue": age >= 0 && age <= 0.5 ? "none" : "motion-stale"]) { _, new in new }
        } else { event["issue"] = sceneMotionResolved && !sceneMotionAvailable ? "motion-unavailable" : "waiting-motion" }
        let sample = event
        DispatchQueue.main.async { [weak self] in self?.sceneSink?(sample) }
      }
      if let pending = pendingScene, !sceneEncoding {
        pendingScene = nil; sceneEncoding = true
        let epoch = sceneEpoch
        photoQueue.async { [weak self] in
          guard let self else { DispatchQueue.main.async { pending.result(nil) }; return }
          let jpeg = IOSSceneSignal.jpeg(pixelBuffer, context: self.photoContext)
          self.captureQueue.async {
            self.sceneEncoding = false
            let valid = self.capturing && self.sceneObservation && self.sceneEpoch == epoch
            DispatchQueue.main.async { pending.result(valid ? jpeg.map { FlutterStandardTypedData(bytes: $0) } : nil) }
          }
        }
      }
    }
    let health = viewHealth?.sample(pixelBuffer)
    cameraFrameSerial += 1
    let frameView = viewHealth?.viewEpoch ?? -cameraFrameSerial
    let turned = dualCaptureEnabled && viewHealth != nil && currentViewEpoch != frameView
    currentViewEpoch = frameView
    let captured = capturedAt
    if (health != nil && health != "clear") || turned {
      // Deliver unusable evidence immediately, even while old model work runs.
      // The Dart timestamp watermark rejects an older inference result.
      let generation = activeCaptureGeneration
      let event: [String: Any] = [
        "cameraHealth": CameraViewHealth.eventIssue(health: health, turned: turned), "observedAtMs": observedAtMs,
        "detections": [], "inferenceMs": 0,
        "frameWidth": CVPixelBufferGetWidth(pixelBuffer),
        "frameHeight": CVPixelBufferGetHeight(pixelBuffer),
      ]
      DispatchQueue.main.async { [weak self] in
        guard let self, self.cameraGeneration == generation else { return }
        self.eventSink?(event)
      }
      return
    }
    guard !recognitionPending else { return }
    recognitionPending = true
    let generation = activeCaptureGeneration
    inferenceQueue.async { [weak self] in
      guard let self else { return }
      defer { self.captureQueue.async { self.recognitionPending = false } }
      guard DispatchQueue.main.sync(execute: { self.cameraGeneration == generation }) else { return }
      if let work = self.recognitionWork { work(pixelBuffer) }
      else { self.processRecognition(pixelBuffer, generation: generation, observedAtMs: observedAtMs, health: health, captured: captured, view: frameView) }
    }
  }

  private func processRecognition(
    _ pixelBuffer: CVPixelBuffer, generation: Int, observedAtMs: Int64, health: String?, captured: Double, view: Int64
  ) {
    analyzedFrames += 1
    guard !busy else { skippedReason = "上一幀仍在推理"; return }
    guard interpreter != nil, let detector = dualDetector else { skippedReason = "模型未就緒"; return }
    busy = true
    defer { busy = false }

    do {
      let requestedThreshold = pendingPhoto == nil ? threshold : min(threshold, 0.20)
      let previousMode = dualDetector?.mode
      let observation = try detector.infer(pixelBuffer, rotation: 90, threshold: requestedThreshold, at: captured, view: view)
      guard let (prepared, values, decoded, candidates, inferenceMs) = observation else {
        if let dualDetector, previousMode != dualDetector.mode {
          var transition = dualDetector.metadata
          transition["detections"] = []; transition["inferenceMs"] = 0
          transition["modelStatusOnly"] = true
          transition["frameWidth"] = CVPixelBufferGetWidth(pixelBuffer)
          transition["frameHeight"] = CVPixelBufferGetHeight(pixelBuffer)
          let event = transition
          DispatchQueue.main.async { [weak self] in
            guard let self, self.cameraGeneration == generation else { return }
            // Receipt time, NOT an image timestamp. No evidence or detections.
            var receipt = event
            let ms = Int64(Date().timeIntervalSince1970 * 1000)
            receipt["modelStateAtMs"] = ms; receipt["observedAtMs"] = ms
            self.eventSink?(receipt)
          }
        }
        return
      }
      inputStats = prepared.stats
      let detections = candidates.filter { $0.score >= threshold }
      if let pending = pendingPhoto, detector.mode == "primary_only" {
        let now = CFAbsoluteTimeGetCurrent()
        var ready = pending.trigger != "low_confidence"
        if pending.trigger == "low_confidence" {
          if let low = candidates.first(where: { $0.score >= 0.20 && $0.score <= 0.60 }) {
            if let previous = lowCandidate, previous.id == low.id,
              abs(previous.cx - low.cx) < 0.1, abs(previous.cy - low.cy) < 0.1 {
              if let start = lowSince { ready = now - start >= 1 }
            } else { lowSince = now }
            lowCandidate = low
          } else { lowCandidate = nil; lowSince = nil }
        }
        if now > pending.deadline {
          pendingPhoto = nil
          DispatchQueue.main.async { pending.result(nil) }
        } else if ready {
          pendingPhoto = nil
          // Rotate the full camera frame clockwise exactly as the inference's
          // sourcePoint transform. Re-encode a CGImage; no camera EXIF/GPS is copied.
          let capturedAt = ISO8601DateFormatter().string(from: Date())
          photoQueue.async { [weak self] in
            guard let self else { DispatchQueue.main.async { pending.result(nil) }; return }
            let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(.right)
            if let cg = self.photoContext.createCGImage(image, from: image.extent),
              let data = UIImage(cgImage: cg).jpegData(compressionQuality: 0.85), data.count <= 2 * 1024 * 1024 {
              var gray = [UInt8](repeating: 0, count: 72)
              gray.withUnsafeMutableBytes { buffer in
                if let ctx = CGContext(data: buffer.baseAddress, width: 9, height: 8, bitsPerComponent: 8,
                  bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                  ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 9, height: 8))
                }
              }
              let mean = gray.reduce(0) { $0 + Int($1) } / 72
              if pending.trigger != "manual_report" && (mean < 8 || mean > 247) {
                DispatchQueue.main.async { pending.result(nil) }; return
              }
              var fingerprint: UInt64 = 0
              for y in 0..<8 { for x in 0..<8 {
                fingerprint = (fingerprint << 1) | (gray[y * 9 + x] > gray[y * 9 + x + 1] ? 1 : 0)
              } }
              let payload: [String: Any] = ["jpeg": FlutterStandardTypedData(bytes: data),
                "width": cg.width, "height": cg.height, "capturedAtClient": capturedAt,
                "perceptualHash": String(format: "%016llx", fingerprint),
                "predictions": candidates.map { d in ["projectClassId": d.id,
                  "score": Double(d.score), "cx": Double(d.cx), "cy": Double(d.cy),
                  "w": Double(d.width), "h": Double(d.height)] as [String: Any] }]
              DispatchQueue.main.async { pending.result(payload) }
            } else {
              DispatchQueue.main.async { pending.result(FlutterError(code: "jpeg_failed", message: "未能編碼照片", details: nil)) }
            }
          }
        }
      }

      frameWidth = prepared.rawWidth
      frameHeight = prepared.rawHeight
      frameFormat = prepared.format
      frameMaxScore = decoded.maximumScore
      frameMinScore = decoded.minimumScore
      detectionCount = detections.count
      invalidDetections += Int64(decoded.invalidCount)
      if let sample = decoded.invalidSample { invalidSample = sample }
      for (reason, count) in decoded.invalidByReason {
        invalidByReason[reason, default: 0] += Int64(count)
      }
      completedStatsFrames += 1
      if IOSYoloDecoder.shouldSampleStats(completed: completedStatsFrames) || previousMode != dualDetector?.mode {
        outputStats = "sample=\(completedStatsFrames) " + IOSYoloDecoder.stats(values)
      }
      decodeStats = decoded.stats
      analyzeError = ""
      skippedReason = ""

      var payload: [String: Any] = [
        "detections": detections.map(\.dictionary),
        "inferenceMs": inferenceMs,
        "observedAtMs": observedAtMs,
        "frameWidth": prepared.rawWidth,
        "frameHeight": prepared.rawHeight,
        "analyzedFrames": analyzedFrames,
        "analyzeErrors": analyzeErrors,
        "skippedReason": skippedReason,
        "frameMaxScore": Double(frameMaxScore),
        "frameFormat": frameFormat,
      ]
      if let health { payload["cameraHealth"] = health }
      if let dualDetector { payload.merge(dualDetector.metadata) { _, new in new } }
      let event = payload
      let oldest = captured - (detector.evidenceAgeMs / 1000)
      if dualDetector != nil,
         !captureQueue.sync(execute: { self.viewHealth == nil || self.currentViewEpoch == view }) { return }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.cameraGeneration == generation,
              DualFrameTiming.fresh(ProcessInfo.processInfo.systemUptime - oldest) else { return }
        self.eventSink?(event)
      }
    } catch {
      analyzeErrors += 1
      analyzeError = "\(type(of: error)): \(error.localizedDescription)"
      skippedReason = analyzeError
      DispatchQueue.main.async { [weak self] in
        guard let self, self.cameraGeneration == generation else { return }
        self.eventSink?(FlutterError(code: "model_failed", message: nil, details: nil))
      }
    }
  }

  private func statusSnapshot() -> [String: Any] {
    [
      "ready": interpreter != nil,
      "modelPath": modelPath ?? NSNull(),
      "inputSize": inputSize,
      "classes": modelClassCount,
      "analyzedFrames": analyzedFrames,
      "analyzeErrors": analyzeErrors,
      "skippedReason": skippedReason,
      "analyzeError": analyzeError,
      "frameWidth": frameWidth,
      "frameHeight": frameHeight,
      "frameFormat": frameFormat,
      "frameMaxScore": Double(frameMaxScore),
      "frameMinScore": Double(frameMinScore),
      "detectionCount": detectionCount,
      "invalidDetections": invalidDetections,
      "invalidSample": invalidSample,
      "invalidByReason": invalidByReason,
      "inputStats": inputStats,
      "outputStats": outputStats,
      "decodeStats": decodeStats,
      "bufferState": bufferState,
      "anchors": anchorCount,
      "channels": channels,
      "transposed": transposed,
    ].merging(dualDetector?.metadata ?? IOSDualDetector.pausedMetadata) { _, new in new }
  }
}

// MARK: Native preview

final class VisionPreviewUIView: UIView {
  override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
  private var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }

  var session: AVCaptureSession? {
    get { previewLayer.session }
    set {
      previewLayer.session = newValue
      previewLayer.videoGravity = .resizeAspect
      backgroundColor = .black
      if let connection = previewLayer.connection, connection.isVideoOrientationSupported {
        connection.videoOrientation = .portrait
      }
    }
  }
}

private final class VisionPlatformView: NSObject, FlutterPlatformView {
  let nativeView: VisionPreviewUIView

  init(frame: CGRect, plugin: VisionPlugin) {
    nativeView = VisionPreviewUIView(frame: frame)
    super.init()
    plugin.attach(preview: nativeView)
  }

  func view() -> UIView { nativeView }
}

private final class VisionPreviewFactory: NSObject, FlutterPlatformViewFactory {
  private let plugin: VisionPlugin

  init(plugin: VisionPlugin) { self.plugin = plugin }

  func create(
    withFrame frame: CGRect,
    viewIdentifier _: Int64,
    arguments _: Any?
  ) -> FlutterPlatformView {
    VisionPlatformView(frame: frame, plugin: plugin)
  }

  func createArgsCodec() -> FlutterMessageCodec & NSObjectProtocol {
    FlutterStandardMessageCodec.sharedInstance()
  }
}

/// Pinned raw output ABI of the two independently verified experimental
/// F2 exports. A known basename without its explicit wire contract fails
/// closed. No filename, class count or tensor dimensions guess end-to-end.
struct IOSObjectModelContract {
  let file: String
  let bytes: Int
  let sha256: String
  let ids: [Int]
  let inputShape = [1, 3, 640, 640]
  var outputShape: [Int] { [1, ids.count + 4, 8400] }

  static let primary = IOSObjectModelContract(
    file: "yolo26s-pathguide.tflite", bytes: 38210415,
    sha256: "54b0d0e2bcf2acff2bff1909ff47f3abd88042cfe796f677d87a7ee790fece04",
    ids: [7, 8, 9, 24, 1, 49, 52, 26, 13, 31, 4, 53, 54, 55, 16, 18, 20, 56])
  static let auxiliary = IOSObjectModelContract(
    file: "yolo26n-coco.tflite", bytes: 9957943,
    sha256: "de28c62bcf07c70553e4252f236343d83ed8298bb63d5289e428247a6b74e7d1",
    ids: [6, 11] + Array(57...134))

  var wire: [String: Any] {
    ["inputShape": inputShape, "inputLayout": "NCHW", "inputColor": "RGB",
     "inputType": "float32", "inputNormalization": "divide_255", "letterboxFill": 114,
     "outputShape": outputShape, "outputLayout": "NCA", "outputType": "float32",
     "outputEncoding": "raw_xywh_class_scores", "coordinateUnits": "normalized",
     "objectness": false, "end2end": false, "nms": "external_class_aware",
     "nmsIou": 0.45, "nmsMaximum": 100, "disabledClassId": -1]
  }

  static func resolve(path: String, ids: [Int], wire: [String: Any]?) throws -> IOSObjectModelContract {
    let file = URL(fileURLWithPath: path).lastPathComponent
    let known = [primary, auxiliary].first { $0.file == file }
    guard let contract = known else { throw VisionError.runtime("不支援此模型") }
    guard let wire, ids == contract.ids,
          NSDictionary(dictionary: wire).isEqual(to: contract.wire) else {
      throw VisionError.runtime("試驗模型映射或張量契約不符")
    }
    return contract
  }

  func validateFile(path: String) throws {
    let data = try Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe)
    guard data.count == bytes,
          SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == sha256 else {
      throw VisionError.runtime("試驗模型檔案雜湊或大小不符")
    }
  }

  func validateTensors(input: [Int], output: [Int], inputCount: Int, outputCount: Int,
                       inputBytes: Int, outputBytes: Int) throws {
    guard inputCount == 1, outputCount == 1,
          input == inputShape, output == outputShape,
          inputBytes == inputShape.reduce(1, *) * MemoryLayout<Float32>.size,
          outputBytes == outputShape.reduce(1, *) * MemoryLayout<Float32>.size else {
      throw VisionError.runtime("試驗模型張量形狀或數量不符")
    }
  }
}

/// Camera independent. One serial inference queue owns each runner.
final class IOSObjectModel {
  private let interpreter: TFLiteModelRunner
  let inputSize, modelClassCount, anchorCount, channels: Int
  let transposed: Bool
  private let classIds: [Int]
  var timingProbe: ((String) -> Void)?
  var bufferState: String {
    "input=\(interpreter.inputByteCount)B output=\(interpreter.outputByteCount)B"
  }

  init(path: String, ids: [Int], threads: Int32, tensorContract: [String: Any]? = nil) throws {
    let contract = try IOSObjectModelContract.resolve(path: path, ids: ids, wire: tensorContract)
    // The bundled asset was already verified by the Dart model cache; also
    // enforce the exact artifact at this native boundary before allocation.
    try contract.validateFile(path: path)
    let next = try TFLiteModelRunner(modelPath: path, threadCount: threads)
    try contract.validateTensors(input: next.inputShape, output: next.outputShape,
      inputCount: next.inputTensorCount, outputCount: next.outputTensorCount,
      inputBytes: next.inputByteCount, outputBytes: next.outputByteCount)
    let output = next.outputShape
    let layout = try IOSModelInputLayout(shape: next.inputShape)
    guard output.count == 3 else { throw VisionError.badOutputShape(output) }
    let count = contract.ids.count
    guard count > 0 else { throw VisionError.badOutputShape(output) }
    guard ids.isEmpty || ids.count == count else {
      throw VisionError.badClassMap(expected: count, actual: ids.count)
    }
    interpreter = next
    inputSize = layout.side
    modelClassCount = count
    anchorCount = contract.outputShape[2]
    channels = count + 4
    transposed = false
    classIds = ids
  }

  static func loadPrimary(path: String, ids: [Int], threads: Int32, contract: [String: Any]?) throws -> IOSObjectModel {
    guard URL(fileURLWithPath: path).lastPathComponent == IOSObjectModelContract.primary.file else {
      throw VisionError.runtime("只可使用自訂主模型")
    }
    return try IOSObjectModel(path: path, ids: ids, threads: threads, tensorContract: contract)
  }

  func detect(_ pixelBuffer: CVPixelBuffer, rotation: Int, threshold: Float32, restrictedAuxiliary: Bool = false) throws
    -> (IOSPreparedFrame, [Float32], IOSDecodeResult, [IOSDetection], Double) {
    let totalStart = timingProbe == nil ? nil : CFAbsoluteTimeGetCurrent()
    let prepared = try IOSFramePreprocessor.prepare(
      pixelBuffer: pixelBuffer,
      inputSize: inputSize,
      rotationDegrees: rotation
    )
    let start = CFAbsoluteTimeGetCurrent()
    let values = try interpreter.invoke(input: prepared.values)
    let inferenceMs = (CFAbsoluteTimeGetCurrent() - start) * 1_000
    guard values.count == anchorCount * channels else {
      throw VisionError.outputSize(expected: anchorCount * channels, actual: values.count)
    }
    let decoded = IOSYoloDecoder.decode(
      values: values,
      anchors: anchorCount,
      classes: modelClassCount,
      transposed: transposed,
      threshold: threshold,
      inputSize: inputSize,
      sourceWidth: prepared.uprightWidth,
      sourceHeight: prepared.uprightHeight,
      scaledWidth: prepared.scaledWidth,
      scaledHeight: prepared.scaledHeight,
      padX: prepared.padX,
      padY: prepared.padY,
      classIds: classIds,
      validateRawScores: true,
      reportedIds: restrictedAuxiliary ? IOS26RuntimeOutput.auxiliarySet : nil
    )
    let candidates = IOSYoloDecoder.nonMaximumSuppression(
      decoded.detections,
      iouThreshold: 0.45,
      maximum: 100, prioritizePilot: true
    )

    if let probe = timingProbe, let totalStart {
      let finish = CFAbsoluteTimeGetCurrent()
      probe(String(format: "model classes=%d preprocessMs=%.1f inferenceMs=%.1f decodeMs=%.1f", modelClassCount, (start - totalStart) * 1000, inferenceMs, (finish-start) * 1000 - inferenceMs))
    }
    return (prepared, values, decoded, candidates, inferenceMs)
  }
}

// Shared by the real scheduler and the deterministic boundary tests. Times
// are monotonic seconds. Do not substitute the detector's invoke-only time.
enum DualFrameTiming {
  static func fresh(_ age: Double) -> Bool { (0...0.85).contains(age) }
  static func slow(_ work: Double) -> Bool { work > 0.7 }
  static func interval(dual: Bool, hot: Bool, overloaded: Bool) -> Double {
    dual ? (hot || overloaded ? 0.65 : 0.12) : (hot ? 0.65 : 0.0)
  }
}

/// The complete 80-channel COCO tensor is verified and decoded normally.
enum IOS26RuntimeOutput {
  static let auxiliaryIds = [6, 11]
  static let auxiliarySet = Set(auxiliaryIds)
  static func boxes(_ boxes: [IOSDetection], auxiliary: Bool) -> [IOSDetection] {
    auxiliary ? boxes.filter { auxiliarySet.contains($0.id) } : boxes
  }
}

/// The serial queue owns exactly one primary and, if available, one auxiliary.
final class IOSDualDetector {
  typealias Result = (IOSPreparedFrame, [Float32], IOSDecodeResult, [IOSDetection], Double)
  private let primary: IOSObjectModel
  private let auxiliaryPath: String?
  private var auxiliary: IOSObjectModel?
  private let clock: () -> Double
  private var timingProbe: ((String) -> Void)?
  private var next = 0
  private var conditionalEvidence = IOSConditionalSpeechEvidence()
  private var auxPressure = Streak(), primaryPressure = Streak(), primaryExpiry = Streak()
  private var lastPrimaryCost = Double.infinity, lastAuxCost = Double.infinity
  private var lastPrimaryFinish = -Double.infinity, lastAuxAttempt = -Double.infinity
  private var restrictedAt = -Double.infinity, successfulRestricted = 0, primarySinceAux = 0
  private var snapshots: [Int: (at: Double, view: Int64, boxes: [IOSDetection])] = [:]
  private var lastFrame = -Double.infinity, lastCompleted = -Double.infinity
  private var coolingScore = 0
  private var pressure = Streak(), good = Streak(), pausedGood = Streak()
  private var retryAt = -Double.infinity, retryIndex = 0
  private var primaryRetryAt = -Double.infinity, primaryRetryIndex = 0
  private var coolSince: Double?
  private static let retryDelays = [5.0, 10.0, 20.0, 30.0]
  private(set) var mode: String
  private(set) var reason: String
  private(set) var evidenceAgeMs = 0.0

  private struct Streak {
    var count = 0
    var first = 0.0, last = -Double.infinity
    mutating func add(_ t: Double, maximumGap: Double = .infinity, beganAt: Double? = nil) {
      // A slow invocation itself is still work, not an interruption. For
      // pressure, measure the gap BEFORE work; keep actual completion spacing
      // for recovery evidence.
      if (beganAt ?? t) - last > maximumGap { count = 0 }
      if count == 0 { first = t }
      last = t; count += 1
    }
    func meets(_ n: Int, _ span: Double, at t: Double) -> Bool { count >= n && t - first >= span }
  }
  static let pausedMetadata: [String: Any] = ["modelMode": "recognition_paused",
    "modelModeReason": "primary_unavailable", "supportedClassIds": [Int](),
    "observedClassIds": [Int](), "modelEvidenceAgeMs": 0.0]
  var supportedIds: [Int] {
    if mode == "dual_trial" { return (IOSObjectModelContract.primary.ids + IOSObjectModelContract.auxiliary.ids).sorted() }
    if mode == "dual_restricted" { return (IOSObjectModelContract.primary.ids + IOS26RuntimeOutput.auxiliaryIds).sorted() }
    return mode == "primary_only" ? IOSObjectModelContract.primary.ids.sorted() : []
  }
  var metadata: [String: Any] {
    let now = clock()
    let observed = snapshots.filter { DualFrameTiming.fresh(now - $0.value.at) }.keys.flatMap {
      $0 == 0 ? IOSObjectModelContract.primary.ids : (mode == "dual_trial" ? IOSObjectModelContract.auxiliary.ids : IOS26RuntimeOutput.auxiliaryIds)
    }
    return ["modelMode": mode, "modelModeReason": reason, "supportedClassIds": supportedIds,
      "observedClassIds": Array(Set(observed)).sorted(), "modelEvidenceAgeMs": evidenceAgeMs]
  }
  init(primary: IOSObjectModel, auxiliaryPath: String?, dualRequested: Bool = true,
       clock: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
    self.primary = primary; self.auxiliaryPath = dualRequested ? auxiliaryPath : nil; self.clock = clock
    mode = "primary_only"; reason = dualRequested ? "auxiliary_unavailable" : "primary_requested"
    if dualRequested, let path = auxiliaryPath {
      let c = IOSObjectModelContract.auxiliary
      auxiliary = try? IOSObjectModel(path: path, ids: c.ids, threads: 2, tensorContract: c.wire)
      if auxiliary != nil { mode = "dual_trial"; reason = "both_loaded" }
      else { scheduleAuxRetry(clock()) }
    }
  }
  func observeTimings(_ probe: ((String) -> Void)?) {
    timingProbe = probe; primary.timingProbe = probe; auxiliary?.timingProbe = probe
  }
  func invalidate() { snapshots.removeAll(); conditionalEvidence.reset(); evidenceAgeMs = 0 }
  private func switchMode(_ target: String, _ why: String) {
    if target != mode || why != reason { timingProbe?("mode=\(target) reason=\(why)") }
    mode = target; reason = why; next = 0
    auxPressure = Streak(); primaryPressure = Streak(); primaryExpiry = Streak(); primarySinceAux = 0; successfulRestricted = 0
    invalidate(); pressure = Streak(); good = Streak(); pausedGood = Streak(); coolSince = nil
  }
  private func scheduleAuxRetry(_ now: Double) {
    retryAt = now + Self.retryDelays[retryIndex]
    retryIndex = min(retryIndex + 1, Self.retryDelays.count - 1)
    good = Streak()
  }
  private func schedulePrimaryRetry(_ now: Double) {
    primaryRetryAt = now + Self.retryDelays[primaryRetryIndex]
    primaryRetryIndex = min(primaryRetryIndex + 1, Self.retryDelays.count - 1)
    pausedGood = Streak()
  }
  private func pause(_ why: String, _ now: Double) {
    if mode != "recognition_paused" || reason != why { switchMode("recognition_paused", why); schedulePrimaryRetry(now) }
  }
  private func restrict(_ why: String, _ now: Double) {
    switchMode("dual_restricted", why); restrictedAt = now; lastAuxAttempt = now
  }
  private func narrow(_ why: String, _ now: Double) {
    switchMode("primary_only", why); scheduleAuxRetry(now)
  }
  private func coolScore(hot: Bool, slow: Bool, expired: Bool) {
    // Cooling is independent of a mode switch. Pressure saturates at the
    // original four-point scale; only an actually completed healthy frame
    // repays one point. The 120/650ms gate itself is unchanged.
    if hot { coolingScore = min(4, coolingScore + 1) }
    if slow || expired { coolingScore = min(4, coolingScore + 2) }
    else if !hot { coolingScore = max(0, coolingScore - 1) }
  }
  private func notePressure(_ stressed: Bool, now: Double, beganAt: Double? = nil) -> Bool {
    if stressed { pressure.add(now, maximumGap: 2.5, beganAt: beganAt) } else { pressure = Streak() }
    return pressure.meets(4, 2, at: now)
  }
  func infer(_ pixels: CVPixelBuffer, rotation: Int, threshold: Float, at: Double,
             view: Int64, thermal override: ProcessInfo.ThermalState? = nil) throws -> Result? {
    let now = clock(), thermal = override ?? ProcessInfo.processInfo.thermalState
    if thermal == .critical {
      pause("critical_thermal", now); coolSince = nil; pausedGood = Streak()
      return nil
    }
    guard now.isFinite, at.isFinite, at > lastFrame, now >= at else { return nil }
    lastFrame = at
    let hot = thermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    if mode == "recognition_paused" {
      if hot { coolSince = nil; pausedGood = Streak(); return nil }
      if coolSince == nil { coolSince = now }
    }
    let interval = DualFrameTiming.interval(dual: true, hot: hot,
      overloaded: coolingScore > 0 || mode != "dual_trial")
    guard now - lastCompleted >= interval else { return nil }
    // A gap in admitted work is not continuous load, but it is not evidence
    // that the load has improved either. Keep the current mode and cooling.
    if mode != "recognition_paused" && now - lastCompleted > 2.5 {
      pressure = Streak(); primaryPressure = Streak(); primaryExpiry = Streak(); auxPressure = Streak()
      good = Streak(); primarySinceAux = 0; successfulRestricted = 0
      invalidate()
    }
    if !DualFrameTiming.fresh(now - at) {
      invalidate(); good = Streak(); pausedGood = Streak()
      // Only distinct, admitted frames contribute; a busy mailbox does not
      // get to score every camera callback while waiting for cooldown.
      lastCompleted = now; coolScore(hot: hot, slow: false, expired: true)
      if mode != "recognition_paused", notePressure(true, now: now) {
        if mode == "dual_trial" || mode == "dual_restricted" { narrow("sustained_expiry", now) }
        else { pause("primary_expired", now) }
      }
      return nil
    }
    var auxProbe = false, i = 0
    if mode == "recognition_paused" {
      guard now >= primaryRetryAt, let since = coolSince, now - since >= 5 else { return nil }
    } else if mode == "dual_trial" {
      i = next; next = 1 - next
    } else if mode == "dual_restricted" {
      // Reserve the next primary turn. Never queue another camera frame. A
      // non-preemptible interpreter can exceed the estimate; if it does, remove
      // auxiliary work rather than extending evidence freshness or delaying again.
      let reserve = 0.65 + max(0.20, lastAuxCost)
      if !hot, primarySinceAux >= 4, now - lastAuxAttempt >= 5,
         lastPrimaryCost <= 0.35, lastAuxCost <= 0.35,
         now - lastPrimaryFinish >= 0, now + reserve <= lastPrimaryFinish + 1.8 {
        i = 1; primarySinceAux = 0; lastAuxAttempt = now
      }
    } else if !hot, let path = auxiliaryPath, now >= retryAt, now - good.last <= 2.5, good.meets(4, 5, at: good.last) {
      if auxiliary == nil {
        let c = IOSObjectModelContract.auxiliary
        auxiliary = try? IOSObjectModel(path: path, ids: c.ids, threads: 2, tensorContract: c.wire)
        auxiliary?.timingProbe = timingProbe
      }
      if auxiliary != nil { i = 1; auxProbe = true }
      else { scheduleAuxRetry(now) }
    }
    let result: Result
    do {
      let model: IOSObjectModel
      if i == 0 { model = primary }
      else if let a = auxiliary { model = a }
      else { narrow("auxiliary_unavailable", now); return nil }
      result = try model.detect(pixels, rotation: rotation, threshold: max(threshold, i == 0 ? 0.30 : 0.45),
        restrictedAuxiliary: i == 1 && mode != "dual_trial")
    } catch {
      lastCompleted = clock()
      if i == 1 { auxiliary = nil; narrow("auxiliary_error", lastCompleted) }
      else if mode == "recognition_paused" { invalidate(); schedulePrimaryRetry(lastCompleted) }
      else { pause("primary_error", lastCompleted) }
      return nil
    }
    let completed = clock()
    lastCompleted = completed
    let endThermal = override ?? ProcessInfo.processInfo.thermalState
    if endThermal == .critical { pause("critical_thermal", completed); return nil }
    let endHot = hot || endThermal.rawValue >= ProcessInfo.ThermalState.serious.rawValue
    let expired = !DualFrameTiming.fresh(completed - at)
    let slow = DualFrameTiming.slow(completed - now)
    let cost = completed - now
    if i == 0 { lastPrimaryCost = cost; lastPrimaryFinish = completed }
    else { lastAuxCost = cost }
    coolScore(hot: endHot, slow: slow, expired: expired)
    if mode == "recognition_paused" {
      guard !expired, !endHot else {
        invalidate(); schedulePrimaryRetry(completed); if endHot { coolSince = nil }; return nil
      }
      pausedGood.add(completed, maximumGap: 2.5)
      if pausedGood.meets(2, 0.65, at: completed) {
        switchMode("primary_only", "primary_recovered"); primaryRetryIndex = 0
        retryAt = max(retryAt, completed + 5)
      }
      return nil // publish only new primary evidence on the next frame
    }
    if mode == "dual_trial" {
      // A quick auxiliary frame must not hide a bad primary, or vice versa.
      if i == 0 {
        if expired { primaryExpiry.add(completed, maximumGap: 4, beganAt: now); next = 0 } else { primaryExpiry = Streak() }
        if slow || expired { primaryPressure.add(completed, maximumGap: 4, beganAt: now) } else { primaryPressure = Streak() }
      } else if expired || slow { auxPressure.add(completed, maximumGap: 4, beganAt: now) } else { auxPressure = Streak() }
      if notePressure(slow || expired || endHot, now: completed, beganAt: now) ||
         auxPressure.meets(4, 2, at: completed) || primaryPressure.meets(4, 2, at: completed) || primaryExpiry.meets(4, 2, at: completed) {
        if endHot || primaryExpiry.meets(4, 2, at: completed) || !lastAuxCost.isFinite || lastAuxCost > 0.35 {
          narrow(endHot ? "sustained_thermal" : (expired ? "sustained_expiry" : "sustained_load"), completed)
        } else { restrict(expired ? "restricted_expiry" : "restricted_load", completed) }
        return nil
      }
    } else if mode == "dual_restricted" {
      if i == 1 {
        guard !expired, !endHot, cost <= 0.35 else { narrow("auxiliary_budget", completed); return nil }
        successfulRestricted += 1
        if successfulRestricted >= 2, completed - restrictedAt >= 12,
           good.meets(4, 5, at: good.last), now - good.last <= 2.5 {
          switchMode("dual_trial", "auxiliary_recovered"); retryIndex = 0
          return nil // discard probe/prior boxes; next accepted frame is primary
        }
      } else {
        if notePressure(slow || expired || endHot, now: completed, beganAt: now) {
          narrow(endHot ? "sustained_thermal" : (expired ? "sustained_expiry" : "sustained_load"), completed)
          return nil
        }
        if !slow && !expired && !endHot {
          good.add(completed, maximumGap: 2.5); primarySinceAux += 1
        } else { good = Streak(); primarySinceAux = 0; successfulRestricted = 0 }
      }
    } else if auxProbe {
      if !expired && cost <= 0.35 && !endHot {
        restrict("restricted_recovery", completed)
      } else {
        narrow("auxiliary_probe_slow", completed)
      }
      return nil  // never publish the probe or cached auxiliary data on a transition
    } else {
      if notePressure(expired, now: completed, beganAt: now) { pause("primary_expired", completed); return nil }
      if !expired && !slow && !endHot { good.add(completed, maximumGap: 2.5) }
      else { good = Streak() }
    }
    guard !expired else { invalidate(); return nil }
    let observedBoxes: [IOSDetection]
    if i == 1 && mode == "dual_trial" { observedBoxes = conditionalEvidence.observe(result.3, at: at, view: view) }
    else { observedBoxes = IOS26RuntimeOutput.boxes(result.3, auxiliary: i == 1) }
    snapshots[i] = (at, view, observedBoxes)
    snapshots = snapshots.filter { $0.value.view == view && DualFrameTiming.fresh(completed - $0.value.at) }
    evidenceAgeMs = max(0, at - (snapshots.values.map { $0.at }.min() ?? at)) * 1000
    let boxes = IOSYoloDecoder.nonMaximumSuppression(snapshots.values.flatMap { $0.boxes },
      iouThreshold: 0.45, maximum: 100, prioritizePilot: true)
    return (result.0, result.1, result.2, IOSCocoPolicy.suppressOverlappingConditionalSpeech(boxes), result.4)
  }
}


// COCO class IDs use the frozen registry; person/bicycle retain old IDs.
// A and primary classes survive the 100-box cap ahead of B/C. Class-aware
// NMS remains per exact label; even overlapping person/bicycle are distinct.
enum IOSCocoPolicy {
  static let automatic: Set<Int> = [6,11,57,58,60,62]
  static let conditional: Set<Int> = [61,64,65,66,67,68,69,70,71,72,73,74,79,80,81,83,87,91,111,112,113,114,115]
  static let primaryIds = Set(IOSObjectModelContract.primary.ids)
  static func retentionRank(_ id: Int) -> Int {
    if primaryIds.contains(id) || automatic.contains(id) { return 0 }
    return conditional.contains(id) ? 1 : 2
  }
  static func center(_ box: IOSDetection) -> Bool {
    box.cx - box.width / 2 >= 1.0 / 3.0 && box.cx + box.width / 2 <= 2.0 / 3.0
  }

  // A specific generic/part pair may refer to the same physical observation.
  // Do not remove boxes or query evidence, infer identity, or suppress A/custom.
  // For confirmed B speech only, prefer the existing custom cue if it covers
  // the same region (same established IoU rule). Keep nonoverlapping boxes.
  static func suppressOverlappingConditionalSpeech(_ boxes: [IOSDetection]) -> [IOSDetection] {
    let possibleCustom: [Int: Set<Int>] = [
      66: [20],        // stop sign / pictogram
      65: [56], 67: [56], // hydrant or meter / fixed pole
      79: [31], 81: [31], 83: [31], // bags/luggage / cargo
    ]
    return boxes.map { box in
      guard box.conditionalSpeechConfirmed, let ids = possibleCustom[box.id],
            boxes.contains(where: { ids.contains($0.id) && $0.score >= box.score && IOSYoloDecoder.intersectionOverUnion($0, box) > 0.45 })
      else { return box }
      var copy = box
      copy.conditionalSpeechConfirmed = false
      copy.conditionalSpeechScore = 0
      return copy
    }
  }
}

/// Two consecutive actual auxiliary results in the same reliable view.
/// Reuses the established 0.85s snapshot validity and NMS IoU, not a distance
/// or hazard estimate. Missing or shifted observations reset eligibility.
struct IOSConditionalSpeechEvidence {
  private var previous: (at: Double, view: Int64, boxes: [IOSDetection])?
  mutating func reset() { previous = nil }
  mutating func observe(_ boxes: [IOSDetection], at: Double, view: Int64) -> [IOSDetection] {
    let current = boxes.filter { IOSCocoPolicy.conditional.contains($0.id) &&
      IOSCocoPolicy.center($0) }
    let old = previous.flatMap { p in p.view == view && at > p.at && at - p.at <= 0.85 ? p.boxes : nil } ?? []
    previous = (at, view, current)
    return boxes.map { box in
      var copy = box
      let matched = old.filter { $0.id == box.id && IOSYoloDecoder.intersectionOverUnion($0, box) > 0.45 }.map(\.score).max()
      copy.conditionalSpeechConfirmed = IOSCocoPolicy.conditional.contains(box.id) && IOSCocoPolicy.center(box) && matched != nil
      // Pass the weaker score so the current user speech threshold applies
      // to BOTH captures, even if the setting has changed.
      copy.conditionalSpeechScore = copy.conditionalSpeechConfirmed ? min(box.score, matched ?? 0) : 0
      return copy
    }
  }
}

// MARK: Preprocessing

struct IOSPreparedFrame {
  let values: [Float32]
  let rawWidth: Int
  let rawHeight: Int
  let uprightWidth: Int
  let uprightHeight: Int
  let scaledWidth: Int
  let scaledHeight: Int
  let padX: Int
  let padY: Int
  let format: String
  let stats: String
}

enum IOSFramePreprocessor {
  static func rotatedSize(width: Int, height: Int, degrees: Int) -> (Int, Int) {
    let rotation = ((degrees % 360) + 360) % 360
    return rotation == 90 || rotation == 270 ? (height, width) : (width, height)
  }

  static func sourcePoint(
    uprightX: Int,
    uprightY: Int,
    rawWidth: Int,
    rawHeight: Int,
    degrees: Int
  ) -> (Int, Int) {
    switch ((degrees % 360) + 360) % 360 {
    case 90: return (uprightY, rawHeight - 1 - uprightX)
    case 180: return (rawWidth - 1 - uprightX, rawHeight - 1 - uprightY)
    case 270: return (rawWidth - 1 - uprightY, uprightX)
    default: return (uprightX, uprightY)
    }
  }

  static func prepare(
    pixelBuffer: CVPixelBuffer,
    inputSize: Int,
    rotationDegrees: Int
  ) throws -> IOSPreparedFrame {
    guard inputSize > 0 else { throw VisionError.inputSize }
    let rotation = ((rotationDegrees % 360) + 360) % 360
    guard [0, 90, 180, 270].contains(rotation) else { throw VisionError.pixelFormat }
    guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2 else { throw VisionError.pixelFormat }
    let formatType = CVPixelBufferGetPixelFormatType(pixelBuffer)
    guard formatType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange ||
      formatType == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange else { throw VisionError.pixelFormat }
    let fullRange = formatType == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    let matrix = CVBufferCopyAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
    // ARKit normally supplies an explicit matrix; reject unknown matrices
    // rather than silently applying a different colour conversion.
    guard matrix == nil || matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String ||
      matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String else { throw VisionError.pixelFormat }
    let bt709 = matrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String
    CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

    let width = CVPixelBufferGetWidth(pixelBuffer)
    let height = CVPixelBufferGetHeight(pixelBuffer)
    let (uprightWidth, uprightHeight) = rotatedSize(
      width: width,
      height: height,
      degrees: rotationDegrees
    )
    guard width > 0, height > 0, uprightWidth > 0, uprightHeight > 0,
      let yAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
      let uvAddress = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1)
    else { throw VisionError.pixelFormat }

    let y = yAddress.assumingMemoryBound(to: UInt8.self)
    let uv = uvAddress.assumingMemoryBound(to: UInt8.self)
    let yStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
    let uvStride = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
    // Match the export/evaluation letterbox: rounded dimensions and a bilinear
    // resize with half-pixel centres. Picking only the top-left source pixel
    // aliases fine structures, especially in ARKit's larger camera frames.
    let scale = min(Double(inputSize) / Double(uprightWidth), Double(inputSize) / Double(uprightHeight))
    let scaledWidth = max(1, Int((Double(uprightWidth) * scale).rounded(.toNearestOrEven)))
    let scaledHeight = max(1, Int((Double(uprightHeight) * scale).rounded(.toNearestOrEven)))
    let padX = (inputSize - scaledWidth) / 2
    let padY = (inputSize - scaledHeight) / 2
    let pad = Float32(114.0 / 255.0)
    var values = [Float32](repeating: pad, count: inputSize * inputSize * 3)

    func sample(_ ux: Int, _ uy: Int) -> (Float32, Float32, Float32) {
      let (sx, sy) = sourcePoint(uprightX: ux, uprightY: uy,
        rawWidth: width, rawHeight: height, degrees: rotation)
      let chroma = (sy / 2) * uvStride + (sx / 2) * 2
      return CameraImageMath.rgb(y: Double(y[sy * yStride + sx]), cb: Double(uv[chroma]),
        cr: Double(uv[chroma + 1]), fullRange: fullRange, bt709: bt709)
    }
    func position(_ index: Int, _ source: Int, _ destination: Int) -> (Int, Int, Float32) {
      let coordinate = max(0, min(Double(source - 1),
        (Double(index) + 0.5) * Double(source) / Double(destination) - 0.5))
      let lower = Int(coordinate)
      return (lower, min(source - 1, lower + 1), Float32(coordinate - Double(lower)))
    }
    let columns = (0..<scaledWidth).map { position($0, uprightWidth, scaledWidth) }
    var minimum = Float32.greatestFiniteMagnitude
    var maximum = -Float32.greatestFiniteMagnitude
    for dy in 0..<scaledHeight {
      let (y0, y1, ty) = position(dy, uprightHeight, scaledHeight)
      for dx in 0..<scaledWidth {
        let (x0, x1, tx) = columns[dx]
        let a = sample(x0, y0), b = sample(x1, y0)
        let c = sample(x0, y1), d = sample(x1, y1)
        func interpolate(_ a: Float32, _ b: Float32, _ c: Float32, _ d: Float32) -> Float32 {
          let top = a + (b - a) * tx
          let bottom = c + (d - c) * tx
          return top + (bottom - top) * ty
        }
        let r = interpolate(a.0, b.0, c.0, d.0)
        let g = interpolate(a.1, b.1, c.1, d.1)
        let bValue = interpolate(a.2, b.2, c.2, d.2)
        let index = ((padY + dy) * inputSize + padX + dx) * 3
        values[index] = r
        values[index + 1] = g
        values[index + 2] = bValue
        minimum = min(minimum, min(r, min(g, bValue)))
        maximum = max(maximum, max(r, max(g, bValue)))
      }
    }
    if minimum == Float32.greatestFiniteMagnitude { minimum = pad; maximum = pad }
    let format = "NV12 \(width)x\(height) rot=\(rotation) full=\(fullRange) 709=\(bt709) resize=bilinear yStride=\(yStride) uvStride=\(uvStride)"
    let stats = String(format: "count=%d [%.3f,%.3f]", values.count, minimum, maximum)
    return IOSPreparedFrame(
      values: values,
      rawWidth: width,
      rawHeight: height,
      uprightWidth: uprightWidth,
      uprightHeight: uprightHeight,
      scaledWidth: scaledWidth,
      scaledHeight: scaledHeight,
      padX: padX,
      padY: padY,
      format: format,
      stats: stats
    )
  }

  private static func clamp01(_ value: Float32) -> Float32 { min(1, max(0, value)) }
}

// MARK: YOLO decode and NMS

struct IOSDetection {
  let id: Int
  let score: Float32
  let cx: Float32
  let cy: Float32
  let width: Float32
  let height: Float32
  var conditionalSpeechConfirmed: Bool = false
  var conditionalSpeechScore: Float32 = 0

  var dictionary: [String: Any] {
    [
      "id": id, "score": Double(score), "cx": Double(cx), "cy": Double(cy),
      "w": Double(width), "h": Double(height),
      "conditionalSpeechConfirmed": conditionalSpeechConfirmed,
      "conditionalSpeechScore": Double(conditionalSpeechScore),
    ]
  }
}

struct IOSDecodeResult {
  let detections: [IOSDetection]
  let maximumScore: Float32
  let minimumScore: Float32
  let invalidCount: Int
  let invalidSample: String?
  let invalidByReason: [String: Int]
  let stats: String
}

enum IOSYoloDecoder {
  static func decode(
    values: [Float32],
    anchors: Int,
    classes: Int,
    transposed: Bool,
    threshold: Float32,
    inputSize: Int,
    sourceWidth: Int,
    sourceHeight: Int,
    scaledWidth: Int,
    scaledHeight: Int,
    padX: Int,
    padY: Int,
    classIds: [Int],
    validateRawScores: Bool = false,
    reportedIds: Set<Int>? = nil
  ) -> IOSDecodeResult {
    var detections: [IOSDetection] = []
    var topScore: Float32 = 0
    var minimumScore: Float32 = 1
    var invalid = 0
    var invalidSample: String?
    var reasons: [String: Int] = [:]
    guard anchors > 0, classes > 0, classes <= Int.max - 4,
          (classIds.isEmpty || classIds.count == classes),
          inputSize > 0, scaledWidth > 0, scaledHeight > 0 else {
      return IOSDecodeResult(detections: [], maximumScore: 0, minimumScore: 0,
        invalidCount: 1, invalidSample: "invalid_tensor_layout",
        invalidByReason: ["invalid_tensor_layout": 1], stats: "invalid tensor layout")
    }
    let stride = classes + 4
    guard anchors <= values.count / stride, values.count == anchors * stride else {
      return IOSDecodeResult(detections: [], maximumScore: 0, minimumScore: 0,
        invalidCount: 1, invalidSample: "invalid_tensor_size",
        invalidByReason: ["invalid_tensor_size": 1], stats: "invalid tensor size")
    }

    func value(anchor: Int, channel: Int) -> Float32 {
      transposed ? values[anchor * stride + channel] : values[channel * anchors + anchor]
    }

    for anchor in 0..<anchors {
      var bestClass = -1
      var bestScore = -Float32.greatestFiniteMagnitude
      var validScores = true
      for classIndex in 0..<classes {
        let score = value(anchor: anchor, channel: 4 + classIndex)
        if validateRawScores && (!score.isFinite || !(0...1).contains(score)) {
          validScores = false
        }
        if reportedIds == nil {
          if score > topScore { topScore = score }
          if score < minimumScore { minimumScore = score }
        }
        if score > bestScore { bestScore = score; bestClass = classIndex }
      }
      if !validScores {
        invalid += 1; reasons["score_out_of_range", default: 0] += 1
        if invalidSample == nil { invalidSample = "invalid raw class score at anchor \(anchor)" }
        continue
      }
      if bestScore < threshold || bestClass < 0 { continue }
      // Argmax runs across all channels, including disabled COCO classes.
      // Do not let a lower-scoring person/bicycle replace a disabled winner.
      let appId = classIds.isEmpty ? bestClass : classIds[bestClass]
      if appId < 0 { continue }
      if let reportedIds {
        guard reportedIds.contains(appId) else { continue }
        topScore = max(topScore, bestScore); minimumScore = min(minimumScore, bestScore)
      }
      let cx = value(anchor: anchor, channel: 0)
      let cy = value(anchor: anchor, channel: 1)
      let width = value(anchor: anchor, channel: 2)
      let height = value(anchor: anchor, channel: 3)
      let reason: String?
      if !bestScore.isFinite || bestScore < 0 || bestScore > 1 {
        reason = "score_out_of_range"
      } else if !cx.isFinite || !cy.isFinite || !width.isFinite || !height.isFinite {
        reason = "non_finite_coord"
      } else if width <= 0 || height <= 0 {
        reason = "non_positive_wh"
      } else {
        reason = nil
      }
      if let reason {
        invalid += 1
        reasons[reason, default: 0] += 1
        if invalidSample == nil {
          invalidSample = "[\(reason)] score=\(bestScore) cx=\(cx) cy=\(cy) w=\(width) h=\(height) anchor=\(anchor)"
        }
        continue
      }

      let side = Float32(inputSize)
      let x1 = min(1, max(0, ((cx - width / 2) * side - Float32(padX)) / Float32(scaledWidth)))
      let y1 = min(1, max(0, ((cy - height / 2) * side - Float32(padY)) / Float32(scaledHeight)))
      let x2 = min(1, max(0, ((cx + width / 2) * side - Float32(padX)) / Float32(scaledWidth)))
      let y2 = min(1, max(0, ((cy + height / 2) * side - Float32(padY)) / Float32(scaledHeight)))
      if x2 <= x1 || y2 <= y1 { continue }
      detections.append(IOSDetection(
        id: appId,
        score: bestScore,
        cx: (x1 + x2) / 2,
        cy: (y1 + y2) / 2,
        width: x2 - x1,
        height: y2 - y1
      ))
    }

    if minimumScore == 1, topScore == 0 { minimumScore = 0 }
    let details = String(
      format: "topAll=%.3f transposed=%@ stride=%d anchors=%d classes=%d geo=%dx%d->%dx%d pad=%d,%d",
      topScore, transposed.description, stride, anchors, classes,
      sourceWidth, sourceHeight, scaledWidth, scaledHeight, padX, padY
    )
    return IOSDecodeResult(
      detections: detections,
      maximumScore: topScore,
      minimumScore: minimumScore,
      invalidCount: invalid,
      invalidSample: invalidSample,
      invalidByReason: reasons,
      stats: details
    )
  }

  static func nonMaximumSuppression(
    _ input: [IOSDetection],
    iouThreshold: Float32,
    maximum: Int, prioritizePilot: Bool = false
  ) -> [IOSDetection] {
    let sorted = input.sorted { a, b in
      if prioritizePilot {
        let ar = IOSCocoPolicy.retentionRank(a.id), br = IOSCocoPolicy.retentionRank(b.id)
        if ar != br { return ar < br }
      }
      return a.score > b.score
    }
    var kept: [IOSDetection] = []
    for candidate in sorted {
      if kept.count >= maximum { break }
      let overlaps = kept.contains { other in
        other.id == candidate.id && intersectionOverUnion(other, candidate) > iouThreshold
      }
      if !overlaps { kept.append(candidate) }
    }
    return kept
  }

  static func intersectionOverUnion(_ a: IOSDetection, _ b: IOSDetection) -> Float32 {
    let ax1 = a.cx - a.width / 2, ay1 = a.cy - a.height / 2
    let ax2 = a.cx + a.width / 2, ay2 = a.cy + a.height / 2
    let bx1 = b.cx - b.width / 2, by1 = b.cy - b.height / 2
    let bx2 = b.cx + b.width / 2, by2 = b.cy + b.height / 2
    let intersectionWidth = min(ax2, bx2) - max(ax1, bx1)
    let intersectionHeight = min(ay2, by2) - max(ay1, by1)
    if intersectionWidth <= 0 || intersectionHeight <= 0 { return 0 }
    let intersection = intersectionWidth * intersectionHeight
    let union = a.width * a.height + b.width * b.height - intersection
    return union > 0 ? intersection / union : 0
  }

  static func shouldSampleStats(completed: Int64) -> Bool {
    completed == 1 || (completed > 0 && completed % 100 == 0)
  }

  static func stats(_ values: [Float32]) -> String {
    guard let minimum = values.min(), let maximum = values.max() else { return "empty" }
    let nonFinite = values.reduce(0) { $0 + ($1.isFinite ? 0 : 1) }
    return String(format: "count=%d nonFinite=%d [%.3f,%.3f]", values.count, nonFinite, minimum, maximum)
  }
}

/// Small Swift owner for the official TensorFlow Lite C runtime. Keeping all
/// native pointers in one object makes destruction order explicit: interpreter
/// first, then delegate/options, and model last.
/// Camera preprocessing produces interleaved RGB; newer LiteRT exports use planar RGB.
struct IOSModelInputLayout {
  let side: Int
  let channelsFirst: Bool

  init(shape: [Int]) throws {
    guard shape.count == 4, shape[0] == 1 else { throw VisionError.badInputShape(shape) }
    if shape[3] == 3, shape[1] > 0, shape[1] == shape[2] {
      side = shape[1]
      channelsFirst = false
    } else if shape[1] == 3, shape[2] > 0, shape[2] == shape[3] {
      side = shape[2]
      channelsFirst = true
    } else {
      throw VisionError.badInputShape(shape)
    }
  }

  func packRGB(_ values: [Float32]) throws -> [Float32] {
    let pixels = side * side
    guard values.count == pixels * 3 else {
      throw VisionError.outputSize(expected: pixels * 3, actual: values.count)
    }
    guard channelsFirst else { return values }
    var packed = [Float32](repeating: 0, count: values.count)
    for pixel in 0..<pixels {
      packed[pixel] = values[pixel * 3]
      packed[pixels + pixel] = values[pixel * 3 + 1]
      packed[2 * pixels + pixel] = values[pixel * 3 + 2]
    }
    return packed
  }
}

final class TFLiteModelRunner {
  private let model: OpaquePointer
  private let options: OpaquePointer
  private let interpreter: OpaquePointer
  private let xnnpackDelegate: UnsafeMutablePointer<TfLiteDelegate>?

  let inputShape: [Int]
  let outputShape: [Int]
  let inputTensorCount: Int
  let outputTensorCount: Int
  let inputByteCount: Int
  let outputByteCount: Int

  init(modelPath: String, threadCount: Int32) throws {
    guard let createdModel = modelPath.withCString({ TfLiteModelCreateFromFile($0) }) else {
      throw VisionError.runtime("無法讀取 TFLite 模型：\(modelPath)")
    }
    model = createdModel

    guard let createdOptions = TfLiteInterpreterOptionsCreate() else {
      TfLiteModelDelete(createdModel)
      throw VisionError.runtime("無法建立 TFLite InterpreterOptions")
    }
    options = createdOptions
    TfLiteInterpreterOptionsSetNumThreads(createdOptions, threadCount)

    var xnnOptions = TfLiteXNNPackDelegateOptionsDefault()
    xnnOptions.num_threads = threadCount
    let delegate = withUnsafePointer(to: &xnnOptions) { pointer in
      TfLiteXNNPackDelegateCreate(pointer)
    }
    xnnpackDelegate = delegate
    if let delegate {
      TfLiteInterpreterOptionsAddDelegate(createdOptions, delegate)
    }

    guard let createdInterpreter = TfLiteInterpreterCreate(createdModel, createdOptions) else {
      if let delegate { TfLiteXNNPackDelegateDelete(delegate) }
      TfLiteInterpreterOptionsDelete(createdOptions)
      TfLiteModelDelete(createdModel)
      throw VisionError.runtime("無法建立 TFLite Interpreter")
    }
    interpreter = createdInterpreter
    guard TfLiteInterpreterAllocateTensors(createdInterpreter) == kTfLiteOk else {
      TfLiteInterpreterDelete(createdInterpreter)
      if let delegate { TfLiteXNNPackDelegateDelete(delegate) }
      TfLiteInterpreterOptionsDelete(createdOptions)
      TfLiteModelDelete(createdModel)
      throw VisionError.runtime("TFLite 無法配置張量")
    }
    guard let input = TfLiteInterpreterGetInputTensor(createdInterpreter, 0),
      let output = TfLiteInterpreterGetOutputTensor(createdInterpreter, 0)
    else {
      TfLiteInterpreterDelete(createdInterpreter)
      if let delegate { TfLiteXNNPackDelegateDelete(delegate) }
      TfLiteInterpreterOptionsDelete(createdOptions)
      TfLiteModelDelete(createdModel)
      throw VisionError.runtime("TFLite 模型缺少輸入或輸出張量")
    }
    guard TfLiteTensorType(input) == kTfLiteFloat32,
      TfLiteTensorType(output) == kTfLiteFloat32
    else {
      TfLiteInterpreterDelete(createdInterpreter)
      if let delegate { TfLiteXNNPackDelegateDelete(delegate) }
      TfLiteInterpreterOptionsDelete(createdOptions)
      TfLiteModelDelete(createdModel)
      throw VisionError.runtime("目前只支援 Float32 輸入與輸出張量")
    }
    inputTensorCount = Int(TfLiteInterpreterGetInputTensorCount(createdInterpreter))
    outputTensorCount = Int(TfLiteInterpreterGetOutputTensorCount(createdInterpreter))
    inputShape = Self.shape(of: UnsafePointer(input))
    outputShape = Self.shape(of: output)
    inputByteCount = TfLiteTensorByteSize(input)
    outputByteCount = TfLiteTensorByteSize(output)
  }

  deinit {
    TfLiteInterpreterDelete(interpreter)
    if let xnnpackDelegate { TfLiteXNNPackDelegateDelete(xnnpackDelegate) }
    TfLiteInterpreterOptionsDelete(options)
    TfLiteModelDelete(model)
  }

  func invoke(input values: [Float32]) throws -> [Float32] {
    guard values.count * MemoryLayout<Float32>.size == inputByteCount,
      let inputTensor = TfLiteInterpreterGetInputTensor(interpreter, 0)
    else {
      throw VisionError.outputSize(
        expected: inputByteCount / MemoryLayout<Float32>.size,
        actual: values.count
      )
    }
    let inputValues = try IOSModelInputLayout(shape: inputShape).packRGB(values)
    let copied = inputValues.withUnsafeBytes { bytes in
      TfLiteTensorCopyFromBuffer(inputTensor, bytes.baseAddress, bytes.count)
    }
    guard copied == kTfLiteOk else { throw VisionError.runtime("複製模型輸入失敗") }
    guard TfLiteInterpreterInvoke(interpreter) == kTfLiteOk else {
      throw VisionError.runtime("TFLite 推理失敗")
    }
    guard let outputTensor = TfLiteInterpreterGetOutputTensor(interpreter, 0) else {
      throw VisionError.runtime("推理後找不到輸出張量")
    }
    var output = [Float32](
      repeating: 0,
      count: outputByteCount / MemoryLayout<Float32>.size
    )
    let outputStatus = output.withUnsafeMutableBytes { bytes in
      TfLiteTensorCopyToBuffer(outputTensor, bytes.baseAddress, bytes.count)
    }
    guard outputStatus == kTfLiteOk else { throw VisionError.runtime("複製模型輸出失敗") }
    return output
  }

  private static func shape(of tensor: UnsafePointer<TfLiteTensor>) -> [Int] {
    let dimensions = Int(TfLiteTensorNumDims(tensor))
    guard dimensions > 0 else { return [] }
    return (0..<dimensions).map { Int(TfLiteTensorDim(tensor, Int32($0))) }
  }
}

private enum VisionError: LocalizedError {
  case cameraUnavailable
  case cameraInputRejected
  case cameraOutputRejected
  case badInputShape([Int])
  case badOutputShape([Int])
  case badClassMap(expected: Int, actual: Int)
  case outputSize(expected: Int, actual: Int)
  case pixelFormat
  case inputSize
  case runtime(String)

  var errorDescription: String? {
    switch self {
    case .cameraUnavailable: return "找不到後置廣角相機"
    case .cameraInputRejected: return "無法把後置相機加入擷取工作階段"
    case .cameraOutputRejected: return "無法取得相機分析畫面"
    case let .badInputShape(shape): return "模型輸入形狀不支援：\(shape)；預期 [1,N,N,3] 或 [1,3,N,N] Float32"
    case let .badOutputShape(shape): return "模型輸出形狀不支援：\(shape)；預期三維 Float32"
    case let .badClassMap(expected, actual): return "類別映射長度錯誤：模型有 \(expected) 類，映射有 \(actual) 項"
    case let .outputSize(expected, actual): return "模型輸出大小錯誤：預期 \(expected)，實際 \(actual)"
    case .pixelFormat: return "相機沒有提供可用的 NV12 雙平面畫面"
    case .inputSize: return "模型輸入尺寸尚未初始化"
    case let .runtime(message): return message
    }
  }
}


/// Small local-only grid from the uncropped camera luma plane, independent of
/// detections/threshold. Four samples per cell reduce single-pixel aliasing.
enum IOSSceneSignal {
  static func jpeg(_ pixels: CVPixelBuffer, context: CIContext) -> Data? {
    let image = CIImage(cvPixelBuffer: pixels).oriented(.right)
    let factor = min(1, 512 / max(image.extent.width, image.extent.height))
    let resized = image.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
    guard let cg = context.createCGImage(resized, from: resized.extent),
      let bytes = UIImage(cgImage: cg).jpegData(compressionQuality: 0.8),
      bytes.count <= 524288 else { return nil }
    return bytes
  }

  static func luminance(_ pixels: CVPixelBuffer) -> [Int]? {
    guard CVPixelBufferGetPlaneCount(pixels) >= 1 else { return nil }
    CVPixelBufferLockBaseAddress(pixels, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
    guard let address = CVPixelBufferGetBaseAddressOfPlane(pixels, 0) else { return nil }
    let w = CVPixelBufferGetWidthOfPlane(pixels, 0), h = CVPixelBufferGetHeightOfPlane(pixels, 0)
    guard w >= 16, h >= 16 else { return nil }
    let stride = CVPixelBufferGetBytesPerRowOfPlane(pixels, 0)
    let bytes = address.assumingMemoryBound(to: UInt8.self)
    return (0..<64).map { cell in
      let x = cell % 8, y = cell / 8
      var sum = 0
      for dy in [1,3] { for dx in [1,3] {
        sum += Int(bytes[min(h-1,(y*4+dy)*h/32)*stride + min(w-1,(x*4+dx)*w/32)])
      } }
      return sum / 4
    }
  }
}


private final class VisionSceneRelay: NSObject, FlutterStreamHandler {
  let sink: (FlutterEventSink?) -> Void
  init(_ sink: @escaping (FlutterEventSink?) -> Void) { self.sink = sink }
  func onListen(withArguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? { sink(events); return nil }
  func onCancel(withArguments: Any?) -> FlutterError? { sink(nil); return nil }
}

/// Conservative engineering view-quality signal for the portrait chest pilot.
/// No absolute heading or traversability claim; image/motion samples remain local.
enum CameraViewHealth {
  // View epochs protect old evidence; an otherwise usable new view is not
  // a shaky camera and must not start the persistent interruption gate.
  static func eventIssue(health: String?, turned: Bool) -> String {
    if health == "clear" && turned { return "viewChanged" }
    return health ?? "unavailable"
  }
  static func classify(luma: [Int]?, gravity: CMAcceleration?, rate: Double?) -> String {
    guard let luma, luma.count == 64 else { return "unavailable" }
    let mean = Double(luma.reduce(0, +)) / 64
    if mean < 25 { return "lowLight" }
    var gradient = 0
    for y in 0..<8 { for x in 0..<8 {
      let v = luma[y*8+x]
      if x > 0 { gradient += abs(v-luma[y*8+x-1]) }
      if y > 0 { gradient += abs(v-luma[(y-1)*8+x]) }
    } }
    if mean > 242 || Double(gradient) / 112 < 3 { return "lowDetail" }
    guard let gravity, let rate, rate.isFinite,
      gravity.x.isFinite, gravity.y.isFinite, gravity.z.isFinite else { return "unavailable" }
    if gravity.y > -0.65 || abs(gravity.x) > 0.55 || abs(gravity.z) > 0.65 {
      return "deviation"
    }
    if rate > 1.5 { return "shake" }
    return "clear"
  }
}

final class CameraViewHealthMonitor {
  private let motion = CMMotionManager()
  private var reference: CMQuaternion?
  private(set) var viewEpoch: Int64 = 0
  init() {
    if motion.isDeviceMotionAvailable {
      motion.deviceMotionUpdateInterval = 0.1
      motion.startDeviceMotionUpdates()
    }
  }
  deinit { motion.stopDeviceMotionUpdates() }
  func sample(_ pixels: CVPixelBuffer) -> String {
    let luma = IOSSceneSignal.luminance(pixels)
    let value = motion.deviceMotion
    let now = ProcessInfo.processInfo.systemUptime
    guard let value, (0...0.5).contains(now - value.timestamp) else {
      viewEpoch += 1; reference = nil
      return CameraViewHealth.classify(luma: luma, gravity: nil, rate: nil)
    }
    let r = value.rotationRate
    let health = CameraViewHealth.classify(luma: luma, gravity: value.gravity,
      rate: sqrt(r.x*r.x + r.y*r.y + r.z*r.z))
    let q = value.attitude.quaternion
    if let previous = reference {
      let dot = abs(previous.x*q.x + previous.y*q.y + previous.z*q.z + previous.w*q.w)
      if dot < cos(8 * Double.pi / 360) || health != "clear" {
        viewEpoch += 1; reference = q
      }
    } else { viewEpoch += 1; reference = q }
    return health
  }
}
