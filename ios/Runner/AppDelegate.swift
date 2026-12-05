import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    TkCoppia.registra(engineBridge.applicationRegistrar.messenger())
  }
}

/// tk-note e tk-clienti in coppia anche su iPhone (gemello di TkCoppia.kt su Android, stessi nomi dei campi).
/// Chi manda scrive i dati (e il PDF) nel portachiavi che le due app condividono, poi apre l'altra con
/// «<schema>://coppia»; chi riceve li legge una volta sola e li cancella. Se l'altra non c'è: App Store.
enum TkCoppia {
  static let qui = "tk-clienti"
  static let la = "tk-note"
  static let idStoreLa = "6842535582"
  static let massimo = 20 * 1024 * 1024
  static var canale: FlutterMethodChannel?
  /// Arrivati prima che l'app fosse pronta: in fila, mai uno al posto dell'altro.
  static var coda: [[String: Any]] = []
  static var pronto = false

  static func registra(_ messenger: FlutterBinaryMessenger) {
    let c = FlutterMethodChannel(name: "tk-clienti/coppia", binaryMessenger: messenger)
    c.setMethodCallHandler { call, result in
      let arg = call.arguments as? [String: Any] ?? [:]
      switch call.method {
      case "installata":
        result(installata())
      case "iniziale":
        result(coda)
        coda = []
        pronto = true
      case "manda", "apri":
        manda(arg["dati"] as? [String: Any] ?? [:], result)
      case "store":
        if let u = URL(string: "https://apps.apple.com/it/app/id\(idStoreLa)") { UIApplication.shared.open(u) }
        result(true)
      case "dispositivo":
        result(UIDevice.current.model)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    canale = c
  }

  static func installata() -> Bool {
    guard let u = URL(string: "\(la)://coppia") else { return false }
    return UIApplication.shared.canOpenURL(u)
  }

  private static func ricerca(_ conto: String? = nil) -> [String: Any] {
    var q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: "tk-coppia",
    ]
    if let conto { q[kSecAttrAccount as String] = conto }
    if let g = Bundle.main.object(forInfoDictionaryKey: "TkCoppiaPortachiavi") as? String {
      q[kSecAttrAccessGroup as String] = g
    }
    return q
  }

  /// Ogni messaggio ha il suo posto («per-<app>-<codice>»): due messaggi di fila non si sovrascrivono.
  private static func scrivi(_ d: Data, conto: String) -> Bool {
    var q = ricerca(conto)
    q[kSecValueData as String] = d
    q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
  }

  /// Tutti i messaggi per [per], dal più vecchio; letti una volta sola: dopo la lettura si cancellano.
  private static func prendiTutti(_ per: String) -> [Data] {
    var q = ricerca()
    q[kSecMatchLimit as String] = kSecMatchLimitAll
    q[kSecReturnAttributes as String] = true
    q[kSecReturnData as String] = true
    var r: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let elementi = r as? [[String: Any]] else {
      return []
    }
    let miei = elementi.filter { ($0[kSecAttrAccount as String] as? String)?.hasPrefix("per-\(per)") == true }
      .sorted { ($0[kSecAttrCreationDate as String] as? Date ?? .distantPast) < ($1[kSecAttrCreationDate as String] as? Date ?? .distantPast) }
    for e in miei {
      if let c = e[kSecAttrAccount as String] as? String { SecItemDelete(ricerca(c) as CFDictionary) }
    }
    return miei.compactMap { $0[kSecValueData as String] as? Data }
  }

  /// Manda all'altra app: «percorso» (il PDF) viaggia dentro il portachiavi.
  static func manda(_ dati: [String: Any], _ result: @escaping FlutterResult) {
    var m = [String: String]()
    for (k, v) in dati where k != "percorso" { m[k] = "\(v)" }
    var pacco: [String: Any] = ["dati": m]
    if let p = dati["percorso"] as? String, !p.isEmpty {
      guard let d = FileManager.default.contents(atPath: p), d.count <= massimo else {
        result(false)
        return
      }
      pacco["file"] = d.base64EncodedString()
    }
    let conto = "per-\(la)-\(UUID().uuidString)"
    guard let json = try? JSONSerialization.data(withJSONObject: pacco), scrivi(json, conto: conto),
      let u = URL(string: "\(la)://coppia")
    else {
      result(false)
      return
    }
    UIApplication.shared.open(u, options: [:]) { ok in
      if !ok { SecItemDelete(ricerca(conto) as CFDictionary) }
      result(ok)
    }
  }

  /// Arrivato «<qui>://coppia»: i dati lasciati dall'altra app (all'avvio o con l'app già aperta).
  static func apri(_ contesti: Set<UIOpenURLContext>) {
    guard contesti.contains(where: { $0.url.scheme == qui && $0.url.host == "coppia" }) else { return }
    for d in prendiTutti(qui) {
      if let pacco = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { consegna(pacco) }
    }
  }

  private static func consegna(_ pacco: [String: Any]) {
    var m: [String: Any] = (pacco["dati"] as? [String: String]) ?? [:]
    if let b = pacco["file"] as? String {
      let cartella = FileManager.default.temporaryDirectory.appendingPathComponent("da-\(la)")
      try? FileManager.default.createDirectory(at: cartella, withIntermediateDirectories: true)
      let nome = String(((m["nome"] as? String) ?? "documento.pdf")
        .replacingOccurrences(of: "[\\\\/:*?\"<>|]", with: " ", options: .regularExpression).prefix(120))
      let f = cartella.appendingPathComponent("\(Int(Date().timeIntervalSince1970 * 1000))-\(nome)")
      if let dati = Data(base64Encoded: b), (try? dati.write(to: f)) != nil {
        m["percorso"] = f.path
      } else {
        m["errore"] = "file"
      }
    }
    if pronto, let c = canale { c.invokeMethod("arrivato", arguments: m) } else { coda.append(m) }
  }
}
