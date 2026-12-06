import AVFoundation
import CrucibleCore
import CrucibleDesign
import UIKit
import VisionKit

/// The camera, looking for the code `crucible-server setup` shows: it hands back the first Crucible Server invite it
/// reads and says so when it sees some other code. Shown as a sheet from the guided setup, so nobody has to leave the
/// app for the Camera.
@MainActor
final class CompanionCodeScanner: NSObject, DataScannerViewControllerDelegate {
    /// Whether this device can scan at all: a simulator and a few old devices cannot.
    static var isSupported: Bool { DataScannerViewController.isSupported }

    private var onInvite: ((CompanionInvite) -> Void)?
    private weak var hint: UILabel?
    private var hasFinished = false

    /// Asks for the camera if it was never asked, then shows the scanner over `host`. `onDenied` runs instead when the
    /// camera is not allowed.
    func present(from host: UIViewController, onInvite: @escaping (CompanionInvite) -> Void, onDenied: @escaping () -> Void) {
        Task { @MainActor in
            guard await AVCaptureDevice.requestAccess(for: .video), DataScannerViewController.isAvailable else {
                onDenied()
                return
            }
            self.onInvite = onInvite
            hasFinished = false
            host.present(makeScreen(), animated: true)
        }
    }

    private func makeScreen() -> UIViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], qualityLevel: .balanced,
                                                recognizesMultipleItems: false, isHighFrameRateTrackingEnabled: false, isHighlightingEnabled: true)
        scanner.delegate = self
        scanner.title = CompanionSetupCopy.scan
        scanner.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak scanner] _ in
            scanner?.dismiss(animated: true)
        })

        let hint = PaddedLabel()
        hint.text = CompanionSetupCopy.scanHint
        hint.font = Theme.Font.subheadlineSemibold
        hint.textColor = .white
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.adjustsFontForContentSizeCategory = true
        hint.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        hint.layer.cornerRadius = Theme.Radius.m
        hint.layer.cornerCurve = .continuous
        hint.clipsToBounds = true
        hint.translatesAutoresizingMaskIntoConstraints = false
        scanner.overlayContainerView.addSubview(hint)
        let safe = scanner.overlayContainerView.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            hint.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -Theme.Space.l),
            hint.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            hint.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: Theme.Space.l),
            hint.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -Theme.Space.l),
        ])
        self.hint = hint

        let navigation = UINavigationController(rootViewController: scanner)
        try? scanner.startScanning()
        return navigation
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        read(addedItems, in: dataScanner)
    }

    func dataScanner(_ dataScanner: DataScannerViewController, didUpdate updatedItems: [RecognizedItem], allItems: [RecognizedItem]) {
        read(updatedItems, in: dataScanner)
    }

    /// The first code that is a Crucible Server invite closes the scanner and is handed on; any other code only changes
    /// the hint, so a wrong code in view never ends the scan.
    private func read(_ items: [RecognizedItem], in scanner: DataScannerViewController) {
        guard !hasFinished else { return }
        let payloads = items.compactMap { item -> String? in
            guard case .barcode(let code) = item else { return nil }
            return code.payloadStringValue
        }
        guard !payloads.isEmpty else { return }
        guard let invite = payloads.lazy.compactMap({ URL(string: $0) }).compactMap(CompanionInvite.init(url:)).first else {
            hint?.text = CompanionSetupCopy.notACode
            return
        }
        hasFinished = true
        Haptics.success()
        scanner.stopScanning()
        let onInvite = onInvite
        scanner.dismiss(animated: true) { onInvite?(invite) }
    }
}

/// A label with room around its text, for words that sit on a shape of their own over the camera.
private final class PaddedLabel: UILabel {
    private let padding = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: padding))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + padding.left + padding.right, height: size.height + padding.top + padding.bottom)
    }

    override func textRect(forBounds bounds: CGRect, limitedToNumberOfLines numberOfLines: Int) -> CGRect {
        let rect = super.textRect(forBounds: bounds.inset(by: padding), limitedToNumberOfLines: numberOfLines)
        return rect.inset(by: UIEdgeInsets(top: -padding.top, left: -padding.left, bottom: -padding.bottom, right: -padding.right))
    }
}
