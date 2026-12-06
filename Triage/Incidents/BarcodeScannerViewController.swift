//
//  CameraViewController.swift
//  Triage
//
//  Created by Francis Li on 11/2/19.
//  Copyright © 2019 Francis Li. All rights reserved.
//

import AVFoundation
import MLKitBarcodeScanning
import MLKitVision
import PRKit
import UIKit

class CameraPreviewView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        if let sublayers = layer.sublayers {
            for layer in sublayers {
                layer.frame = bounds
            }
        }
    }
}

/// Common base class for view controllers that present a header, a label, and a live camera
/// preview wired up to an MLKit barcode scanner. Subclasses customize the label text, the left
/// bar button title, the barcode formats to scan for, and what happens when a barcode is found,
/// and may add additional content below the camera preview.
class BarcodeScannerViewController: BaseViewController, AVCaptureVideoDataOutputSampleBufferDelegate {
    weak var commandHeader: CommandHeader!
    weak var cameraLabel: UILabel!
    weak var cameraView: UIView!
    var cameraViewConstraints: [NSLayoutConstraint] = []

    var captureSession = AVCaptureSession()
    var videoPreviewLayer: AVCaptureVideoPreviewLayer?

    var barcodeScanner: BarcodeScanner!

    var incident: Incident?

    /// Localized title for the header's left (dismiss) bar button item. Defaults to "Button.done";
    /// subclasses may override to customize.
    var leftBarButtonTitle: String {
        return "Button.done".localized
    }

    /// Localized label text displayed above the camera preview. Subclasses must override.
    var cameraLabelText: String {
        return ""
    }

    /// Barcode formats the scanner should detect. Subclasses must override.
    var barcodeFormats: BarcodeFormat {
        return []
    }

