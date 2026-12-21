import AVFoundation
import CoreImage
import UIKit
import Vision

private func framingTime() -> Double {
  CMClockGetTime(CMClockGetHostTimeClock()).seconds
}

/// The driver delivers unmirrored landscape-right buffers on its serial frame
/// queue. Rotate both Vision and the selected still to match the portrait preview.
private final class MenuFrameSampler {
  private let lock = NSLock()
  private let analyzesFraming: Bool

  init(analyzesFraming: Bool) { self.analyzesFraming = analyzesFraming }
  private var shutter: Double?
  private var stopped = false
  private var lastAnalysis = -Double.infinity
  private let available = DispatchSemaphore(value: 1)
  private let analysis = DispatchQueue(label: "hk.pathguide.menu.framing", qos: .userInitiated)
  var observations: (([CGRect], Double) -> Void)?
  var captured: ((UIImage?) -> Void)?

  func request(at time: Double) {
    lock.lock()
    shutter = time
    lock.unlock()
  }

  func stop() {
    lock.lock()
    stopped = true
    lock.unlock()
  }

  func receive(_ pixels: CVPixelBuffer, host: CMTime?) {
    let now = framingTime()
    let time = host?.seconds ?? now
    guard time.isFinite, time <= now, now - time <= MenuFraming.freshness else { return }
    lock.lock()
    let done = stopped
    let take = shutter.map { time >= $0 } ?? false
    if take { stopped = true }
    lock.unlock()
    guard !done else { return }
    if take {
      let image = CIImage(cvPixelBuffer: pixels).oriented(.right)
      let still = CIContext().createCGImage(image, from: image.extent).map { UIImage(cgImage: $0) }
      DispatchQueue.main.async { self.captured?(still) }
      return
    }
    guard analyzesFraming, time - lastAnalysis >= 0.5, available.wait(timeout: .now()) == .success else { return }
    lastAnalysis = time
    analysis.async { [self] in
      defer { available.signal() }
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      request.recognitionLanguages = ["zh-Hant", "en-US"]
      request.usesLanguageCorrection = false
      request.minimumTextHeight = 0.012
      let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .right, options: [:])
      do { try handler.perform([request]) }
      catch { return } // The watchdog withdraws stale cues. Manual capture stays available.
      let boxes = (request.results ?? []).compactMap { line -> CGRect? in
        guard let best = line.topCandidates(1).first, best.confidence >= 0.3 else { return nil }
        let box = line.boundingBox
        return CGRect(x: box.minX, y: 1 - box.maxY, width: box.width, height: box.height)
          .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
      }
      DispatchQueue.main.async { self.observations?(boxes, time) }
    }
  }
}

final class GuidedMenuCamera: UIViewController {
  enum Outcome { case cancelled, failed, library, captured(UIImage) }
  var onResult: ((Outcome) -> Void)?
  private let driver = AVRouteCaptureDriver(preset: .hd1920x1080)
  private let sessionQueue = DispatchQueue(label: "hk.pathguide.menu.camera")
  private let sampler: MenuFrameSampler
  private let hintsEnabled: Bool
  private let albumEnabled: Bool
  private var torchOn = false
  private weak var shutterButton: UIButton?
  private weak var torchButton: UIButton?
  private let english: Bool
  private let rate: Float
  private let speech = AVSpeechSynthesizer()
  private let status = UILabel()
  private let preview = UIView()
  private lazy var layer = AVCaptureVideoPreviewLayer(session: driver.captureSession)
  private var framing = MenuFraming()
  private var timer: Timer?
  private var started: Double?
  private var shutter: Double?
  private var closed = false
  private var hints = MenuHintSpeech()

