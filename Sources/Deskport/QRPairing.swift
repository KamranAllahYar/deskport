import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins

/// One-time credentials for Android's "Pair device with QR code" (Wireless debugging).
///
/// The phone scans `WIFI:T:ADB;S:<service>;P:<password>;;`, then advertises an
/// `_adb-tls-pairing._tcp` mDNS service whose instance name is `<service>`. The Mac finds
/// that service and runs `adb pair <ip:port> <password>`.
struct QRPairing: Equatable {
    let serviceName: String
    let password: String

    /// Only letters and digits, so nothing needs escaping in the QR payload.
    private static let alphabet = Array("abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789")

    static func make() -> QRPairing {
        func random(_ count: Int) -> String {
            var generator = SystemRandomNumberGenerator()
            return String((0..<count).map { _ in alphabet.randomElement(using: &generator)! })
        }
        return QRPairing(serviceName: "deskport-" + random(8), password: random(12))
    }

    var payload: String { "WIFI:T:ADB;S:\(serviceName);P:\(password);;" }

    /// The QR code as a crisp bitmap (whole-pixel modules plus a quiet zone).
    func image(pointSize: CGFloat = 200, scale: CGFloat = 2) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(payload.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let modules = output.extent.width                       // includes the generator's quiet zone
        let factor = max(1, (pointSize * scale / modules).rounded(.down))
        let scaled = output.transformed(by: CGAffineTransform(scaleX: factor, y: factor))
        return CIContext(options: [.useSoftwareRenderer: false]).createCGImage(scaled, from: scaled.extent)
    }
}
