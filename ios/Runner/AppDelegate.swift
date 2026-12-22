import CFNetwork
import Flutter
import Photos
import Security
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var localMediaExportChannel: FlutterMethodChannel?
  private var networkProxyChannel: FlutterMethodChannel?
  private var playerControlsChannel: FlutterMethodChannel?
  private var sourceSessionsChannel: FlutterMethodChannel?
  private var xPublicLinksChannel: FlutterMethodChannel?
  private var originalScreenBrightness: CGFloat?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let channel = FlutterMethodChannel(
      name: "hako/local_media_export",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      self?.handleLocalMediaExport(call: call, result: result)
    }
    localMediaExportChannel = channel

    let proxyChannel = FlutterMethodChannel(
      name: "hako/network_proxy",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    proxyChannel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "getProxy" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self?.resolveSystemProxy())
    }
    networkProxyChannel = proxyChannel

    let sessions = FlutterMethodChannel(
      name: "hako/source_sessions",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    sessions.setMethodCallHandler { call, result in
      Self.handleSourceSessions(call: call, result: result)
    }
    sourceSessionsChannel = sessions

    let xLinks = FlutterMethodChannel(
      name: "hako/x_public_links",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    xLinks.setMethodCallHandler { call, result in
      guard call.method == "open" else {
        result(FlutterMethodNotImplemented)
        return
      }
      let pattern = #"\Ahttps://x[.]com/(?:i/lists/[1-9][0-9]{0,19}|[A-Za-z0-9_]{1,15}(?:/media|/lists/[A-Za-z0-9_-]{1,100})?)\z"#
      guard let address = call.arguments as? String,
        address.range(of: pattern, options: .regularExpression) != nil,
        let url = URL(string: address)
      else {
        result(false)
        return
      }
      UIApplication.shared.open(url) { opened in result(opened) }
    }
    xPublicLinksChannel = xLinks

    let playerControls = FlutterMethodChannel(
      name: "hako/player_controls",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    playerControls.setMethodCallHandler { [weak self] call, result in
      self?.handlePlayerControls(call: call, result: result)
    }
    playerControlsChannel = playerControls
  }

  private func handlePlayerControls(
    call: FlutterMethodCall,
    result: FlutterResult
  ) {
    switch call.method {
    case "getBrightness":
      let value = Double(UIScreen.main.brightness)
      result(min(max(value.isFinite ? value : 0.5, 0.0), 1.0))
    case "setBrightness":
      guard
        let args = call.arguments as? [String: Any],
        let raw = (args["value"] as? NSNumber)?.doubleValue,
        raw.isFinite
      else {
        result(
          FlutterError(
            code: "INVALID_ARGS",
            message: "亮度参数无效。",
            details: nil
          )
        )
        return
      }
      if originalScreenBrightness == nil {
        originalScreenBrightness = UIScreen.main.brightness
      }
      UIScreen.main.brightness = CGFloat(min(max(raw, 0.0), 1.0))
      result(nil)
    case "resetBrightness":
      if let original = originalScreenBrightness {
        UIScreen.main.brightness = original
        originalScreenBrightness = nil
      }
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private static func handleSourceSessions(
    call: FlutterMethodCall,
    result: FlutterResult
  ) {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "dev.hako.app").source-sessions",
      kSecAttrAccount as String: "v1",
      kSecAttrSynchronizable as String: false,
    ]
    let unavailable = FlutterError(
      code: "SESSION_STORAGE_UNAVAILABLE", message: nil, details: nil
    )
    switch call.method {
    case "read":
      var lookup = query
      lookup[kSecReturnData as String] = true
      lookup[kSecMatchLimit as String] = kSecMatchLimitOne
      var value: CFTypeRef?
      let status = SecItemCopyMatching(lookup as CFDictionary, &value)
      if status == errSecItemNotFound {
        result(nil)
      } else if status == errSecSuccess,
                let data = value as? Data,
                let record = String(data: data, encoding: .utf8) {
        result(record)
      } else {
        result(unavailable)
      }
    case "write":
      guard let record = call.arguments as? String,
            !record.isEmpty, record.utf8.count <= 65536 else {
        result(unavailable)
        return
      }
      let attributes: [String: Any] = [
        kSecValueData as String: Data(record.utf8),
        kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
      ]
      var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
      if status == errSecItemNotFound {
        let item = query.merging(attributes) { _, value in value }
        status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecDuplicateItem {
          status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        }
      }
      result(status == errSecSuccess ? nil : unavailable)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  /// 读取 iOS 系统设置里的 HTTP 代理（Wi-Fi 或描述文件配置）。
  private func resolveSystemProxy() -> [String: Any]? {
    guard
      let rawSettings = CFNetworkCopySystemProxySettings()?.takeRetainedValue(),
      let settings = rawSettings as? [String: Any],
      let enabled = settings[kCFNetworkProxiesHTTPEnable as String] as? NSNumber,
      enabled.intValue != 0,
      let host = settings[kCFNetworkProxiesHTTPProxy as String] as? String,
      !host.isEmpty,
      let port = (settings[kCFNetworkProxiesHTTPPort as String] as? NSNumber)?.intValue,
      port > 0,
      port <= 65535
    else {
      return nil
    }
    return ["host": host, "port": port]
  }

  private func handleLocalMediaExport(
    call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard call.method == "saveToGallery" else {
      result(FlutterMethodNotImplemented)
      return
    }

    guard
      let args = call.arguments as? [String: Any],
      let path = args["path"] as? String,
      !path.isEmpty
    else {
      result(
        FlutterError(
          code: "INVALID_ARGS",
          message: "缺少待导出的本地文件路径。",
          details: nil
        )
      )
      return
    }

    let isVideo = (args["isVideo"] as? Bool) ?? false
    guard FileManager.default.fileExists(atPath: path) else {
      result(
        FlutterError(
          code: "FILE_NOT_FOUND",
          message: "待导出的本地文件不存在。",
          details: nil
        )
      )
      return
    }

    let fileURL = URL(fileURLWithPath: path)
    PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
      switch status {
      case .authorized, .limited:
        var requestCreationFailed = false
        PHPhotoLibrary.shared().performChanges({
          if isVideo {
            if PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL) == nil {
              requestCreationFailed = true
            }
          } else {
            if PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL) == nil {
              if let image = UIImage(contentsOfFile: path) {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
              } else {
                requestCreationFailed = true
              }
            }
          }
        }) { success, error in
          DispatchQueue.main.async {
            if success && !requestCreationFailed {
              result(["saved": true])
            } else {
              let detail = error?.localizedDescription ?? "无法解析或写入媒体文件"
              result(
                FlutterError(
                  code: "SAVE_FAILED",
                  message: "保存到相册失败：\(detail)",
                  details: nil
                )
              )
            }
          }
        }
      case .denied, .restricted:
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "PERMISSION_DENIED",
              message: "没有相册写入权限，请前往「系统设置 → Hako → 照片」开启添加照片权限。",
              details: nil
            )
          )
        }
      default:
        DispatchQueue.main.async {
          result(
            FlutterError(
              code: "PERMISSION_DENIED",
              message: "未获得相册写入权限，请在系统设置中允许访问照片。",
              details: nil
            )
          )
        }
      }
    }
  }
}
