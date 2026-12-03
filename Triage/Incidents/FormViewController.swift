//
//  FormViewController.swift
//  Triage
//
//  Created by Francis Li on 9/15/22.
//  Copyright © 2022 Francis Li. All rights reserved.
//

import Foundation
import PRKit
import UIKit

@objc protocol FormViewControllerDelegate: AnyObject {
    @objc func formViewController(_ vc: FormViewController, didCollect signatures: [Signature])
    @objc optional func formViewController(_ vc: FormViewController, didDelete signatures: [Signature])
}

class FormViewController: BaseViewController, FormBuilder, CheckboxDelegate {
    weak var commandHeader: CommandHeader!
    weak var formScrollView: FormScrollView!

    weak var delegate: FormViewControllerDelegate?

    var formInputAccessoryView: UIView!
    var formComponents: [String: PRKit.FormComponent] = [:]

    var form: Form!
    var report: Report!
    var newReport: Report?

    // swiftlint:disable:next function_body_length
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .background

        let commandHeader = CommandHeader()
        commandHeader.translatesAutoresizingMaskIntoConstraints = false
        commandHeader.preservesSuperviewLayoutMargins = true
        headerView.addSubview(commandHeader)
        NSLayoutConstraint.activate([
            commandHeader.topAnchor.constraint(equalTo: headerView.topAnchor),
            commandHeader.leftAnchor.constraint(equalTo: headerView.leftAnchor),
            commandHeader.rightAnchor.constraint(equalTo: headerView.rightAnchor),
            commandHeader.contentView.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            commandHeader.contentView.rightAnchor.constraint(equalTo: contentView.rightAnchor),
            headerView.bottomAnchor.constraint(equalTo: commandHeader.bottomAnchor)
        ])
        self.commandHeader = commandHeader

        let formScrollView = FormScrollView()
        formScrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(formScrollView)
        NSLayoutConstraint.activate([
            formScrollView.frameLayoutGuide.topAnchor.constraint(equalTo: contentView.topAnchor),
            formScrollView.frameLayoutGuide.leftAnchor.constraint(equalTo: mainView.leftAnchor),
            formScrollView.frameLayoutGuide.rightAnchor.constraint(equalTo: mainView.rightAnchor),
            formScrollView.frameLayoutGuide.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            formScrollView.contentStackView.leftAnchor.constraint(equalTo: contentView.leftAnchor),
            formScrollView.contentStackView.rightAnchor.constraint(equalTo: contentView.rightAnchor)
        ])
        self.formScrollView = formScrollView

