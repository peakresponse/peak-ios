//
//  ReportViewController.swift
//  Triage
//
//  Created by Francis Li on 11/4/21.
//  Copyright © 2021 Francis Li. All rights reserved.
//

import Keyboardy
import LLMKit
import LLMKitAWSBedrock
import MLKitBarcodeScanning
import PRKit
internal import RealmSwift
import RollbarNotifier
import TranscriptionKit
import UIKit

protocol ReportViewControllerDelegate: AnyObject {
    func reportViewControllerNeedsEditing(_ vc: ReportViewController)
    func reportViewControllerNeedsSave(_ vc: ReportViewController)
}

// swiftlint:disable:next force_try
let numbersExpr = try! NSRegularExpression(pattern: #"(^|\s)(\d+)\s(\d+)"#, options: [.caseInsensitive])
// swiftlint:disable:next force_try
let pausesExpr = try! NSRegularExpression(pattern: #"(^|\s|, |\. )(uh|um)(\. |, |\s)"#, options: [.caseInsensitive])

// swiftlint:disable:next type_body_length
class ReportViewController: BaseViewController, FormBuilder, FormViewControllerDelegate, FormsViewControllerDelegate,
                            LatLngControlDelegate, LicenseScanViewControllerDelegate, LocationViewControllerDelegate,
                            RecordingFieldDelegate, RecordingViewControllerDelegate,
                            RoundRecordButtonDelegate, TranscriberDelegate,
                            CallFacilitiesViewControllerDelegate, CallViewControllerDelegate {
    weak var formScrollView: FormScrollView!
    weak var recordButton: RoundRecordButton!
    weak var addMedicationButton: PRKit.Button!
    weak var addProcedureButton: PRKit.Button!
    var formInputAccessoryView: UIView!
    var formComponents: [String: PRKit.FormComponent] = [:]
    var destinationFacilityField: PRKit.FormField!
    var agencyField: PRKit.FormField?
    var incidentNumberSpinner: UIActivityIndicatorView?
    var latLngControl: LatLngControl?
    var triageControl: TriageControl?
    var recordingsSection: FormSectionView!
    var signaturesSection: FormSectionView!
    var narrativeText: String?

    var report: Report! {
        didSet { observeReport() }
    }
    var notificationToken: NotificationToken?
    var newReport: Report?

    var player: Transcriber?
    var playingRecordingField: RecordingField?

    weak var delegate: ReportViewControllerDelegate?

    deinit {
        notificationToken?.invalidate()
    }

    // swiftlint:disable:next function_body_length
    override func viewDidLoad() {
        super.viewDidLoad()

        view.backgroundColor = .background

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

        let recordButton = RoundRecordButton()
        recordButton.translatesAutoresizingMaskIntoConstraints = false
        recordButton.delegate = self
        recordButton.addTarget(self, action: #selector(recordPressed), for: .touchUpInside)
        view.addSubview(recordButton)
        NSLayoutConstraint.activate([
            recordButton.rightAnchor.constraint(equalTo: view.rightAnchor, constant: -16),
            recordButton.bottomAnchor.constraint(equalTo: view.layoutMarginsGuide.bottomAnchor)
        ])
        self.recordButton = recordButton

        formScrollView.contentInset.bottom = 126

        formInputAccessoryView = FormInputAccessoryView(rootView: view)

        var formSectionView = formScrollView.addSection()
        var textField: PRKit.TextField!
        var tag = 1

        let isMCI = report.scene?.isMCI ?? false
        if isMCI {
            textField = newTextField(source: report, attributeKey: "pin", attributeType: .integer, tag: &tag)
            formComponents["pin"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            var zero = 0
            destinationFacilityField = newTextField(source: report, attributeKey: "disposition.destinationFacility", tag: &zero)
            destinationFacilityField.attributeValue = report.disposition?.destinationFacility?.displayName as? NSObject
            destinationFacilityField.isEnabled = false
            destinationFacilityField.isEditing = false
            destinationFacilityField.formGridOffset = 1
            formSectionView.formGridView.addArrangedSubview(destinationFacilityField)

            agencyField = newTextField(source: report, attributeKey: "response.agency", tag: &zero)
            agencyField?.attributeValue = report.response?.agency?.displayName as? NSObject
            agencyField?.isEnabled = false
            agencyField?.isEditing = false
            formSectionView.formGridView.addArrangedSubview(agencyField!)

            textField = newTextField(source: report, attributeKey: "response.unitNumber", keyboardType: .numbersAndPunctuation, tag: &tag)
            formComponents["response.unitNumber"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "response.callSign", keyboardType: .default, tag: &tag)
            formComponents["response.callSign"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            let triageControl = TriageControl()
            triageControl.priority = TriagePriority(rawValue: report.patient?.priority ?? -1)
            triageControl.addTarget(self, action: #selector(triagePriorityChanged(_:)), for: .valueChanged)
            triageControl.formGridBreak = true
            formSectionView.formGridView.addArrangedSubview(triageControl)
            self.triageControl = triageControl

            textField = newTextField(source: report, attributeKey: "patient.ageArray",
                                     attributeType: .integerWithUnit(EnumKeyboardSource<PatientAgeUnits>()),
                                     tag: &tag)
            formComponents["patient.ageArray"] = textField
            textField.formGridOffset = 1
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.gender",
                                     attributeType: .single(EnumKeyboardSource<PatientGender>()),
                                     tag: &tag)
            formComponents["patient.gender"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "narrative.text", tag: &tag)
            formComponents["narrative.text"] = textField
            textField.formGridSpan = 2
            formSectionView.formGridView.addArrangedSubview(textField)

            let locationField = newTextField(source: report, attributeKey: "patient.location", tag: &tag)
            formComponents["patient.location"] = locationField
            let locationView = UIView()
            locationView.addSubview(locationField)
            NSLayoutConstraint.activate([
                locationField.topAnchor.constraint(equalTo: locationView.topAnchor),
                locationField.leftAnchor.constraint(equalTo: locationView.leftAnchor),
                locationField.rightAnchor.constraint(equalTo: locationView.rightAnchor)
            ])
            let latLngControl = LatLngControl()
            latLngControl.delegate = self
            latLngControl.location = report.patient?.latLng
            latLngControl.translatesAutoresizingMaskIntoConstraints = false
            locationView.addSubview(latLngControl)
            NSLayoutConstraint.activate([
                latLngControl.topAnchor.constraint(equalTo: locationField.bottomAnchor, constant: 4),
                latLngControl.leftAnchor.constraint(equalTo: locationField.leftAnchor, constant: 16),
                latLngControl.rightAnchor.constraint(equalTo: locationField.rightAnchor, constant: -16),
                locationView.bottomAnchor.constraint(equalTo: latLngControl.bottomAnchor)
            ])
            self.latLngControl = latLngControl
            formSectionView.formGridView.addArrangedSubview(locationView)

            formSectionView = formScrollView.addSection()
            formSectionView.addHeader(text: "ReportViewController.patientInformation".localized,
                                      secondaryText: "ReportViewController.optional".localized)

            textField = newTextField(source: report, attributeKey: "patient.firstName", tag: &tag)
            formComponents["patient.firstName"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.lastName", tag: &tag)
            formComponents["patient.lastName"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.dob", attributeType: .date, tag: &tag)
            formComponents["patient.dob"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            let button = newButton(bundleImage: "Camera24px", title: "Button.scanLicense".localized)
            button.addTarget(self, action: #selector(scanLicensePressed(_:)), for: .touchUpInside)
            button.tag = tag
            tag += 1
            button.formGridBreak = true
            formSectionView.formGridView.addArrangedSubview(button)
        } else {
            let innerCols = UIStackView()
            innerCols.axis = .horizontal
            innerCols.distribution = .fill
            innerCols.spacing = 10
            textField = newTextField(source: report, attributeKey: "response.incidentNumber",
                                     keyboardType: .numbersAndPunctuation, tag: &tag)
            formComponents["response.incidentNumber"] = textField
            innerCols.addArrangedSubview(textField)

            let incidentNumberSpinner = UIActivityIndicatorView.withMediumStyle()
            incidentNumberSpinner.translatesAutoresizingMaskIntoConstraints = false
            incidentNumberSpinner.color = .base500
            incidentNumberSpinner.hidesWhenStopped = true
            textField.contentView.addSubview(incidentNumberSpinner)
            NSLayoutConstraint.activate([
                incidentNumberSpinner.leftAnchor.constraint(equalTo: textField.textView.leftAnchor),
                incidentNumberSpinner.centerYAnchor.constraint(equalTo: textField.textView.centerYAnchor)
            ])
            self.incidentNumberSpinner = incidentNumberSpinner

            let alertButton = PRKit.Button()
            alertButton.style = .destructiveSecondary
            alertButton.setTitle("Button.redAlert".localized, for: .normal)
            alertButton.addTarget(self, action: #selector(mciPressed), for: .touchUpInside)
            alertButton.widthAnchor.constraint(equalToConstant: 110).isActive = true
            innerCols.addArrangedSubview(alertButton)
            formSectionView.formGridView.addArrangedSubview(innerCols)

            let addressField = CellField()
            addressField.source = report
            addressField.labelText = "Scene.address".localized
            addressField.attributeKey = "scene.address"
            addressField.delegate = self
            addressField.text = report?.scene?.address
            formComponents["scene.address"] = addressField
            formSectionView.formGridView.addArrangedSubview(addressField)

            textField = newTextField(source: report, attributeKey: "response.unitNumber", keyboardType: .numbersAndPunctuation, tag: &tag)
            formComponents["response.unitNumber"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "response.callSign", keyboardType: .default, tag: &tag)
            formComponents["response.callSign"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "narrative.text", tag: &tag)
            formComponents["narrative.text"] = textField
            textField.formGridSpan = 2
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "time.unitNotifiedByDispatch", attributeType: .datetime, tag: &tag)
            formComponents["time.unitNotifiedByDispatch"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "time.arrivedAtPatient", attributeType: .datetime, tag: &tag)
            formComponents["time.arrivedAtPatient"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.unitDisposition",
                                     attributeType: .single(EnumKeyboardSource<UnitDisposition>()),
                                     tag: &tag)
            formComponents["disposition.unitDisposition"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.patientEvaluationCare",
                                     attributeType: .single(EnumKeyboardSource<PatientEvaluationCare>()),
                                     tag: &tag)
            formComponents["disposition.patientEvaluationCare"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.crewDisposition",
                                     attributeType: .single(EnumKeyboardSource<CrewDisposition>()),
                                     tag: &tag)
            formComponents["disposition.crewDisposition"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.transportDisposition",
                                     attributeType: .single(EnumKeyboardSource<TransportDisposition>()),
                                     tag: &tag)
            formComponents["disposition.transportDisposition"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.reasonForRefusalRelease",
                                     attributeType: .multi(EnumKeyboardSource<ReasonForRefusalRelease>()),
                                     tag: &tag)
            formComponents["disposition.reasonForRefusalRelease"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.hospitalTeamActivation",
                                     attributeType: .single(EnumKeyboardSource<HospitalTeamActivation>()),
                                     tag: &tag)
            formComponents["disposition.hospitalTeamActivation"] = textField
            textField.formGridBreak = true
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "disposition.hospitalTeamActivationAt",
                                     attributeType: .datetime,
                                     tag: &tag)
            textField.accessoryButtonImage = UIImage(named: "Phone40px", in: PRKitBundle.instance, compatibleWith: nil)
            textField.accessoryButton?.addTarget(self, action: #selector(prearrivalPressed), for: .touchUpInside)
            formComponents["disposition.hospitalTeamActivationAt"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            var zero = 0
            destinationFacilityField = newTextField(source: report, attributeKey: "disposition.destinationFacility", tag: &zero)
            destinationFacilityField.attributeValue = report.disposition?.destinationFacility?.displayName as? NSObject
            destinationFacilityField.isEnabled = false
            destinationFacilityField.isEditing = false
            formSectionView.formGridView.addArrangedSubview(destinationFacilityField)

            signaturesSection = FormSectionView()
            signaturesSection.addHeader(text: "ReportViewController.signatures".localized)
            var prevFormInstanceId: String?
            var formCount = 0
            for (i, signature) in report.signatures.enumerated() where signature.formInstanceId != prevFormInstanceId {
                addSignaturesField(i, source: report)
                prevFormInstanceId = signature.formInstanceId
                formCount += 1
            }
            var button = newButton(bundleImage: "Plus24px", title: "Button.collectSignatures".localized)
            button.addTarget(self, action: #selector(collectSignaturesPressed(_:)), for: .touchUpInside)
            button.tag = tag
            tag += 1000
            signaturesSection.addArrangedSubview(button)
            formScrollView.contentStackView.addArrangedSubview(signaturesSection)

            formSectionView = formScrollView.addSection()
            formSectionView.addHeader(text: "ReportViewController.patientInformation".localized,
                                      secondaryText: "ReportViewController.optional".localized)

            textField = newTextField(source: report, attributeKey: "patient.firstName", tag: &tag)
            formComponents["patient.firstName"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.lastName", tag: &tag)
            formComponents["patient.lastName"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.dob", attributeType: .date, tag: &tag)
            formComponents["patient.dob"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.ageArray",
                                     attributeType: .integerWithUnit(EnumKeyboardSource<PatientAgeUnits>()),
                                     tag: &tag)
            formComponents["patient.ageArray"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            textField = newTextField(source: report, attributeKey: "patient.gender",
                                     attributeType: .single(EnumKeyboardSource<PatientGender>()),
                                     tag: &tag)
            formComponents["patient.gender"] = textField
            formSectionView.formGridView.addArrangedSubview(textField)

            button = newButton(bundleImage: "Camera24px", title: "Button.scanLicense".localized)
            button.addTarget(self, action: #selector(scanLicensePressed(_:)), for: .touchUpInside)
            button.tag = tag
            tag += 1
            button.formGridBreak = true
            formSectionView.formGridView.addArrangedSubview(button)
        }

        formSectionView = formScrollView.addSection()
        formSectionView.addHeader(text: "ReportViewController.medicalInformation".localized,
                                  secondaryText: "ReportViewController.optional".localized)

        textField = newTextField(source: report, attributeKey: "situation.chiefComplaint", tag: &tag)
        formComponents["situation.chiefComplaint"] = textField
        textField.formGridSpan = 2
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: report, attributeKey: "situation.primarySymptom",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eSituation.09",
                                    sources: [ICD10CMKeyboardSource()],
                                    isMultiSelect: false,
                                    negatives: [.notApplicable])),
                                 tag: &tag)
        formComponents["situation.primarySymptom"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: report, attributeKey: "situation.otherAssociatedSymptoms",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eSituation.10",
                                    sources: [ICD10CMKeyboardSource()],
                                    isMultiSelect: true,
                                    negatives: [.notApplicable])),
                                 tag: &tag)
        formComponents["situation.otherAssociatedSymptoms"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: report, attributeKey: "history.medicalSurgicalHistory",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eHistory.08",
                                    sources: [ICD10CMKeyboardSource()],
                                    isMultiSelect: true,
                                    negatives: [.notApplicable, .noneReported, .refused, .unabletoComplete, .unresponsive])),
                                 tag: &tag)
        formComponents["history.medicalSurgicalHistory"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: report, attributeKey: "history.medicationAllergies",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eHistory.06",
                                    sources: [RxNormKeyboardSource(includeSystem: true)],
                                    isMultiSelect: true,
                                    negatives: [.notApplicable, .noKnownDrugAllergy, .refused, .unresponsive, .unabletoComplete],
                                    includeSystem: true)),
                                 tag: &tag)
        formComponents["history.medicationAllergies"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: report,
                                 attributeKey: "history.environmentalFoodAllergies",
                                 attributeType: .custom(NemsisKeyboard(
                                    field: "eHistory.07",
                                    sources: [SNOMEDKeyboardSource()],
                                    isMultiSelect: true)),
                                 tag: &tag)
        formComponents["history.environmentalFoodAllergies"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        for i in 0..<max(1, report.vitals.count) {
            formSectionView = newVitalsSection(i, source: report, tag: &tag)
            formScrollView.contentStackView.addArrangedSubview(formSectionView)
        }
        var button = newButton(bundleImage: "Plus24px", title: "Button.newVitals".localized)
        button.addTarget(self, action: #selector(newVitalsPressed(_:)), for: .touchUpInside)
        button.tag = tag
        formSectionView.addArrangedSubview(button)

        tag += 10000
        for i in 0..<max(1, report.procedures.count) {
            formSectionView = newProceduresSection(i, source: report, tag: &tag)
            formScrollView.contentStackView.addArrangedSubview(formSectionView)
        }
        button = newButton(bundleImage: "Plus24px", title: "Button.addProcedure".localized)
        button.addTarget(self, action: #selector(addProcedurePressed), for: .touchUpInside)
        button.tag = tag
        formSectionView.addArrangedSubview(button)
        addProcedureButton = button

        tag += 10000
        for i in 0..<max(1, report.medications.count) {
            formSectionView = newMedicationsSection(i, source: report, tag: &tag)
            formScrollView.contentStackView.addArrangedSubview(formSectionView)
        }
        button = newButton(bundleImage: "Plus24px", title: "Button.addMedication".localized)
        button.addTarget(self, action: #selector(addMedicationPressed), for: .touchUpInside)
        button.tag = tag
        formSectionView.addArrangedSubview(button)
        addMedicationButton = button

        recordingsSection = FormSectionView()
        recordingsSection.addHeader(text: "ReportViewController.recordings".localized)
        for i in 0..<report.files.count {
            addRecordingField(i, source: report)
        }
        formScrollView.contentStackView.addArrangedSubview(recordingsSection)

        formScrollView.updateLayout()

        updateFormFieldVisibility()

        setEditing(isEditing, animated: false)
    }

    override func keyboardWillShow(_ notification: Notification) {
        guard let frame = notification.userInfo?["UIKeyboardFrameEndUserInfoKey"] as? CGRect, frame.height > 0 else { return }
        if !isKeyboardShowing {
            recordButton.isHidden = true
        }
        super.keyboardWillShow(notification)
    }

    override func keyboardDidHide(_ notification: Notification) {
        super.keyboardDidHide(notification)
        recordButton.isHidden = false
    }

    func observeReport() {
        notificationToken?.invalidate()
        if report.response?.incidentNumber?.isEmpty ?? true {
            if report.response?.realm != nil {
                incidentNumberSpinner?.startAnimating()
                notificationToken = report.response?.observe { [weak self] (change) in
                    switch change {
                    case .change:
                        self?.refreshFormFieldsAndControls(["response.incidentNumber"])
                        if !(self?.report.response?.incidentNumber?.isEmpty ?? true) {
                            self?.incidentNumberSpinner?.stopAnimating()
                        }
                    case .error(let error):
                        self?.presentAlert(error: error)
                    case .deleted:
                        self?.dismissAnimated()
                    }
                }
            }
        }
    }

    func addRecordingField(_ i: Int, source: Report? = nil, target: Report? = nil) {
        let report = target ?? source
        let file = report?.files[i]
        let recordingField = RecordingField()
        recordingField.source = source
        recordingField.target = target
        recordingField.attributeKey = "files[\(i)]"
        recordingField.delegate = self
        recordingField.setDate(file?.createdAt ?? Date())
        recordingField.titleText = String(format: "ReportViewController.recording".localized, i + 1)
        recordingField.durationText = file?.metadata?["formattedDuration"] as? String ?? "--:--"
        if let sources = report?.predictions?["_sources"] as? [String: [String: Any]] {
            for source in sources.values {
                if (source["isFinal"] as? Bool) ?? false, (source["fileId"] as? String)?.lowercased() == file?.canonicalId?.lowercased() {
                    recordingField.text = source["text"] as? String
                    break
                }
            }
        }
        recordingsSection.formGridView.addArrangedSubview(recordingField)
    }

    func addSignaturesField(_ i: Int, source: Report? = nil, target: Report? = nil) {
        let report = target ?? source
        let signature = report?.signatures[i]
        let signaturesField = CellField()
        signaturesField.isLabelHidden = true
        signaturesField.source = source
        signaturesField.target = target
        signaturesField.attributeKey = "signatures[\(i)]"
        signaturesField.delegate = self
        signaturesField.text = signature?.form?.title
        signaturesSection.formGridView.addArrangedSubview(signaturesField)
    }

    // swiftlint:disable:next function_body_length
    func newVitalsSection(_ i: Int, source: Report? = nil, target: Report? = nil,
                          tag: inout Int) -> FormSectionView {
        let formSectionView = FormSectionView()
        formSectionView.type = Vital.self
        formSectionView.index = i
        formSectionView.addHeader(text: "ReportViewController.vitals".localized,
                                  secondaryText: "ReportViewController.optional".localized)

        var textField: PRKit.TextField!

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].vitalSignsTakenAt", attributeType: .datetime, tag: &tag)
        formComponents["vitals[\(i)].vitalSignsTakenAt"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].levelOfResponsiveness",
                                 attributeType: .single(EnumKeyboardSource<VitalLevelOfResponsiveness>()), tag: &tag)
        formComponents["vitals[\(i)].levelOfResponsiveness"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].bpSystolic", attributeType: .integer, tag: &tag)
        formComponents["vitals[\(i)].bpSystolic"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].bpDiastolic", attributeType: .integer, tag: &tag)
        formComponents["vitals[\(i)].bpDiastolic"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].heartRate", attributeType: .integer, unitText: " bpm", tag: &tag)
        formComponents["vitals[\(i)].heartRate"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].respiratoryRate", attributeType: .integer, unitText: " bpm", tag: &tag)
        formComponents["vitals[\(i)].respiratoryRate"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].pulseOximetry", attributeType: .integer, unitText: " %", tag: &tag)
        formComponents["vitals[\(i)].pulseOximetry"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        let tempField = TemperatureField()
        tempField.source = source
        tempField.target = target
        tempField.labelText = "Vital.temperature".localized
        tempField.attributeKey = "vitals[\(i)].temperature"
        tempField.delegate = self
        tempField.inputAccessoryView = formInputAccessoryView
        tempField.tag = tag
        tag += 2
        let obj = source ?? target
        tempField.cField!.attributeValue = obj?.value(forKeyPath: tempField.cField!.attributeKey!) as? NSObject
        tempField.fField!.attributeValue = obj?.value(forKeyPath: tempField.fField!.attributeKey!) as? NSObject
        tempField.cField!.status = obj?.predictionStatus(for: tempField.cField!.attributeKey!) ?? .none
        tempField.fField!.status = obj?.predictionStatus(for: tempField.fField!.attributeKey!) ?? .none
        formComponents[tempField.fField!.attributeKey!] = tempField.fField!
        formComponents[tempField.cField!.attributeKey!] = tempField.cField!
        formSectionView.formGridView.addArrangedSubview(tempField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].bloodGlucoseLevel", attributeType: .integer, tag: &tag)
        formComponents["vitals[\(i)].bloodGlucoseLevel"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].cardiacRhythm",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<VitalCardiacRhythm>(),
                                    isMultiSelect: true,
                                    negatives: [
                                        .notApplicable,
                                        .refused,
                                        .unabletoComplete
                                    ])),
                                 tag: &tag)
        formComponents["vitals[\(i)].cardiacRhythm"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].totalGlasgowComaScore", attributeType: .integer, tag: &tag)
        formComponents["vitals[\(i)].totalGlasgowComaScore"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].endTidalCarbonDioxide", attributeType: .decimal, tag: &tag)
        formComponents["vitals[\(i)].endTidalCarbonDioxide"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "vitals[\(i)].carbonMonoxide", attributeType: .decimal, unitText: " %", tag: &tag)
        formComponents["vitals[\(i)].carbonMonoxide"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        return formSectionView
    }

    func newProceduresSection(_ i: Int, source: Report? = nil, target: Report? = nil,
                              tag: inout Int) -> FormSectionView {
        let formSectionView = FormSectionView()
        formSectionView.type = Procedure.self
        formSectionView.index = i
        formSectionView.addHeader(text: "ReportViewController.procedures".localized,
                                  secondaryText: "ReportViewController.optional".localized)

        var textField: PRKit.TextField!

        textField = newTextField(source: source, target: target,
                                 attributeKey: "procedures[\(i)].performedAt", attributeType: .datetime, tag: &tag)
        formComponents["procedures[\(i)].performedAt"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "procedures[\(i)].procedure",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eProcedures.03",
                                    sources: [SNOMEDKeyboardSource()],
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable, .contraindicationNoted, .deniedByOrder, .refused, .unabletoComplete, .orderCriteriaNotMet
                                    ],
                                    isNegativeExclusive: false)),
                                 tag: &tag)
        formComponents["procedures[\(i)].procedure"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "procedures[\(i)].successful",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<NemsisBoolean>(),
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable
                                    ])),
                                 tag: &tag)
        formComponents["procedures[\(i)].successful"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "procedures[\(i)].responseToProcedure",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<ProcedureResponse>(),
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable
                                    ])),
                                 tag: &tag)
        formComponents["procedures[\(i)].responseToProcedure"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        return formSectionView
    }

    func newMedicationsSection(_ i: Int, source: Report? = nil, target: Report? = nil,
                               tag: inout Int) -> FormSectionView {
        let formSectionView = FormSectionView()
        formSectionView.type = Medication.self
        formSectionView.index = i
        formSectionView.addHeader(text: "ReportViewController.medications".localized,
                                  secondaryText: "ReportViewController.optional".localized)

        var textField: PRKit.TextField!

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].administeredAt", attributeType: .datetime, tag: &tag)
        formComponents["medications[\(i)].administeredAt"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].medication",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    field: "eMedications.03",
                                    sources: [RxNormKeyboardSource(includeSystem: true)],
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable, .contraindicationNoted, .deniedByOrder, .medicationAllergy, .medicationAlreadyTaken,
                                        .refused, .unabletoComplete, .orderCriteriaNotMet
                                    ],
                                    isNegativeExclusive: false,
                                    includeSystem: true)),
                                 tag: &tag)
        formComponents["medications[\(i)].medication"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].administeredRoute",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<MedicationAdministrationRoute>(),
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable,
                                        .unabletoComplete
                                    ])),
                                 tag: &tag)
        formComponents["medications[\(i)].administeredRoute"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].dosage",
                                 attributeType: .decimal,
                                 tag: &tag)
        formComponents["medications[\(i)].dosage"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].dosageUnits",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<MedicationDosageUnits>(),
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable
                                    ])),
                                 tag: &tag)
        formComponents["medications[\(i)].dosageUnits"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        textField = newTextField(source: source, target: target,
                                 attributeKey: "medications[\(i)].responseToMedication",
                                 attributeType: .custom(NemsisComboKeyboard(
                                    source: EnumKeyboardSource<MedicationResponse>(),
                                    isMultiSelect: false,
                                    negatives: [
                                        .notApplicable
                                    ])),
                                 tag: &tag)
        formComponents["medications[\(i)].responseToMedication"] = textField
        formSectionView.formGridView.addArrangedSubview(textField)

        return formSectionView
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        for formField in formComponents.values {
            formField.updateStyle()
        }
        destinationFacilityField.updateStyle()
        agencyField?.updateStyle()
    }

    func removeSections(type: AnyClass, greaterThan count: Int) {
        var lastSectionView: FormSectionView?
        for view in formScrollView.contentStackView.arrangedSubviews {
            if let sectionView = view as? FormSectionView, sectionView.type == type {
                if sectionView.index ?? 0 >= count {
                    for subview in sectionView.formGridView.arrangedSubviews {
                        if let subview = subview as? PRKit.FormField, let attributeKey = subview.attributeKey {
                            formComponents.removeValue(forKey: attributeKey)
                        }
                    }
                    if let button = sectionView.arrangedSubviews.last as? PRKit.Button {
                        button.removeFromSuperview()
                        lastSectionView?.addArrangedSubview(button)
                    }
                    sectionView.removeFromSuperview()
                } else {
                    lastSectionView = sectionView
                }
            }
        }
    }

    func disableEditing() {
        recordButton.isHidden = true
        triageControl?.updateButton.isEnabled = false
        for view in formScrollView.contentStackView.arrangedSubviews {
            if let view = view as? FormSectionView {
                if let button = view.arrangedSubviews.last as? PRKit.Button {
                    button.isHidden = true
                }
            }
        }
    }

    override func setEditing(_ editing: Bool, animated: Bool) {
        super.setEditing(editing, animated: animated)
        if editing {
            if report.realm != nil {
                newReport = Report(clone: report)
            } else {
                newReport = report
            }
        } else if let newReport = newReport {
            if newReport.vitals.count > report.vitals.count {
                removeSections(type: Vital.self, greaterThan: max(1, report.vitals.count))
            }
            if newReport.procedures.count > report.procedures.count {
                removeSections(type: Procedure.self, greaterThan: max(1, report.procedures.count))
            }
            if newReport.medications.count > report.medications.count {
                removeSections(type: Medication.self, greaterThan: max(1, report.medications.count))
            }
            if newReport.files.count > report.files.count {
                var recordingFields: [RecordingField] = []
                FormSection.subviews(&recordingFields, in: recordingsSection)
                for recordingField in recordingFields[report.files.count..<newReport.files.count] {
                    recordingField.removeFromSuperview()
                }
            }
            if newReport.signatures.count != report.signatures.count {
                // signatures can be deleted, so brute force reconstruct this section
                for view in signaturesSection.formGridView.arrangedSubviews {
                    view.removeFromSuperview()
                }
                let button = signaturesSection.arrangedSubviews.last as? PRKit.Button
                button?.removeFromSuperview()
                var prevFormInstanceId: String?
                var formCount = 0
                for (i, signature) in report.signatures.enumerated() {
                    if signature.formInstanceId != prevFormInstanceId {
                        addSignaturesField(i, source: report)
                        prevFormInstanceId = signature.formInstanceId
                        formCount += 1
                    }
                }
                if let button = button {
                    signaturesSection.addArrangedSubview(button)
                }
            }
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
        // handle special case controls
        latLngControl?.isEditing = editing
        // for brand new reports during an MCI, immedialy initiate location capture
        if editing && (report.scene?.isMCI ?? false) && report.realm == nil {
            latLngControl?.capturePressed()
        }
    }

    func resetFormFields() {
        for formComponent in formComponents.values {
            if let attributeKey = formComponent.attributeKey {
                formComponent.attributeValue = formComponent.source?.value(forKeyPath: attributeKey) as? NSObject
                if let formField = formComponent as? PRKit.FormField, let source = formField.source as? Predictions {
                    formField.status = source.predictionStatus(for: attributeKey)
                }
            }
        }
        destinationFacilityField.attributeValue = report.disposition?.destinationFacility?.displayName as? NSObject
        agencyField?.attributeValue = report.response?.agency?.displayName as? NSObject
        updateFormFieldVisibility()
    }

    func refreshFormFieldsAndControls(_ attributeKeys: [String]? = nil) {
        refreshFormFields(attributeKeys: attributeKeys)
        // if mci, update triage control
        if let triageControl = triageControl {
            triageControl.priority = TriagePriority(rawValue: newReport?.patient?.priority ?? -1)
        }
    }

    func updateFormFieldVisibility() {
        destinationFacilityField.isHidden = destinationFacilityField.attributeValue == nil
        if report.scene?.isMCI ?? false {
            agencyField?.isHidden = agencyField?.attributeValue == nil
            formComponents["response.unitNumber"]?.isHidden = destinationFacilityField.attributeValue == nil
            formComponents["response.callSign"]?.isHidden = destinationFacilityField.attributeValue == nil
        }
        if let unitDisposition = (newReport ?? report)?.disposition?.unitDisposition, unitDisposition == UnitDisposition.patientContactMade.rawValue {
            formComponents["disposition.patientEvaluationCare"]?.isHidden = false
            formComponents["disposition.crewDisposition"]?.isHidden = false
            formComponents["disposition.transportDisposition"]?.isHidden = false
        } else {
            formComponents["disposition.patientEvaluationCare"]?.isHidden = true
            formComponents["disposition.crewDisposition"]?.isHidden = true
            formComponents["disposition.transportDisposition"]?.isHidden = true
        }
        if let patientEvaluationCare = (newReport ?? report)?.disposition?.patientEvaluationCare,
           patientEvaluationCare == PatientEvaluationCare.patientEvaluatedRefusedCare.rawValue ||
            patientEvaluationCare == PatientEvaluationCare.patientRefused.rawValue {
            formComponents["disposition.reasonForRefusalRelease"]?.isHidden = false
        } else if let transportDisposition = (newReport ?? report)?.disposition?.transportDisposition,
                  transportDisposition == TransportDisposition.patientRefusedTransport.rawValue {
            formComponents["disposition.reasonForRefusalRelease"]?.isHidden = false
        } else {
            formComponents["disposition.reasonForRefusalRelease"]?.isHidden = true
        }
        if let hospitalTeamActivation = (newReport ?? report)?.disposition?.hospitalTeamActivation,
           hospitalTeamActivation != HospitalTeamActivation.no.rawValue {
            formComponents["disposition.hospitalTeamActivationAt"]?.isHidden = false
        } else {
            formComponents["disposition.hospitalTeamActivationAt"]?.isHidden = true
        }
        (formInputAccessoryView as? FormInputAccessoryView)?.updateButtons()
        formScrollView.updateLayout()
    }

    @objc func scanLicensePressed(_ button: PRKit.Button) {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        guard newReport != nil else { return }
        let vc = LicenseScanViewController()
        vc.delegate = self
        let navVC = UINavigationController(rootViewController: vc)
        navVC.modalPresentationStyle = .fullScreen
        navVC.isNavigationBarHidden = true
        presentAnimated(navVC)
    }

    @objc func collectSignaturesPressed(_ button: PRKit.Button) {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        guard newReport != nil else { return }
        let vc = FormsViewController()
        vc.delegate = self
        let navVC = UINavigationController(rootViewController: vc)
        navVC.modalPresentationStyle = .fullScreen
        navVC.isNavigationBarHidden = true
        presentAnimated(navVC)
    }

    @objc func newVitalsPressed(_ button: PRKit.Button) {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        guard let newReport = newReport else { return }
        let vital = Vital.newRecord()
        let i = newReport.vitals.count
        var tag = button.tag
        newReport.vitals.append(vital)

        guard let prevFormSectionView = button.firstParentView(of: FormSectionView.self) as? FormSectionView else { return }
        guard let prevIndex = formScrollView.contentStackView.arrangedSubviews.firstIndex(of: prevFormSectionView) else { return }

        let formSectionView = newVitalsSection(i, target: newReport, tag: &tag)
        formScrollView.contentStackView.insertArrangedSubview(formSectionView, at: prevIndex + 1)
        button.tag = tag
        button.removeFromSuperview()
        formSectionView.addArrangedSubview(button)

        formSectionView.updateLayout()
    }

    @objc func addProcedurePressed(_ button: PRKit.Button) {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        guard let newReport = newReport else { return }
        let procedure = Procedure.newRecord()
        let i = newReport.procedures.count
        var tag = button.tag
        newReport.procedures.append(procedure)

        guard let prevFormSectionView = button.firstParentView(of: FormSectionView.self) as? FormSectionView else { return }
        guard let prevIndex = formScrollView.contentStackView.arrangedSubviews.firstIndex(of: prevFormSectionView) else { return }

        let formSectionView = newProceduresSection(i, target: newReport, tag: &tag)
        formScrollView.contentStackView.insertArrangedSubview(formSectionView, at: prevIndex + 1)
        button.tag = tag
        button.removeFromSuperview()
        formSectionView.addArrangedSubview(button)

        formSectionView.updateLayout()
    }

    @objc func addMedicationPressed(_ button: PRKit.Button) {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        guard let newReport = newReport else { return }
        let medication = Medication.newRecord()
        let i = newReport.medications.count
        var tag = button.tag
        newReport.medications.append(medication)

        guard let prevFormSectionView = button.firstParentView(of: FormSectionView.self) as? FormSectionView else { return }
        guard let prevIndex = formScrollView.contentStackView.arrangedSubviews.firstIndex(of: prevFormSectionView) else { return }

        let formSectionView = newMedicationsSection(i, target: newReport, tag: &tag)
        formScrollView.contentStackView.insertArrangedSubview(formSectionView, at: prevIndex + 1)
        button.tag = tag
        button.removeFromSuperview()
        formSectionView.addArrangedSubview(button)

        formSectionView.updateLayout()
    }

    @objc func recordPressed() {
        if !isEditing {
            guard let delegate = delegate else { return }
            delegate.reportViewControllerNeedsEditing(self)
        }
        narrativeText = newReport?.narrative?.text
        let vc = RecordingViewController()
        vc.delegate = self
        presentAnimated(vc)
    }

    @objc func mciPressed() {
        let modal = ModalViewController()
        modal.isDismissedOnAction = false
        modal.messageText = "ReportViewController.redAlert.message".localized
        modal.addAction(UIAlertAction(title: "Button.startMCI".localized, style: .destructive, handler: { [weak self] (_) in
            guard let self = self else { return }
            AppRealm.startScene(report: self.report) { [weak self] (canonicalId, error) in
                DispatchQueue.main.async {
                    modal.dismiss(animated: true)
                }
                if let canonicalId = canonicalId {
                    AppSettings.sceneId = canonicalId
                    if let error = error {
                        DispatchQueue.main.async { [weak self] in
                            guard let self = self else { return }
                            self.presentAlert(error: error)
                        }
                    } else {
                        DispatchQueue.main.async {
                            AppDelegate.enterScene(id: canonicalId)
                        }
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        self.presentAlert(error: ApiClientError.unexpected)
                    }
                }
            }
        }))
        modal.addAction(UIAlertAction(title: "Button.cancel".localized, style: .cancel))
        presentAnimated(modal)
    }

    @objc func prearrivalPressed() {
        let vc = CallFacilitiesViewController()
        vc.reason = .hospitalTeamActivation
        vc.filter = HospitalTeamActivation(rawValue: (newReport ?? report)?.disposition?.hospitalTeamActivation ?? "")
        vc.delegate = self
        present(vc)
    }

    @objc func triagePriorityChanged(_ sender: TriageControl) {
        if !isEditing {
            newReport = Report(clone: report)
        }
        newReport?.patient?.priority = sender.priority?.rawValue
        if newReport?.disposition?.destinationFacility == nil {
            newReport?.filterPriority = newReport?.patient?.priority
        }
        if !isEditing {
            delegate?.reportViewControllerNeedsSave(self)
        }
    }

    // MARK: - CallFacilitiesViewControllerDelegate

    func callFacilitiesViewController(_ vc: CallFacilitiesViewController, didSelect regionFacility: RegionFacility) {
        vc.dismissAnimated { [weak self] in
            let cvc = CallViewController()
            cvc.delegate = self
            cvc.callReason = vc.reason
            cvc.ring(regionFacility, with: self?.newReport ?? self?.report)
            self?.presentAnimated(cvc)
        }
    }

    // MARK: - CallViewControllerDelegate

    func callViewControllerDidFinish(_ vc: CallViewController) {
        if vc.callReason == .hospitalTeamActivation, (newReport ?? report)?.disposition?.hospitalTeamActivationAt == nil {
            if !isEditing {
                newReport = Report(clone: report)
            }
            newReport?.disposition?.hospitalTeamActivationAt = vc.callConnectedAt
            if !isEditing {
                delegate?.reportViewControllerNeedsSave(self)
            }
            refreshFormFieldsAndControls(["disposition.hospitalTeamActivationAt"])
        }
        vc.dismiss(animated: true)
    }

    // MARK: - FormFieldDelegate

    func formComponentDidChange(_ component: PRKit.FormComponent) {
        if let field = component as? PRKit.FormField, let attributeKey = field.attributeKey, let target = field.target {
            target.setValue(field.attributeValue, forKeyPath: attributeKey)
            // some hard-coded field visibility rules, until a more generalized implementation can be designed
            switch attributeKey {
            case "patient.dob":
                // also calculate and refresh age
                newReport?.patient?.calculateAge()
                refreshFormFieldsAndControls(["patient.ageArray"])
            case "time.arrivedAtPatient":
                // if arrived at patient, set unit disposition to Patient Contact Made automatically if not already set
                if field.attributeValue != nil, newReport?.disposition?.unitDisposition == nil {
                    newReport?.disposition?.unitDisposition = UnitDisposition.patientContactMade.rawValue
                    refreshFormFieldsAndControls(["disposition.unitDisposition"])
                }
                updateFormFieldVisibility()
            case "disposition.unitDisposition":
                if UnitDisposition.patientContactMade.rawValue != field.attributeValue as? String {
                    // clear and hide patient/crew/transport/refusal disposition fields
                    newReport?.disposition?.patientEvaluationCare = nil
                    newReport?.disposition?.crewDisposition = nil
                    newReport?.disposition?.transportDisposition = nil
                    newReport?.disposition?.reasonForRefusalRelease = nil
                    refreshFormFieldsAndControls(["disposition.patientEvaluationCare", "disposition.crewDisposition",
                                       "disposition.transportDisposition", "disposition.reasonForRefusalRelease"])
                }
                updateFormFieldVisibility()
            case "disposition.patientEvaluationCare", "disposition.transportDisposition":
                if newReport?.disposition?.patientEvaluationCare != PatientEvaluationCare.patientEvaluatedRefusedCare.rawValue &&
                    newReport?.disposition?.patientEvaluationCare != PatientEvaluationCare.patientRefused.rawValue &&
                    newReport?.disposition?.transportDisposition != TransportDisposition.patientRefusedTransport.rawValue {
                    newReport?.disposition?.reasonForRefusalRelease = nil
                    refreshFormFieldsAndControls(["disposition.reasonForRefusalRelease"])
                }
                updateFormFieldVisibility()
            case "disposition.hospitalTeamActivation":
                if newReport?.disposition?.hospitalTeamActivation == nil ||
                    newReport?.disposition?.hospitalTeamActivation == HospitalTeamActivation.no.rawValue {
                    newReport?.disposition?.hospitalTeamActivationAt = nil
                    refreshFormFieldsAndControls(["disposition.hospitalTeamActivationAt"])
                }
                updateFormFieldVisibility()
            default:
                break
            }
        }
    }

    func formFieldDidPress(_ field: PRKit.FormField) {
        if let attributeKey = field.attributeKey {
            if attributeKey.hasPrefix("signatures[") {
                if let report = newReport ?? report, let signature = report.value(forKeyPath: attributeKey) as? Signature, let form = signature.form {
                    let vc = FormViewController()
                    vc.modalPresentationStyle = .fullScreen
                    vc.form = form
                    let newReport = Report.newRecord()
                    newReport.signatures.append(objectsIn: report.signatures.filter { $0.formInstanceId == signature.formInstanceId })
                    vc.report = report
                    vc.isEditing = isEditing
                    if !isEditing {
                        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(title: "Button.done".localized, style: .plain, target: self, action: #selector(dismissAnimated))
                    }
                    vc.delegate = self
                    presentAnimated(vc)
                }
            } else if attributeKey == "scene.address" {
                let vc = LocationViewController()
                vc.delegate = self
                vc.scene = report.scene
                vc.newScene = newReport?.scene
                _ = vc.view
                vc.isEditing = isEditing
                navigationController?.pushViewController(vc, animated: true)
            }
        }
    }

    func formField(_ field: PRKit.FormField, wantsToPresent vc: UIViewController) {
        presentAnimated(vc)
    }

    // MARK: - FormViewControllerDelegate

    func formViewController(_ vc: FormViewController, didCollect signatures: [Signature]) {
        dismissAnimated()
    }

    func formViewController(_ vc: FormViewController, didDelete signatures: [Signature]) {
        guard let formInstanceId = signatures.first?.formInstanceId else { return }
        if let newReport = newReport {
            // remove the corresponding field
            for view in signaturesSection.formGridView.arrangedSubviews {
                if let cellField = view as? CellField,
                   let attributeKey = cellField.attributeKey,
                   let signature = newReport.value(forKeyPath: attributeKey) as? Signature,
                   signature.formInstanceId == formInstanceId {
                    cellField.removeFromSuperview()
                    break
                }
            }
            // remove all the signatures from the target object
            var newSignatures = Array(newReport.signatures)
            newSignatures.removeAll(where: { signatures.contains($0) })
            newReport.signatures.removeAll()
            newReport.signatures.append(objectsIn: newSignatures)
        }
        dismissAnimated()
    }

    // MARK: - FormsViewControllerDelegate

    func formsViewController(_ vc: FormsViewController, didCollect signatures: [Signature]) {
        dismissAnimated()
        if let newReport = newReport {
            let i = newReport.signatures.count
            var formCount = 0
            var prevFormInstanceId: String?
            for signature in newReport.signatures where signature.formInstanceId != prevFormInstanceId {
                prevFormInstanceId = signature.formInstanceId
                formCount += 1
            }
            newReport.signatures.append(objectsIn: signatures)

            let button = signaturesSection.arrangedSubviews.last as? PRKit.Button
            button?.removeFromSuperview()
            addSignaturesField(i, source: report, target: newReport)
            if let button = button {
                signaturesSection.addArrangedSubview(button)
            }

            signaturesSection.updateLayout()
        }
    }

    // MARK: - LatLngControlDelegate

    func latLngControlMapPressed(_ control: LatLngControl) {
        let vc = ReportMapViewController()
        vc.report = newReport ?? report
        presentAnimated(vc)
    }

    func latLngControlDidCaptureLocation(_ control: LatLngControl) {
        newReport?.patient?.latLng = control.location
    }

    // MARK: - LicenseScanViewControllerDelegate

    func licenseScanViewController(_ vc: LicenseScanViewController, didScan license: BarcodeDriverLicense) {
        dismissAnimated()
        newReport?.patient?.firstName = license.firstName
        newReport?.patient?.lastName = license.lastName
        if let gender = license.gender {
            switch gender {
            case "1":
                newReport?.patient?.gender = PatientGender.male.rawValue
            case "2":
                newReport?.patient?.gender = PatientGender.female.rawValue
            default:
                break
            }
        }
        if let birthDate = license.birthDate, let issuingCountry = license.issuingCountry {
            var dob: String?
            if issuingCountry == "USA" {
                let month = birthDate[..<birthDate.index(birthDate.startIndex, offsetBy: 2)]
                let day = birthDate[birthDate.index(birthDate.startIndex, offsetBy: 2)...birthDate.index(birthDate.startIndex, offsetBy: 3)]
                let year = birthDate[birthDate.index(birthDate.startIndex, offsetBy: 4)...]
                dob = "\(year)-\(month)-\(day)"
            }
            if let dob = dob {
                newReport?.patient?.dob = dob
            }
        }
        refreshFormFieldsAndControls(["patient.firstName", "patient.lastName", "patient.gender", "patient.dob", "patient.ageArray"])
    }

    // MARK: - LocationViewControllerDelegate

    func locationViewControllerDidChange(_ vc: LocationViewController) {
        refreshFormFieldsAndControls(["scene.address"])
    }

    // MARK: - RecordingFieldDelegate

    func recordingField(_ field: RecordingField, didPressPlayButton button: UIButton) {
        let startPlaying = !field.isPlaying
        if field != playingRecordingField || field.isPlaying {
            playingRecordingField?.durationText = player?.recordingLength.asTimeIntervalString()
            playingRecordingField?.isPlaying = false
            playingRecordingField = nil
            player?.stopPlayback()
        }
        if startPlaying {
            if player == nil {
                player = Transcriber()
                player?.delegate = self
            }
            if let keyPath = field.attributeKey, let file = (field.target ?? field.source)?.value(forKeyPath: keyPath) as? File,
               let fileUrl = file.fileUrl ?? file.file {
                field.isActivityIndicatorAnimating = true
                AppCache.cachedFile(from: fileUrl) { [weak self] (url, error) in
                    DispatchQueue.main.async { [weak self] in
                        guard let self = self else { return }
                        field.isActivityIndicatorAnimating = false
                        if let error = error {
                            self.presentAlert(error: error)
                        } else if let url = url {
                            do {
                                self.player?.fileURL = url
                                try self.player?.startPlayback()
                                self.playingRecordingField = field
                                field.durationText = "00:00:00"
                                field.isPlaying = true
                            } catch {
                                self.presentAlert(error: error)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - RecordingViewControllerDelegate

    func recordingViewController(_ vc: RecordingViewController, didRecognizeText text: String,
                                 fileId: String, transcriptId: String, metadata: [String: Any], isFinal: Bool) {
        // fix weird number handling from AWS Transcribe (i.e. one-twenty recognized as "1 20" instead of "120")
        var processedText = numbersExpr.stringByReplacingMatches(in: text,
                                                                 options: [],
                                                                 range: NSRange(location: 0, length: text.count),
                                                                 withTemplate: "$1$2$3")
        // remove pauses from the text
        processedText = pausesExpr.stringByReplacingMatches(in: processedText,
                                                            options: [],
                                                            range: NSRange(location: 0, length: processedText.count),
                                                            withTemplate: " ")
        newReport?.narrative?.text = "\(narrativeText ?? "") \(processedText)".trimmingCharacters(in: .whitespacesAndNewlines)
        let formField = formComponents["narrative.text"]
        formField?.attributeValue = newReport?.narrative?.text as NSObject?
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            self?.newReport?.extractValues(from: processedText, fileId: fileId, transcriptId: transcriptId,
                                           metadata: metadata, isFinal: isFinal)
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.refreshFormFieldsAndControls()
                self.updateFormFieldVisibility()
                if isFinal {
                    // update recording field with text
                    var recordingFields: [RecordingField] = []
                    FormSection.subviews(&recordingFields, in: self.recordingsSection)
                    for recordingField in recordingFields {
                        if let keyPath = recordingField.attributeKey,
                           let file = (recordingField.target ?? recordingField.source)?.value(forKeyPath: keyPath) as? File,
                           file.canonicalId == fileId {
                            recordingField.text = text
                            break
                        }
                    }
                }
            }
        }
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    func recordingViewController(_ vc: RecordingViewController, didFinishRecording fileId: String, fileURL: URL,
                                 duration: TimeInterval, formattedDuration: String) {
        // dispatch to LLM
        if let text = newReport?.narrative?.text,
           let awsCredentials = AppSettings.awsCredentials {
            AWSBedrockBot.configure(region: "us-west-2",
                                    accessKeyId: awsCredentials["AccessKeyId"] ?? "",
                                    secretAccessKey: awsCredentials["SecretAccessKey"] ?? "",
                                    sessionToken: awsCredentials["SessionToken"])
            if let bot = BotFactory.instantiate(for: .init(type: .awsBedrock)) as? AWSBedrockBot {
                Task {
                    do {
                        async let situationExtraction = bot.invoke(promptId: "arn:aws:bedrock:us-west-2:780568202418:prompt/WFLPLJKH5D:2", with: [
                            "narrative": text,
                            "current_timestamp": Date().asISO8601String()
                        ])
                        async let historyExtraction = bot.invoke(promptId: "arn:aws:bedrock:us-west-2:780568202418:prompt/DVRCDGUVZG:3", with: [
                            "narrative": text
                        ])
                        async let medicationExtraction = bot.invoke(promptId: "arn:aws:bedrock:us-west-2:780568202418:prompt/VUNJAF2YFN:3", with: [
                            "narrative": text
                        ])
                        async let procedureExtraction = bot.invoke(promptId: "arn:aws:bedrock:us-west-2:780568202418:prompt/32NJ5BRZGB:3", with: [
                            "narrative": text
                        ])
                        let (situationResponse, historyResponse, medicationResponse, procedureResponse) =
                            try await (situationExtraction, historyExtraction, medicationExtraction, procedureExtraction)

                        if let json = situationResponse.asJSON(),
                           let cc = json["chief_complaint"] as? String,
                           let symptoms = json["symptoms"] as? [[String: Any]] {
                            var primarySymptom: NemsisValue?
                            var otherSymptoms: [NemsisValue] = []
                            for symptom in symptoms {
                                if let value = symptom["value"] as? String {
                                    if primarySymptom == nil {
                                        primarySymptom = NemsisValue(text: value)
                                    } else {
                                        otherSymptoms.append(NemsisValue(text: value))
                                    }
                                }
                            }
                            await MainActor.run {
                                var fields: [String] = ["situation.chiefComplaint"]
                                newReport?.setValue(cc, forKeyPath: "situation.chiefComplaint")
                                if primarySymptom != nil {
                                    newReport?.setValue(primarySymptom, forKeyPath: "situation.primarySymptom")
                                    fields.append("situation.primarySymptom")
                                }
                                if !otherSymptoms.isEmpty {
                                    newReport?.setValue(otherSymptoms, forKeyPath: "situation.otherAssociatedSymptoms")
                                    fields.append("situation.otherAssociatedSymptoms")
                                }
                                refreshFormFieldsAndControls(fields)
                            }
                        }
                        if let json = historyResponse.asJSON(),
                           let history = json["medical_surgical_history"] as? [[String: Any]],
                           let allergies = json["environmental_food_allergies"] as? [[String: Any]] {
                            var medicalSurgicalHistory: [NemsisValue] = []
                            for item in history {
                                if let value = item["value"] as? String {
                                    medicalSurgicalHistory.append(NemsisValue(text: value))
                                }
                            }
                            var environmentalFoodAllergies: [NemsisValue] = []
                            for item in allergies {
                                if let value = item["value"] as? String {
                                    environmentalFoodAllergies.append(NemsisValue(text: value))
                                }
                            }
                            await MainActor.run {
                                var fields: [String] = []
                                if !medicalSurgicalHistory.isEmpty {
                                    newReport?.setValue(medicalSurgicalHistory, forKeyPath: "history.medicalSurgicalHistory")
                                    fields.append("history.medicalSurgicalHistory")
                                }
                                if !environmentalFoodAllergies.isEmpty {
                                    newReport?.setValue(environmentalFoodAllergies, forKeyPath: "history.environmentalFoodAllergies")
                                    fields.append("history.environmentalFoodAllergies")
                                }
                                refreshFormFieldsAndControls(fields)
                            }
                        }
                        if let json = medicationResponse.asJSON(),
                           let medAllergies = json["medication_allergies"] as? [[String: Any]],
                           let medsAdministered = json["medication_administered"] as? [[String: Any]] {
                            var allergies: [NemsisValue] = []
                            for item in medAllergies {
                                if let codeType = item["code_type"] as? String, let value = item["value"] as? String {
                                    let val = NemsisValue(text: value)
                                    val.attributes = ["CodeType": codeType]
                                    allergies.append(val)
                                }
                            }
                            await MainActor.run {
                                var fields: [String] = []
                                if !allergies.isEmpty {
                                    newReport?.setValue(allergies, forKeyPath: "history.medicationAllergies")
                                    fields.append("history.medicationAllergies")
                                }
                                var i: Int = (newReport?.medications.count ?? 1) - 1
                                for item in medsAdministered {
                                    if let codeType = item["code_type"] as? String, let value = item["value"] as? String {
                                        newReport?.setValue(Date(), forKeyPath: "medications[\(i)].administeredAt")
                                        fields.append("medications[\(i)].administeredAt")
                                        let val = NemsisValue(text: value)
                                        val.attributes = ["CodeType": codeType]
                                        newReport?.setValue(val, forKeyPath: "medications[\(i)].medication")
                                        fields.append("medications[\(i)].medication")
                                    }
                                    if let dosage = item["dosage"] as? String {
                                        newReport?.setValue(dosage, forKeyPath: "medications[\(i)].dosage")
                                        fields.append("medications[\(i)].dosage")
                                    }
                                    if let dosageUnit = item["dosage_unit"] as? String {
                                        newReport?.setValue(NemsisValue(text: dosageUnit), forKeyPath: "medications[\(i)].dosageUnits")
                                        fields.append("medications[\(i)].dosageUnits")
                                    }
                                    if let route = item["route"] as? String {
                                        newReport?.setValue(NemsisValue(text: route), forKeyPath: "medications[\(i)].administeredRoute")
                                        fields.append("medications[\(i)].administeredRoute")
                                    }
                                    i += 1
                                    while i >= (newReport?.medications.count ?? 0) {
                                        addMedicationPressed(addMedicationButton)
                                    }
                                }
                                refreshFormFieldsAndControls(fields)
                            }
                        }
                        if let json = procedureResponse.asJSON(),
                           let procedures = json["procedures"] as? [[String: Any]] {
                            await MainActor.run {
                                var fields: [String] = []
                                var i: Int = (newReport?.procedures.count ?? 1) - 1
                                for item in procedures {
                                    if let value = item["code"] as? String {
                                        newReport?.setValue(Date(), forKeyPath: "procedures[\(i)].performedAt")
                                        newReport?.setValue(NemsisValue(text: value), forKeyPath: "procedures[\(i)].procedure")
                                        fields.append("procedures[\(i)].performedAt")
                                        fields.append("procedures[\(i)].procedure")
                                    }
                                    i += 1
                                    while i >= (newReport?.procedures.count ?? 0) {
                                        addProcedurePressed(addProcedureButton)
                                    }
                                }
                                refreshFormFieldsAndControls(fields)
                            }
                        }
                    } catch let error {
                        Rollbar.errorError(error)
                    }
                    await MainActor.run {
                        dismissAnimated()
                    }
                }
            }
        } else {
            dismissAnimated()
        }

        let file = File.newRecord()
        file.canonicalId = fileId
        file.file = fileURL.lastPathComponent
        file.fileUrl = fileURL.absoluteString
        file.fileAttachmentType = fileURL.pathExtension
        file.externalElectronicDocumentType = FileDocumentType.otherAudioRecording.rawValue
        file.metadata = [
            "duration": duration,
            "formattedDuration": formattedDuration
        ]
        if let newReport = newReport {
            let i = newReport.files.count
            newReport.files.append(file)
            AppRealm.uploadFile(fileURL: fileURL)
            addRecordingField(i, target: newReport)
            recordingsSection.updateLayout()
        }
    }

    func recordingViewController(_ vc: RecordingViewController, didThrowError error: Error) {
        switch error {
        case TranscriberError.speechRecognitionNotAuthorized:
            // even with speech recognition off, we can still allow a recording...
            vc.startRecording()
        default:
            dismiss(animated: true) { [weak self] in
                self?.presentAlert(error: error)
            }
        }
    }

    func recordingViewControllerDidCancel(_ vc: RecordingViewController) {
        newReport?.narrative?.text = narrativeText
        let formField = formComponents["narrative.text"]
        formField?.attributeValue = newReport?.narrative?.text as NSObject?
        // TODO: restore all modified fields
        self.refreshFormFieldsAndControls()
        self.updateFormFieldVisibility()
        dismissAnimated()
    }

    // MARK: - RoundRecordButtonDelegate

    func recordButton(_ button: RoundRecordButton, willPresent alert: UIAlertController) -> UIViewController {
        return self
    }

    // MARK: - TranscriberDelegate

    func transcriberDidPlay(_ transcriber: TranscriptionKit.Transcriber, seconds: TimeInterval) {
        if let playingRecordingField {
            playingRecordingField.durationText = seconds.asTimeIntervalString()
        }
    }

    func transcriberDidFinishPlaying(_ transcriber: TranscriptionKit.Transcriber, successfully: Bool, error: (any Error)?) {
        if let playingRecordingField {
            playingRecordingField.durationText = transcriber.recordingLength.asTimeIntervalString()
            playingRecordingField.isPlaying = false
            self.playingRecordingField = nil
        }
    }

    func transcriberDidFailToRecord(_ transcriber: TranscriptionKit.Transcriber, error: any Error) {
    }

    func transcriberDidRequestRecordAuthorization(_ transcriber: TranscriptionKit.Transcriber,
                                                  status: TranscriptionKit.TranscriberAuthorizationStatus) {
    }

    func transcriberDidRecord(_ transcriber: TranscriptionKit.Transcriber, seconds: TimeInterval, data: [Float]) {
    }

    func transcriberDidFinishRecording(_ transcriber: TranscriptionKit.Transcriber, duration seconds: TimeInterval) {
    }

    func transcriberDidRequestSpeechAuthorization(_ transcriber: TranscriptionKit.Transcriber,
                                                  status: TranscriptionKit.TranscriberAuthorizationStatus) {
    }

    func transcriberDidRecognize(_ transcriber: TranscriptionKit.Transcriber, text: String,
                                 fileId: String, transcriptId: String, metadata: [String: Any], isFinal: Bool) {
    }

    func transcriberDidFinishRecognition(_ transcriber: TranscriptionKit.Transcriber, error: (any Error)?) {
    }
    // swiftlint:disable:next file_length
}
