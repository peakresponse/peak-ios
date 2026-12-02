//
//  RoundRecordButton.swift
//  Triage
//
//  Created by Francis Li on 12/2/26.
//  Copyright © 2026 Francis Li. All rights reserved.
//

import PRKit
import TranscriptionKit
import UIKit

@objc protocol RoundRecordButtonDelegate {
    @objc optional func recordButton(_ button: RoundRecordButton, willPresent alert: UIAlertController) -> UIViewController
}

class RoundRecordButton: UIControl {
    weak var stackView: UIStackView!
    weak var bluetoothButton: UIButton!
    weak var recordButton: PRKit.RoundButton!

    weak var delegate: RoundRecordButtonDelegate?

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // swiftlint:disable:next function_body_length
    private func commonInit() {
        backgroundColor = .clear

        let stackView = UIStackView()
        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .vertical
        stackView.spacing = 16
        stackView.alignment = .center
        addSubview(stackView)
        NSLayoutConstraint.activate([
            stackView.topAnchor.constraint(equalTo: topAnchor),
            stackView.leftAnchor.constraint(equalTo: leftAnchor),
            stackView.rightAnchor.constraint(equalTo: rightAnchor),
            bottomAnchor.constraint(equalTo: stackView.bottomAnchor)
        ])
        self.stackView = stackView

        let bluetoothButton = UIButton(type: .custom)
        bluetoothButton.translatesAutoresizingMaskIntoConstraints = false
        bluetoothButton.setBackgroundImage(.resizableImage(withColor: .lowPriorityGrey, cornerRadius: 27,
                                                           borderColor: .clear, borderWidth: 3),
                                           for: .normal)
        bluetoothButton.setBackgroundImage(.resizableImage(withColor: .mainGrey, cornerRadius: 27,
                                                           borderColor: .clear, borderWidth: 3),
                                           for: .highlighted)
        bluetoothButton.setBackgroundImage(.resizableImage(withColor: .greyPeakBlue, cornerRadius: 27,
                                                           borderColor: .white, borderWidth: 3),
                                           for: .selected)
        bluetoothButton.setBackgroundImage(.resizableImage(withColor: .darkPeakBlue, cornerRadius: 27,
                                                           borderColor: .white, borderWidth: 3),
                                           for: [.selected, .highlighted])
        bluetoothButton.adjustsImageWhenHighlighted = false
        bluetoothButton.setImage(UIImage(named: "Bluetooth"), for: .normal)
        bluetoothButton.addTarget(self, action: #selector(bluetoothPressed), for: .touchUpInside)
        bluetoothButton.addShadow(withOffset: CGSize(width: 0, height: 6), radius: 10, color: .dropShadow, opacity: 0.15)
        stackView.addArrangedSubview(bluetoothButton)
        self.bluetoothButton = bluetoothButton

        let recordButton = PRKit.RoundButton(frame: CGRect(x: 0, y: 0, width: 94, height: 94))
        recordButton.translatesAutoresizingMaskIntoConstraints = false
        recordButton.setImage(UIImage(named: "RecordMic40px", in: PRKitBundle.instance, compatibleWith: nil), for: .normal)
        recordButton.tintColor = .white
        recordButton.adjustsImageWhenHighlighted = false
        recordButton.widthAnchor.constraint(equalToConstant: 94).isActive = true
        recordButton.heightAnchor.constraint(equalToConstant: 94).isActive = true
        stackView.addArrangedSubview(recordButton)
        self.recordButton = recordButton

        updateButtonStates()
    }

    func updateButtonStates() {
        bluetoothButton.isHidden = ((try? Transcriber.bluetoothHFPInputs)?.count ?? 0) == 0
        bluetoothButton.isSelected = bluetoothButton.isHidden || AppSettings.audioInputPortUID != nil
    }

    @objc func bluetoothPressed() {
        if AppSettings.audioInputPortUID != nil {
            // toggle Bluetooth off
            AppSettings.audioInputPortUID = nil
        } else {
            // select Bluetooth input, provide prompt if multiple
            let inputPorts = try? Transcriber.bluetoothHFPInputs
            if let inputPorts {
                if inputPorts.count > 1 {
                    let alert = UIAlertController(title: "RecordButton.selectInputLabel".localized,
                                                  message: nil, preferredStyle: .actionSheet)
                    for inputPort in inputPorts {
                        alert.addAction(UIAlertAction(title: inputPort.portName, style: .default, handler: { [weak self] (_) in
                            AppSettings.audioInputPortUID = inputPort.uid
                            self?.bluetoothButton.isSelected = true
                        }))
                    }
                    alert.addAction(UIAlertAction(title: "Button.cancel".localized, style: .cancel, handler: nil))
                    if let vc = delegate?.recordButton?(self, willPresent: alert) {
                        vc.presentAnimated(alert)
                    }
                } else {
                    AppSettings.audioInputPortUID = inputPorts[0].uid
                }
            }
        }
        updateButtonStates()
    }

    // MARK: - UIControl

    override func addTarget(_ target: Any?, action: Selector, for controlEvents: UIControl.Event) {
        recordButton.addTarget(target, action: action, for: controlEvents)
    }

    override func removeTarget(_ target: Any?, action: Selector?, for controlEvents: UIControl.Event) {
        recordButton.removeTarget(target, action: action, for: controlEvents)
    }
}
