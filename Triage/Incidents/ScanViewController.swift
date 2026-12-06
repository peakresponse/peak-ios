//
//  ScanViewController.swift
//  Triage
//
//  Created by Francis Li on 11/2/19.
//  Copyright © 2019 Francis Li. All rights reserved.
//

import MLKitBarcodeScanning
import PRKit
internal import RealmSwift
import UIKit

@objc protocol ScanViewControllerDelegate {
    @objc optional func scanViewController(_ vc: ScanViewController, didScan pin: String, report: Report?)
}

class ScanViewController: BarcodeScannerViewController, LocationHelperDelegate, PRKit.FormFieldDelegate {
    weak var pinField: PRKit.TextField!

    weak var delegate: ScanViewControllerDelegate?

    var scannedValues: [String] = []

    override var cameraLabelText: String {
        return "ScanViewController.scanPatientTag".localized
    }

    override var barcodeFormats: BarcodeFormat {
        return [.code39, .code128]
    }

    override func configureAdditionalContent() {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = "ScanViewController.or".localized
        label.textColor = .base500
        label.font = .h4SemiBold
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: cameraView.bottomAnchor, constant: 16),
            label.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
        ])

        var hr = PixelRuleView()
        hr.translatesAutoresizingMaskIntoConstraints = false
        hr.heightAnchor.constraint(equalToConstant: 1).isActive = true
        contentView.addSubview(hr)
        NSLayoutConstraint.activate([
            hr.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            hr.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            hr.rightAnchor.constraint(equalTo: label.leftAnchor, constant: -16)
        ])

        hr = PixelRuleView()
        hr.translatesAutoresizingMaskIntoConstraints = false
        hr.heightAnchor.constraint(equalToConstant: 1).isActive = true
        contentView.addSubview(hr)
        NSLayoutConstraint.activate([
            hr.leftAnchor.constraint(equalTo: label.leftAnchor, constant: 16),
            hr.centerYAnchor.constraint(equalTo: label.centerYAnchor),
            hr.rightAnchor.constraint(equalTo: contentView.rightAnchor)
        ])

        let pinField = PRKit.TextField()
        pinField.translatesAutoresizingMaskIntoConstraints = false
        pinField.labelText = "ScanViewController.enterTagCode".localized
        pinField.attributeType = .integer
        pinField.delegate = self
        contentView.addSubview(pinField)
        NSLayoutConstraint.activate([
            pinField.topAnchor.constraint(equalTo: label.bottomAnchor, constant: 16),
            pinField.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            pinField.rightAnchor.constraint(equalTo: contentView.rightAnchor)
        ])
        self.pinField = pinField

        let formInputAccessoryView = FormInputAccessoryView(rootView: view)
        pinField.inputAccessoryView = formInputAccessoryView
    }

    @objc override func keyboardWillShow(_ notification: Notification) {
        if let pinFieldFrame = pinField.superview?.convert(pinField.frame, to: nil),
            let keyboardFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
            if keyboardFrame.minY < pinFieldFrame.maxY {
                let duration = notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0.25
                UIView.animate(withDuration: duration) {
                    var bounds = self.view.bounds
                    bounds.origin.y = -floor(keyboardFrame.minY - pinFieldFrame.maxY) + 20
                    self.view.bounds = bounds
                }
            }
        }
        super.keyboardWillShow(notification)
    }

    @objc override func keyboardWillHide(_ notification: Notification) {
        super.keyboardWillHide(notification)
        UIView.animate(withDuration: notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval ?? 0.25) {
            var bounds = self.view.bounds
            bounds.origin.y = 0
            self.view.bounds = bounds
        }
    }

    @objc func didTap(_ sender: Any) {
        pinField.clearPressed()
        _ = pinField.resignFirstResponder()
    }

    func findPIN(fromScan: Bool) {
        // hide keyboard
        _ = pinField.resignFirstResponder()
        // get input
        guard let pin = pinField.text else { return }
        let realm = AppRealm.open()
        guard let sceneId = AppSettings.sceneId else { return }
        let results = realm.objects(Report.self).filter("canonicalId=%@ AND deletedAt=%@ AND pin=%@ AND scene.canonicalId=%@", NSNull(), NSNull(), pin, sceneId).sorted(byKeyPath: "createdAt", ascending: false)
        if let delegate = delegate {
            delegate.scanViewController?(self, didScan: pin, report: results.first)
        } else {
            if let report = results.first {
                presentReport(report: report)
                if fromScan {
                    updateReportLocation(report: report)
                }
            } else {
                presentNewReport(incident: incident, pin: pin)
            }
        }
        // clear pinfield
        pinField.clearPressed()
    }

    func updateReportLocation(report: Report) {
        if let location = LocationHelper.instance.latestLocation {
            let newReport = Report(clone: report)
            newReport.patient?.latLng = location.coordinate
            AppRealm.saveReport(report: newReport)
        } else {
            let reportId = report.id
            LocationHelper.instance.requestLocation { [weak self] (locations, _) in
                guard self != nil else { return }
                if let location = locations?.last {
                    let realm = AppRealm.open()
                    if let report = realm.object(ofType: Report.self, forPrimaryKey: reportId) {
                        let newReport = Report(clone: report)
                        newReport.patient?.latLng = location.coordinate
                        AppRealm.saveReport(report: newReport)
                    }
                }
            }
        }
    }

    // MARK: - CameraViewController

    override func handleScannedBarcodes(_ barcodes: [Barcode]) {
        if let pin = barcodes.first?.displayValue {
            if let magnitude = MotionHelper.instance.deviceMotion?.userAcceleration.magnitude, magnitude >= 0.1 {
                scannedValues = []
            } else if scannedValues.count > 0 {
                if let prevPin = scannedValues.first, pin == prevPin {
                    scannedValues.append(pin)
                } else {
                    scannedValues = [pin]
                }
                if scannedValues.count >= 5 {
                    scannedValues = []
                    DispatchQueue.main.sync { [weak self] in
                        guard let self = self else { return }
                        self.stop()
                        self.pinField.attributeValue = pin as NSObject
                        self.findPIN(fromScan: true)
                    }
                }
            } else {
                scannedValues.append(pin)
            }
        }
    }

    // MARK: - FormFieldDelegate

    func formFieldDidBeginEditing(_ field: PRKit.FormField) {
        stop()
    }

    func formFieldDidEndEditing(_ field: PRKit.FormField) {
        if !(pinField.text?.isEmpty ?? true) {
            findPIN(fromScan: false)
        } else {
            start()
        }
    }

    // MARK: - ReportContainerViewControllerDelegate

    override func reportContainerViewControllerDidSave(_ vc: ReportContainerViewController) {
        dismissAnimated()
    }
}
