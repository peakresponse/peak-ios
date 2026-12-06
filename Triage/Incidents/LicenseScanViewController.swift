//
//  LicenseScanViewController.swift
//  Triage
//
//  Created by Francis Li on 11/2/19.
//  Copyright © 2019 Francis Li. All rights reserved.
//

import MLKitBarcodeScanning
import UIKit

@objc protocol LicenseScanViewControllerDelegate {
    @objc optional func licenseScanViewController(_ vc: LicenseScanViewController, didScan license: BarcodeDriverLicense)
}

class LicenseScanViewController: BarcodeScannerViewController {
    weak var delegate: LicenseScanViewControllerDelegate?

    override var leftBarButtonTitle: String {
        return "Button.cancel".localized
    }

    override var cameraLabelText: String {
        return "LicenseScanViewController.scanBarcode".localized
    }

    override var barcodeFormats: BarcodeFormat {
        return [.PDF417]
    }

    // MARK: - CameraViewController

    override func handleScannedBarcodes(_ barcodes: [Barcode]) {
        if let barcode = barcodes.first, let license = barcode.driverLicense {
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.delegate?.licenseScanViewController?(self, didScan: license)
                self.delegate = nil
            }
        }
    }
}
