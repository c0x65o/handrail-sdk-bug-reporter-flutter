import Flutter
import UIKit
import StoreKit
import ObjectiveC.runtime

public class HandrailBugReporterPlugin: NSObject, FlutterPlugin, FlutterStreamHandler {
  private static let shakeChannelName = "dev.handrail/bug_reporter/ios_shake"
  private static let screenshotChannelName = "dev.handrail/bug_reporter/screenshot"
  private static let maxScreenshotDimension: CGFloat = 1280
  private static let jpegQuality: CGFloat = 0.72
  private static var eventSink: FlutterEventSink?
  private static var swizzled = false
  private static var lastShakeAt: TimeInterval = 0

  public static func register(with registrar: FlutterPluginRegistrar) {
    let channel = FlutterEventChannel(name: shakeChannelName, binaryMessenger: registrar.messenger())
    let screenshotChannel = FlutterMethodChannel(
      name: screenshotChannelName,
      binaryMessenger: registrar.messenger()
    )
    let instance = HandrailBugReporterPlugin()
    let updates = FlutterMethodChannel(name: "dev.handrail/bug_reporter/update",
                                      binaryMessenger: registrar.messenger())
    updates.setMethodCallHandler(instance.checkUpdate)
    channel.setStreamHandler(instance)
    screenshotChannel.setMethodCallHandler(instance.handle)
    installShakeHook()
  }

  // StoreKit uses ISO 3166-1 alpha-3 and the storefront lookup uses alpha-2.
  private static let regions = """
    ABWAW AFGAF AGOAO AIAAI ALAAX ALBAL ANDAD AREAE ARGAR ARMAM ASMAS ATAAQ ATFTF ATGAG AUSAU
    AUTAT AZEAZ BDIBI BELBE BENBJ BESBQ BFABF BGDBD BGRBG BHRBH BHSBS BIHBA BLMBL BLRBY BLZBZ
    BMUBM BOLBO BRABR BRBBB BRNBN BTNBT BVTBV BWABW CAFCF CANCA CCKCC CHECH CHLCL CHNCN CIVCI
    CMRCM CODCD COGCG COKCK COLCO COMKM CPVCV CRICR CUBCU CUWCW CXRCX CYMKY CYPCY CZECZ DEUDE
    DJIDJ DMADM DNKDK DOMDO DZADZ ECUEC EGYEG ERIER ESHEH ESPES ESTEE ETHET FINFI FJIFJ FLKFK
    FRAFR FROFO FSMFM GABGA GBRGB GEOGE GGYGG GHAGH GIBGI GINGN GLPGP GMBGM GNBGW GNQGQ GRCGR
    GRDGD GRLGL GTMGT GUFGF GUMGU GUYGY HKGHK HMDHM HNDHN HRVHR HTIHT HUNHU IDNID IMNIM INDIN
    IOTIO IRLIE IRNIR IRQIQ ISLIS ISRIL ITAIT JAMJM JEYJE JORJO JPNJP KAZKZ KENKE KGZKG KHMKH
    KIRKI KNAKN KORKR KWTKW LAOLA LBNLB LBRLR LBYLY LCALC LIELI LKALK LSOLS LTULT LUXLU LVALV
    MACMO MAFMF MARMA MCOMC MDAMD MDGMG MDVMV MEXMX MHLMH MKDMK MLIML MLTMT MMRMM MNEME MNGMN
    MNPMP MOZMZ MRTMR MSRMS MTQMQ MUSMU MWIMW MYSMY MYTYT NAMNA NCLNC NERNE NFKNF NGANG NICNI
    NIUNU NLDNL NORNO NPLNP NRUNR NZLNZ OMNOM PAKPK PANPA PCNPN PERPE PHLPH PLWPW PNGPG POLPL
    PRIPR PRKKP PRTPT PRYPY PSEPS PYFPF QATQA REURE ROURO RUSRU RWARW SAUSA SDNSD SENSN SGPSG
    SGSGS SHNSH SJMSJ SLBSB SLESL SLVSV SMRSM SOMSO SPMPM SRBRS SSDSS STPST SURSR SVKSK SVNSI
    SWESE SWZSZ SXMSX SYCSC SYRSY TCATC TCDTD TGOTG THATH TJKTJ TKLTK TKMTM TLSTL TONTO TTOTT
    TUNTN TURTR TUVTV TWNTW TZATZ UGAUG UKRUA UMIUM URYUY USAUS UZBUZ VATVA VCTVC VENVE VGBVG
    VIRVI VNMVN VUTVU WLFWF WSMWS YEMYE ZAFZA ZMBZM ZWEZW
    """.split(whereSeparator: { $0.isWhitespace })