  init(english: Bool, rate: Float, hintsEnabled: Bool = true, albumEnabled: Bool = false) {
    self.hintsEnabled = hintsEnabled
    self.albumEnabled = albumEnabled
    sampler = MenuFrameSampler(analyzesFraming: hintsEnabled)
    self.english = english
    self.rate = rate
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }
  required init?(coder: NSCoder) { fatalError("Use init(english:rate:)") }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black
    preview.accessibilityElementsHidden = true
    layer.videoGravity = .resizeAspect
    preview.layer.addSublayer(layer)
    status.textColor = .white
    status.textAlignment = .center
    status.numberOfLines = 0
    status.font = .preferredFont(forTextStyle: .headline)
    status.adjustsFontForContentSizeCategory = true
    status.text = hintsEnabled
      ? framing.cue.message(english: english)
      : (english ? "Point the camera at the text." : "用相機對準要讀嘅文字。")
    let capture = roundButton(
      english ? "Take photo" : "拍攝", icon: "camera.fill", size: 88, action: #selector(take))
    capture.backgroundColor = UIColor(red: 1, green: 0.80, blue: 0.33, alpha: 1)
    capture.isEnabled = false
    shutterButton = capture
    let cancel = button(english ? "Cancel" : "取消", action: #selector(cancelCamera))
    let repeatCue = button(english ? "Repeat framing hint" : "重聽取景提示", action: #selector(repeatHint))
    let torch = roundButton(
      english ? "Turn on torch" : "開啟補光", icon: "flashlight.off.fill", size: 52, action: #selector(toggleTorch))
    torch.isEnabled = false
    torchButton = torch
    var actions: [UIView] = []
    if albumEnabled {
      actions.append(roundButton(
        english ? "Choose from photos" : "從相簿選相", icon: "photo.on.rectangle", size: 52, action: #selector(selectLibrary)))
    }
    actions += [capture, torch]
    let actionStrip = UIStackView(arrangedSubviews: actions)
    actionStrip.axis = .horizontal
    actionStrip.distribution = .equalCentering
    actionStrip.alignment = .center
    actionStrip.spacing = 12
    var blocks: [UIView] = [cancel, preview, status, actionStrip]
    if hintsEnabled { blocks.append(repeatCue) }
    let stack = UIStackView(arrangedSubviews: blocks)
    stack.axis = .vertical
    stack.spacing = 10
    stack.translatesAutoresizingMaskIntoConstraints = false
    // Allow scrolling when accessibility text sizes exceed the safe area.
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(scroll)
    scroll.addSubview(stack)
    let safe = view.safeAreaLayoutGuide
    let content = scroll.contentLayoutGuide
    let fit = stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor)
    fit.priority = .defaultLow
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
      scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
      scroll.topAnchor.constraint(equalTo: safe.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
      stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
      stack.topAnchor.constraint(equalTo: content.topAnchor),
      stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
      stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
      preview.heightAnchor.constraint(greaterThanOrEqualToConstant: 100),
      fit
    ])
  }

  private func button(_ title: String, action: Selector) -> UIButton {
    let button = UIButton(type: .system)
    button.setTitle(title, for: .normal)
    button.setTitleColor(.black, for: .normal)
    button.backgroundColor = .white
    button.layer.cornerRadius = 12
    button.titleLabel?.font = .preferredFont(forTextStyle: .headline)
    button.titleLabel?.adjustsFontForContentSizeCategory = true
    button.titleLabel?.numberOfLines = 0
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
    button.addTarget(self, action: action, for: .touchUpInside)
    return button
  }

  private func roundButton(_ title: String, icon: String, size: CGFloat, action: Selector) -> UIButton {
    let button = UIButton(type: .system)
    button.setImage(UIImage(systemName: icon,
      withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.40)), for: .normal)
    button.accessibilityLabel = title
    button.backgroundColor = .white
    button.tintColor = .black
    button.layer.cornerRadius = size / 2
    button.widthAnchor.constraint(equalToConstant: size).isActive = true
    button.heightAnchor.constraint(equalToConstant: size).isActive = true
    button.addTarget(self, action: action, for: .touchUpInside)
    return button
  }

  @objc private func selectLibrary() {
    guard !closed, shutter == nil else { return }
    finish(.library)
  }

  @objc private func toggleTorch() {
    guard !closed, shutter == nil, torchButton?.isEnabled == true else { return }
    torchButton?.isEnabled = false
    let target = !torchOn
    sessionQueue.async { [weak self, driver] in
      let changed = driver.setTorch(target)
      DispatchQueue.main.async {
        guard let self, !self.closed else { return }
        self.torchButton?.isEnabled = true
        if changed {
          self.torchOn = target
          self.torchButton?.accessibilityLabel = self.english
            ? (target ? "Turn off torch" : "Turn on torch")
            : (target ? "關閉補光" : "開啟補光")
          self.torchButton?.setImage(UIImage(systemName: target ? "flashlight.on.fill" : "flashlight.off.fill"), for: .normal)
        } else {
          let message = self.english ? "Torch unavailable." : "暫時未能補光。"
          self.status.text = message
          if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: message)
          }
        }
      }
    }
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    layer.frame = preview.bounds
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    guard started == nil, !closed else { return }
    started = framingTime()
    sampler.observations = { [weak self] boxes, time in
      guard let self, !self.closed, self.shutter == nil else { return }
      self.framing.observe(boxes: boxes, captured: time, now: framingTime())
      self.refresh()
    }
    sampler.captured = { [weak self] image in
      self?.finish(image.map(Outcome.captured) ?? .failed)
    }
    sessionQueue.async { [weak self, driver, sampler] in
      let running = try? driver.start { pixels, _, host in sampler.receive(pixels, host: host) }
      let hasTorch = driver.hasTorch
      DispatchQueue.main.async {
        guard let self, !self.closed else { return }
        guard running == true else { self.finish(.failed); return }
        self.layer.connection?.videoOrientation = .portrait
        self.shutterButton?.isEnabled = true
        self.torchButton?.isEnabled = hasTorch
      }
    }
    timer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
      self?.refresh()
    }
    refresh()
  }

  private func refresh(force: Bool = false) {
    guard !closed, let started else { return }
    let now = framingTime()
    if let shutter {
      if now - shutter > 4 { finish(.failed) }
      return
    }
    guard hintsEnabled else { return }
    framing.expire(now: now, started: started)
    let cue = framing.cue
    let text = cue.message(english: english)
    if status.text != text {
      if status.text != MenuFraming.Cue.looking.message(english: english) {
        speech.stopSpeaking(at: .immediate)
      }
      status.text = text
    }
    guard hints.shouldSpeak(cue, now: now, force: force) else { return }
    speech.stopSpeaking(at: .immediate)
    if UIAccessibility.isVoiceOverRunning {
      UIAccessibility.post(notification: .announcement, argument: text)
    } else {
      let utterance = AVSpeechUtterance(string: text)
      utterance.voice = AVSpeechSynthesisVoice(language: english ? "en-GB" : "zh-HK")
      utterance.rate = rate
      speech.speak(utterance)
    }
  }

  @objc private func repeatHint() { refresh(force: true) }
  @objc private func take() {
    guard !closed, started != nil, shutterButton?.isEnabled == true, shutter == nil else { return }
    let time = framingTime()
    shutter = time
    shutterButton?.isEnabled = false
    torchButton?.isEnabled = false
    speech.stopSpeaking(at: .immediate)
    status.text = english ? "Capturing…" : "拍攝中…"
    sampler.request(at: time)
  }
  @objc private func cancelCamera() { finish(.cancelled) }
  override func accessibilityPerformEscape() -> Bool { cancelCamera(); return true }

  private func finish(_ result: Outcome) {
    guard !closed, let callback = onResult else { return }
    onResult = nil
    callback(result)
  }

  func shutdown(completion: @escaping () -> Void) {
    closed = true
    onResult = nil
    timer?.invalidate()
    speech.stopSpeaking(at: .immediate)
    sampler.stop()
    sessionQueue.async { [driver] in
      driver.stop()
      DispatchQueue.main.async(execute: completion)
    }
  }
}