    override init() {
        super.init()
        isModalInPresentation = true
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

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

        commandHeader.leftBarButtonItem = UIBarButtonItem(title: leftBarButtonTitle, style: .done,
                                                          target: self, action: #selector(dismissAnimated))

        let cameraLabel = UILabel()
        cameraLabel.translatesAutoresizingMaskIntoConstraints = false
        cameraLabel.text = cameraLabelText
        cameraLabel.textColor = .text
        cameraLabel.font = .h4SemiBold
        contentView.addSubview(cameraLabel)
        NSLayoutConstraint.activate([
            cameraLabel.topAnchor.constraint(equalTo: contentView.topAnchor),
            cameraLabel.centerXAnchor.constraint(equalTo: contentView.centerXAnchor)
        ])
        self.cameraLabel = cameraLabel

        let cameraView = CameraPreviewView()
        cameraView.translatesAutoresizingMaskIntoConstraints = false
        cameraView.backgroundColor = .black
        contentView.addSubview(cameraView)
        NSLayoutConstraint.activate([
            cameraView.topAnchor.constraint(equalTo: cameraLabel.bottomAnchor, constant: 7),
            cameraView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            cameraView.heightAnchor.constraint(equalTo: cameraView.widthAnchor, multiplier: 1.0)
        ])
        self.cameraView = cameraView

        configureAdditionalContent()

        updateLayout()

        setupCamera()
    }

    /// Called after the header, label, and camera preview have been added to the view hierarchy,
    /// and before the initial call to `updateLayout()`/`setupCamera()`. Subclasses may override to
    /// add additional content below the camera preview. Default implementation does nothing.
    func configureAdditionalContent() {
    }

    override func willTransition(to newCollection: UITraitCollection, with coordinator: any UIViewControllerTransitionCoordinator) {
        updateLayout(newCollection)
    }

    func updateLayout(_ traitCollection: UITraitCollection? = nil) {
        let traitCollection = traitCollection ?? self.traitCollection
        NSLayoutConstraint.deactivate(cameraViewConstraints)
        cameraViewConstraints.removeAll()
        if traitCollection.horizontalSizeClass == .regular {
            cameraViewConstraints.append(contentsOf: [
                cameraView.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.5)
            ])
        } else {
            cameraViewConstraints.append(contentsOf: [
                cameraView.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 1)
            ])
        }
        NSLayoutConstraint.activate(cameraViewConstraints)
    }

    func start() {
        // re-enable camera
        if videoPreviewLayer != nil {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.captureSession.startRunning()
            }
            MotionHelper.instance.startDeviceMotionUpdates()
        }
    }

    func stop() {
        // disable camera, if running
        if videoPreviewLayer != nil {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.captureSession.stopRunning()
            }
            MotionHelper.instance.stopDeviceMotionUpdates()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        start()
    }

    override func didPresentAnimated() {
        super.didPresentAnimated()
        stop()
    }

    override func didDismissPresentation() {
        super.didDismissPresentation()
        start()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stop()
    }

    private func setupCamera() {
        // Get the back-facing camera for capturing videos
        var zoomFactor: CGFloat = 1.0
        var captureDevice: AVCaptureDevice!
        captureDevice = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back)
        if captureDevice == nil {
            captureDevice = AVCaptureDevice.default(.builtInDualWideCamera, for: .video, position: .back)
            if captureDevice != nil {
                zoomFactor = 2.0
            }
        }
        if captureDevice == nil {
            captureDevice = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back)
        }
        if captureDevice == nil {
            captureDevice = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
        }
        if captureDevice == nil {
            captureDevice = AVCaptureDevice.default(for: .video)
        }
        guard captureDevice != nil else {
            print("Failed to get the camera device")
            return
        }
        // Create a barcode scanner.
        let barcodeOptions = BarcodeScannerOptions(formats: barcodeFormats)
        barcodeScanner = BarcodeScanner.barcodeScanner(options: barcodeOptions)
        do {
            // Get an instance of the AVCaptureDeviceInput class using the previous device object.
            let input = try AVCaptureDeviceInput(device: captureDevice)
            // Set the input device on the capture session.
            captureSession.addInput(input)
            // Output video frames for MLKit analysis
            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [(kCVPixelBufferPixelFormatTypeKey as String): kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            let outputQueue = DispatchQueue(label: "net.peakresponse.Triage.VideoDataOutputQueue")
            output.setSampleBufferDelegate(self, queue: outputQueue)
            captureSession.addOutput(output)
            // Initialize the video preview layer and add it as a sublayer to the viewPreview view's layer.
            videoPreviewLayer = AVCaptureVideoPreviewLayer(session: captureSession)
            videoPreviewLayer?.videoGravity = AVLayerVideoGravity.resizeAspectFill
            cameraView.layer.addSublayer(videoPreviewLayer!)
            // Start video capture, ideally with ~2 megapixels of image data
            if captureSession.canSetSessionPreset(.hd1920x1080) {
                captureSession.sessionPreset = .hd1920x1080
            }
            if zoomFactor > 1.0 {
                do {
                    try captureDevice.lockForConfiguration()
                    captureDevice.videoZoomFactor = zoomFactor
                    captureDevice.unlockForConfiguration()
                } catch {
                    // no-op
                    print("Unable to set zoom factor", zoomFactor)
                }
            }
            start()
        } catch {
            print(error)
        }
    }

    func currentUIOrientation() -> UIInterfaceOrientation {
        guard Thread.isMainThread else {
            var currentOrientation: UIInterfaceOrientation = .portrait
            DispatchQueue.main.sync {
                currentOrientation = UIApplication.interfaceOrientation()
            }
            return currentOrientation
        }
        return UIApplication.interfaceOrientation()
    }

    func imageOrientation(fromDevicePosition devicePosition: AVCaptureDevice.Position = .back) -> UIImage.Orientation {
        var deviceOrientation = UIDevice.current.orientation
        if deviceOrientation == .faceDown || deviceOrientation == .faceUp || deviceOrientation == .unknown {
            deviceOrientation = UIDeviceOrientation(rawValue: currentUIOrientation().rawValue) ?? .portrait
        }
        switch deviceOrientation {
        case .portrait:
          return devicePosition == .front ? .leftMirrored : .right
        case .landscapeLeft:
          return devicePosition == .front ? .downMirrored : .up
        case .portraitUpsideDown:
          return devicePosition == .front ? .rightMirrored : .left
        case .landscapeRight:
          return devicePosition == .front ? .upMirrored : .down
        case .faceDown, .faceUp, .unknown:
          return .up
        @unknown default:
          fatalError()
        }
    }

    // MARK: - AVCaptureVideoDataOutputSampleBufferDelegate

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let inputImage = MLImage(sampleBuffer: sampleBuffer) else {
          print("Failed to create MLImage from sample buffer.")
          return
        }
        let orientation = imageOrientation(fromDevicePosition: .back)
        inputImage.orientation = orientation

        do {
            let barcodes = try barcodeScanner.results(in: inputImage)
            handleScannedBarcodes(barcodes)
        } catch let error {
            print("Failed to scan barcodes with error: \(error.localizedDescription).")
        }
    }

    /// Called on the video output queue with the barcodes (if any) detected in a video frame.
    /// Subclasses must override to handle scan results.
    func handleScannedBarcodes(_ barcodes: [Barcode]) {
    }
}