  private func checkUpdate(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    if call.method == "open" {
      guard let args = call.arguments as? [String: String], let id = args["id"],
            let number = Int(id), number > 0,
            let url = URL(string: "https://apps.apple.com/app/id\(number)") else {
        result(false)
        return
      }
      UIApplication.shared.open(url, options: [:]) { result($0) }
      return
    }
    // A sandbox/TestFlight receipt cannot establish access to another beta.
    guard call.method == "available", #available(iOS 13.0, *),
          let receipt = Bundle.main.appStoreReceiptURL, receipt.lastPathComponent == "receipt",
          FileManager.default.fileExists(atPath: receipt.path),
          let region = SKPaymentQueue.default().storefront?.countryCode,
          let country = Self.regions.first(where: { $0.prefix(3) == region })?.suffix(2),
          let bundle = Bundle.main.bundleIdentifier,
          let url = URL(string: "https://itunes.apple.com/lookup?bundleId=\(bundle)&country=\(country)") else {
      result(nil)
      return
    }
    let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
    URLSession.shared.dataTask(with: request) { data, response, _ in
      DispatchQueue.main.async {
        guard let data = data, (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let apps = json["results"] as? [[String: Any]], apps.count == 1,
              let app = apps.first, app["bundleId"] as? String == bundle,
              let minimum = app["minimumOsVersion"] as? String,
              UIDevice.current.systemVersion.compare(minimum, options: .numeric) != .orderedAscending,
              let version = app["version"] as? String,
              let id = app["trackId"] as? NSNumber else {
          result(nil)
          return
        }
        result(["version": version, "id": id.stringValue])
      }
    }.resume()
  }

  public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard call.method == "captureScreenshot" else {
      result(FlutterMethodNotImplemented)
      return
    }
    captureScreenshot(result: result)
  }

  public func onListen(withArguments arguments: Any?, eventSink events: @escaping FlutterEventSink) -> FlutterError? {
    HandrailBugReporterPlugin.eventSink = events
    return nil
  }

  public func onCancel(withArguments arguments: Any?) -> FlutterError? {
    HandrailBugReporterPlugin.eventSink = nil
    return nil
  }

  private static func installShakeHook() {
    guard !swizzled else {
      return
    }
    swizzled = true

    let originalSelector = #selector(UIApplication.sendEvent(_:))
    let swizzledSelector = #selector(UIApplication.handrail_sendEvent(_:))

    guard
      let originalMethod = class_getInstanceMethod(UIApplication.self, originalSelector),
      let swizzledMethod = class_getInstanceMethod(UIApplication.self, swizzledSelector)
    else {
      return
    }

    method_exchangeImplementations(originalMethod, swizzledMethod)
  }

  fileprivate static func emitShakeIfNeeded() {
    guard let eventSink = eventSink else {
      return
    }

    let now = Date().timeIntervalSince1970
    guard now - lastShakeAt >= 0.8 else {
      return
    }

    lastShakeAt = now
    DispatchQueue.main.async {
      eventSink(["type": "shake", "platform": "ios"])
    }
  }

  private func captureScreenshot(result: FlutterResult) {
    guard let window = Self.currentWindow() else {
      result(FlutterError(
        code: "NO_WINDOW",
        message: "No iOS window is available for screenshot capture.",
        details: nil
      ))
      return
    }

    let bounds = window.bounds
    guard bounds.width > 0, bounds.height > 0 else {
      result(FlutterError(
        code: "WINDOW_NOT_READY",
        message: "The iOS window is not ready for screenshot capture.",
        details: nil
      ))
      return
    }

    let largestSide = max(bounds.width, bounds.height)
    let maxScale = largestSide > 0 ? Self.maxScreenshotDimension / largestSide : UIScreen.main.scale
    let outputScale = min(UIScreen.main.scale, maxScale)
    let format = UIGraphicsImageRendererFormat.default()
    format.opaque = true
    format.scale = max(0.1, outputScale)

    let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
    let image = renderer.image { context in
      UIColor.white.setFill()
      context.fill(bounds)
      window.drawHierarchy(in: bounds, afterScreenUpdates: true)
    }

    guard let data = image.jpegData(compressionQuality: Self.jpegQuality) else {
      result(FlutterError(
        code: "CAPTURE_FAILED",
        message: "iOS did not return screenshot image bytes.",
        details: nil
      ))
      return
    }

    result([
      "base64": data.base64EncodedString(),
      "filename": "mobile-screenshot.jpg",
      "mimeType": "image/jpeg"
    ])
  }

  private static func currentWindow() -> UIWindow? {
    if #available(iOS 13.0, *) {
      return UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap { $0.windows }
        .first { $0.isKeyWindow } ??
        UIApplication.shared.connectedScenes
          .compactMap { $0 as? UIWindowScene }
          .flatMap { $0.windows }
          .first
    }
    return UIApplication.shared.keyWindow
  }
}

private extension UIApplication {
  @objc func handrail_sendEvent(_ event: UIEvent) {
    handrail_sendEvent(event)

    guard event.type == .motion, event.subtype == .motionShake else {
      return
    }

    HandrailBugReporterPlugin.emitShakeIfNeeded()
  }
}
