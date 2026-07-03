import Flutter
import Foundation
import UIKit

/// LoopFlutterPlugin — iOS side.
///
/// Answers `context` method calls from `platform_context.dart` with:
///   - `os`: "iOS"
///   - `osVersion`: e.g. "17.4.1"
///   - `appVersion`: CFBundleShortVersionString
///   - `installSource`: "development" | "appstore" | "testflight"
///   - `pushEnvironment`: "sandbox" | "production" (from embedded.mobileprovision)
///   - `tzIana`: IANA timezone id (e.g. "Europe/Paris")
public class LoopFlutterPlugin: NSObject, FlutterPlugin {

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "loop_flutter/platform",
            binaryMessenger: registrar.messenger()
        )
        let instance = LoopFlutterPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "context":
            result(buildContext())
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func buildContext() -> [String: String] {
        var ctx = [String: String]()

        ctx["os"] = "iOS"
        ctx["osVersion"] = UIDevice.current.systemVersion

        // CFBundleShortVersionString (marketing version, e.g. "1.4.2").
        if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
           !version.isEmpty {
            ctx["appVersion"] = version
        }

        // Push environment from embedded.mobileprovision aps-environment field.
        ctx["pushEnvironment"] = ProvisioningProfile.detect().rawValue

        // Install source: provisioning profile present → development;
        // App Store receipt / sandboxReceipt → appstore / testflight.
        ctx["installSource"] = InstallSource.detect().rawValue

        // IANA timezone id (TimeZone.current.identifier is already IANA on iOS).
        ctx["tzIana"] = TimeZone.current.identifier

        return ctx
    }
}

// ---------------------------------------------------------------------------
// MARK: - Push environment detection (port of ApnsEnvironment.swift)
// ---------------------------------------------------------------------------

enum PushEnvironment: String {
    case sandbox = "sandbox"
    case production = "production"
}

enum ProvisioningProfile {
    static func detect() -> PushEnvironment {
        // Simulator always uses sandbox.
        #if targetEnvironment(simulator)
        return .sandbox
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else {
            // App Store strips the profile → production.
            return .production
        }
        // The .mobileprovision file is a PEM-wrapped PKCS#7 blob. The XML plist
        // is embedded in the payload between the PEM headers; we extract it with
        // a byte scan rather than a full ASN.1 parse.
        guard let str = String(data: data, encoding: .isoLatin1),
              let plistStart = str.range(of: "<?xml"),
              let plistEnd = str.range(of: "</plist>") else {
            return .production
        }
        let plistString = String(str[plistStart.lowerBound...plistEnd.upperBound])
        guard let plistData = plistString.data(using: .isoLatin1),
              let plist = try? PropertyListSerialization.propertyList(
                from: plistData,
                options: [],
                format: nil
              ) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let apsEnv = entitlements["aps-environment"] as? String else {
            return .production
        }
        return apsEnv == "development" ? .sandbox : .production
        #endif
    }
}

// ---------------------------------------------------------------------------
// MARK: - Install source detection (port of InstallSource.swift)
// ---------------------------------------------------------------------------

enum InstallSourceValue: String {
    case appstore = "appstore"
    case testflight = "testflight"
    case development = "development"
}

enum InstallSource {
    static func detect() -> InstallSourceValue {
        // Presence of embedded.mobileprovision indicates a dev/ad-hoc build.
        if Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") != nil {
            return .development
        }
        // Examine the App Store receipt filename.
        guard let receiptUrl = Bundle.main.appStoreReceiptURL else {
            return .development
        }
        let filename = receiptUrl.lastPathComponent
        if filename == "sandboxReceipt" {
            return .testflight
        }
        if filename == "receipt" {
            return .appstore
        }
        return .development
    }
}
