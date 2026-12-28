import Flutter
import UIKit
import CoreImage

class SceneDelegate: FlutterSceneDelegate {
  override func scene(_ scene: UIScene, willConnectTo session: UISceneSession,
                      options connectionOptions: UIScene.ConnectionOptions) {
    super.scene(scene, willConnectTo: session, options: connectionOptions)
    for activity in connectionOptions.userActivities {
      MallInviteNative.shared.receive(activity)
    }
  }
  override func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
    if !MallInviteNative.shared.receive(userActivity) {
      super.scene(scene, continue: userActivity)
    }
  }
}

/// Keep only the most recent pending invitation in process memory. Never
/// write a bearer invitation to logs, preferences, or route metadata.
final class MallInviteNative {
  static let shared = MallInviteNative()
  private var pending: String?
  private var channel: FlutterMethodChannel?
  private var configuredHost: String {
    Bundle.main.object(forInfoDictionaryKey: "PathGuideShareLinkHost") as? String ?? ""
  }
  private func validURL(_ text: String) -> URL? {
    let host = configuredHost
    guard host.range(of: "^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$",
                     options: .regularExpression) != nil,
          text.utf8.count <= 400, let c = URLComponents(string: text),
          c.scheme == "https", c.host == host, c.path == "/m",
          c.query == nil, c.user == nil, c.password == nil, c.port == nil,
          let code = c.fragment,
          code.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
          text == "https://\(host)/m#\(code)",
          let bytes = Data(base64Encoded: code.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/") + "="), bytes.count == 32,
          bytes.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_") == code + "=",
          let url = c.url else { return nil }
    return url
  }
  @discardableResult func receive(_ activity: NSUserActivity) -> Bool {
    guard activity.activityType == NSUserActivityTypeBrowsingWeb,
          let text = activity.webpageURL?.absoluteString, validURL(text) != nil else { return false }
    pending = text
    channel?.invokeMethod("pendingInvitation", arguments: nil)
    return true
  }
  func register(_ messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "hk.pathguide/mall_invite", binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else { result(nil); return }
      if call.method == "takeLink" {
        let link = self.pending
        self.pending = nil
        result(link)
        return
      }
      guard let text = call.arguments as? String, let url = self.validURL(text) else {
        result(FlutterError(code: "invalid_invitation", message: "Invalid invitation", details: nil))
        return
      }
      switch call.method {
      case "qr":
        guard let png = self.qrPNG(text) else {
          result(FlutterError(code: "qr_unavailable", message: "Could not create QR", details: nil)); return
        }
        result(FlutterStandardTypedData(bytes: png))
      case "share":
        let scene = UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var presenter = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let next = presenter?.presentedViewController { presenter = next }
        guard let visible = presenter else {
          result(FlutterError(code: "share_unavailable", message: "No active window", details: nil)); return
        }
        let sheet = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = visible.view
        visible.present(sheet, animated: true)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  // Core Image produces a standards-compliant QR. Draw integral black/white
  // modules and a four-module quiet zone (no logo or interpolation).
  private func qrPNG(_ text: String) -> Data? {
    guard let data = text.data(using: .utf8),
          let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    filter.setValue(data, forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let image = filter.outputImage,
          let bitmap = CIContext().createCGImage(image, from: image.extent) else { return nil }
    let modules = bitmap.width, scale = 8
    let dimension = CGFloat((modules + 8) * scale), padding = CGFloat(4 * scale)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: dimension, height: dimension), format: format)
    return renderer.pngData { ctx in
      UIColor.white.setFill()
      ctx.fill(CGRect(x: 0, y: 0, width: dimension, height: dimension))
      ctx.cgContext.interpolationQuality = .none
      UIImage(cgImage: bitmap).draw(in: CGRect(x: padding, y: padding,
        width: CGFloat(modules * scale), height: CGFloat(modules * scale)))
    }
  }
}