        commandHeader.leftBarButtonItem = navigationItem.leftBarButtonItem
        if isEditing {
            if commandHeader.leftBarButtonItem == nil {
                commandHeader.leftBarButtonItem = UIBarButtonItem(title: "Button.delete".localized, style: .plain, target: self, action: #selector(deletePressed))
            }
            commandHeader.rightBarButtonItem = UIBarButtonItem(title: "Button.done".localized, style: .done, target: self, action: #selector(donePressed))
        }

        formInputAccessoryView = FormInputAccessoryView(rootView: view)

        var formSectionView = formScrollView.addSection()
        var tag = 1

        formSectionView.addHeader(text: form.title ?? "")

        var textLabel: UILabel!
        textLabel = newText(form.body ?? "")
        textLabel.formGridSpan = 2
        formSectionView.formGridView.addArrangedSubview(textLabel)

        var reasons: [NemsisValue] = []
        if let reasonsData = form.reasons {
            for reason in reasonsData {
                reasons.append(NemsisValue(text: reason["code"] as? String))
            }
        }

        if report.signatures.isEmpty {
            let formInstanceId = UUID().uuidString.lowercased()
            if let signaturesData = form.signatures {
                for signatureData in signaturesData {
                    let signature = Signature.newRecord()
                    signature.form = form
                    signature.reason = reasons
                    signature.formInstanceId = formInstanceId
                    if let types = signatureData["types"] as? [String], types.count > 0 {
                        signature.typeOfPerson = types[0]
                    }
                    report.signatures.append(signature)
                }
            }
        }

        var signatureIndex = 0
        if let signaturesData = form.signatures {
            for signatureData in signaturesData {
                formSectionView = formScrollView.addSection()
                formSectionView.addHeader(text: signatureData["title"] as? String ?? "")
                if let body = signatureData["body"] as? String {
                    textLabel = newText(body)
                    textLabel.formGridSpan = 2
                    formSectionView.formGridView.addArrangedSubview(textLabel)
                }
                tag = (signatureIndex + 1) * 1000
                let signatureField = SignatureField()
                signatureField.delegate = self
                signatureField.attributeKey = "signatures[\(signatureIndex)].file"
                signatureField.source = report
                signatureField.tag = tag
                signatureField.formGridSpan = 2
                tag += 1
                formComponents[signatureField.attributeKey ?? ""] = signatureField
                if let fileUrl = report.signatures[signatureIndex].fileUrl {
                    AppCache.cachedImage(from: fileUrl) { (image, _) in
                        DispatchQueue.main.async {
                            signatureField.signatureImage = image
                        }
                    }
                }
                formSectionView.formGridView.addArrangedSubview(signatureField)

                var textField: PRKit.TextField!
                if let types = signatureData["types"] as? [String], types.count > 1 {
                    let keyboardSource = EnumKeyboardSource<SignatureType>()
                    keyboardSource.filtered = types.map({ SignatureType(rawValue: $0) ?? .other })
                    textField = newTextField(source: report,
                                             attributeKey: "signatures[\(signatureIndex)].typeOfPerson",
                                             attributeType: .single(keyboardSource),
                                             tag: &tag)
                    formComponents["signatures[\(signatureIndex)].typeOfPerson"] = textField
                    formSectionView.formGridView.addArrangedSubview(textField)
                }
                textField = newTextField(source: report,
                                         attributeKey: "signatures[\(signatureIndex)].status",
                                         attributeType: .single(EnumKeyboardSource<SignatureStatus>()),
                                         tag: &tag)
                formComponents["signatures[\(signatureIndex)].status"] = textField
                formSectionView.formGridView.addArrangedSubview(textField)

                textField = newTextField(source: report,
                                         attributeKey: "signatures[\(signatureIndex)].dateTime",
                                         attributeType: .datetime,
                                         tag: &tag)
                formComponents["signatures[\(signatureIndex)].dateTime"] = textField
                formSectionView.formGridView.addArrangedSubview(textField)

                textField = newTextField(source: report,
                                         attributeKey: "signatures[\(signatureIndex)].typeOfPatientRepresentative",
                                         attributeType: .single(EnumKeyboardSource<SignatureTypeOfPatientRepresentative>()),
                                         tag: &tag)
                formComponents["signatures[\(signatureIndex)].typeOfPatientRepresentative"] = textField
                formSectionView.formGridView.addArrangedSubview(textField)

                textField = newTextField(source: report,
                                         attributeKey: "signatures[\(signatureIndex)].firstName",
                                         tag: &tag)
                textField.formGridBreak = true
                formComponents["signatures[\(signatureIndex)].firstName"] = textField
                formSectionView.formGridView.addArrangedSubview(textField)

                textField = newTextField(source: report,
                                         attributeKey: "signatures[\(signatureIndex)].lastName",
                                         tag: &tag)
                formComponents["signatures[\(signatureIndex)].lastName"] = textField
                formSectionView.formGridView.addArrangedSubview(textField)

                signatureIndex += 1
            }
        }
        updateFormFieldVisibility()
        setEditing(isEditing, animated: false)
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        if editing {
            if report.signatures.count > 0 && report.signatures[0].realm != nil {
                newReport = Report(clone: report)
            } else {
                newReport = report
            }
        } else if newReport != nil {
            self.newReport = nil
        }
        for formField in formComponents.values {
            formField.isEditing = editing
            formField.isEnabled = editing
            formField.target = newReport
            if !editing {
                _ = formField.resignFirstResponder()
            }
        }
    }

    @objc func deletePressed() {
        if let signatures = newReport?.signatures {
            delegate?.formViewController?(self, didDelete: Array(signatures))
        }
    }

    @objc func donePressed() {
        if let signatures = newReport?.signatures {
            delegate?.formViewController(self, didCollect: Array(signatures))
        }
    }

    func refreshFormFields(_ attributeKeys: [String]? = nil) {
        if let attributeKeys = attributeKeys {
            for attributeKey in attributeKeys {
                if let formField = formComponents[attributeKey], let target = formField.target {
                    formField.attributeValue = target.value(forKeyPath: attributeKey) as? NSObject
                }
            }
        } else {
            for formField in formComponents.values {
                if let attributeKey = formField.attributeKey, let target = formField.target {
                    formField.attributeValue = target.value(forKeyPath: attributeKey) as? NSObject
                }
            }
        }
    }

    func updateFormFieldVisibility() {
        for (i, signature) in (newReport ?? report).signatures.enumerated() {
            if let formField = formComponents["signatures[\(i)].typeOfPatientRepresentative"] {
                formField.isHidden = signature.typeOfPerson != SignatureType.patientRepresentative.rawValue
            }
            if let formField = formComponents["signatures[\(i)].firstName"] {
                formField.isHidden = signature.typeOfPerson == nil || signature.typeOfPerson == SignatureType.patient.rawValue
            }
            if let formField = formComponents["signatures[\(i)].lastName"] {
                formField.isHidden = signature.typeOfPerson == nil || signature.typeOfPerson == SignatureType.patient.rawValue
            }
        }
        formScrollView.updateLayout()
    }

    // MARK: - CheckboxDelegate

    func checkbox(_ checkbox: Checkbox, didChange isChecked: Bool) {
        guard let target = newReport ?? report, let attributeKey = checkbox.attributeKey else { return }
        if isChecked {
            // uncheck other options in the group
            if let section = FormSection.parent(of: checkbox) {
                var radios: [Checkbox] = []
                FormSection.subviews(&radios, in: section)
                for radio in radios {
                    if radio != checkbox {
                        radio.isChecked = false
                    }
                }
            }
            // set the value in the corresponding signature record
            target.setValue(checkbox.value, forKeyPath: attributeKey)
        } else {
            target.setValue(nil, forKeyPath: attributeKey)
        }
    }

    // MARK: - FormFieldDelegate

    func formComponentDidChange(_ component: PRKit.FormComponent) {
        if let field = component as? PRKit.FormField, let attributeKey = field.attributeKey, let target = field.target {
            if attributeKey.hasSuffix(".file"), let field = field as? SignatureField {
                if let signatureImage = field.signatureImage {
                    let tempDirURL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
                    let tempFileURL = tempDirURL.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
                    target.setValue(tempFileURL.lastPathComponent, forKeyPath: attributeKey)
                    target.setValue(tempFileURL.absoluteString, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".fileUrl"))
                    target.setValue(tempFileURL.pathExtension, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".fileAttachmentType"))
                    if target.value(forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".typeOfPerson")) as? String == SignatureType.patient.rawValue {
                        target.setValue(SignatureStatus.signed.rawValue, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".status"))
                    } else {
                        target.setValue(SignatureStatus.signedNotPatient.rawValue, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".status"))
                    }
                    target.setValue(Date(), forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".dateTime"))
                    DispatchQueue.global().async { [weak self] in
                        if let signatureImageData = signatureImage.pngData() {
                            do {
                                try signatureImageData.write(to: tempFileURL, options: [.atomic])
                                AppRealm.uploadFile(fileURL: tempFileURL)
                            } catch {
                                self?.presentAlert(error: error)
                            }
                        }
                    }
                } else {
                    target.setValue(nil, forKeyPath: attributeKey)
                    target.setValue(nil, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".fileUrl"))
                    target.setValue(nil, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".fileAttachmentType"))
                    target.setValue(nil, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".status"))
                    target.setValue(nil, forKeyPath: attributeKey.replacingOccurrences(of: ".file", with: ".dateTime"))
                }
                refreshFormFields([attributeKey.replacingOccurrences(of: ".file", with: ".status"), attributeKey.replacingOccurrences(of: ".file", with: ".dateTime")])
            } else {
                target.setValue(field.attributeValue, forKeyPath: attributeKey)
                if attributeKey.hasSuffix(".typeOfPerson") {
                    updateFormFieldVisibility()
                }
            }
        }
    }

    func formField(_ field: PRKit.FormField, wantsToPresent vc: UIViewController) {
        presentAnimated(vc)
    }
}
