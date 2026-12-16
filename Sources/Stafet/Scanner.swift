// Sources/Stafet/Scanner.swift stafet-ios
import SwiftUI
@preconcurrency import AVFoundation
import UIKit

struct ScannerView: UIViewControllerRepresentable {
	let result: (String) -> Void
	let failure: (String) -> Void

	func makeUIViewController(
		context: Context
	) -> ScannerController {
		ScannerController(
			result: result,
			failure: failure
		)
	}

	func updateUIViewController(
		_ controller: ScannerController,
		context: Context
	) {}

	static func dismantleUIViewController(
		_ controller: ScannerController,
		coordinator: ()
	) {
		controller.stop()
	}
}

final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
	let result: (String) -> Void
	let failure: (String) -> Void

	private let session = AVCaptureSession()
	private let queue = DispatchQueue(label: "stafet.camera")
	private var preview: AVCaptureVideoPreviewLayer?
	private var finished = false

	init(
		result: @escaping (String) -> Void,
		failure: @escaping (String) -> Void
	) {
		self.result = result
		self.failure = failure
		super.init(nibName: nil, bundle: nil)
	}

	required init?(coder: NSCoder) { nil }

	override func viewDidLoad() {
		super.viewDidLoad()
		view.backgroundColor = .black

		switch AVCaptureDevice.authorizationStatus(
			for: .video
		) {
			case .authorized: configure()
			case .notDetermined:
				AVCaptureDevice.requestAccess(
					for: .video
				) {
					[weak self] granted in
					DispatchQueue.main.async {
						if granted { self?.configure() }
						else {
							self?.report(
								"Нет доступа к камере. Разрешите его в настройках iOS."
							)
						}
					}
				}
			default: report(
				"Нет доступа к камере. Разрешите его в настройках iOS."
			)
		}
	}

	private func report(_ message: String) {
		guard !finished else { return }
		finished = true
		stop()
		failure(message)
	}

	private func configure() {
		guard !finished else { return }

		guard
			let camera = AVCaptureDevice.default(
				for: .video
			),
			let input = try? AVCaptureDeviceInput(
				device: camera
			)
		else {
			report("Камера недоступна")
			return
		}

		let output = AVCaptureMetadataOutput()
		session.beginConfiguration()

		guard
			session.canAddInput(input),
			session.canAddOutput(output)
		else {
			session.commitConfiguration()
			report("Не удалось открыть камеру")
			return
		}

		session.addInput(input)
		session.addOutput(output)
		session.commitConfiguration()

		guard
			output
				.availableMetadataObjectTypes
				.contains(.qr)
		else {
			report("QR-сканирование недоступно")
			return
		}
		
		output.setMetadataObjectsDelegate(
			self, queue: .main
		)
		output.metadataObjectTypes = [.qr]

		let p = AVCaptureVideoPreviewLayer(
			session: session
		)
		p.videoGravity = .resizeAspectFill
		p.frame = view.bounds
		view.layer.addSublayer(p)
		preview = p

		let s = session
		queue.async { s.startRunning() }
	}

	override func viewDidLayoutSubviews() {
		super.viewDidLayoutSubviews()
		preview?.frame = view.bounds
	}

	override func viewDidDisappear(
		_ animated: Bool
	) {
		super.viewDidDisappear(animated)
		finished = true
		stop()
	}

	func stop() {
		let s = session
		queue.async {
			if s.isRunning {
				s.stopRunning()
			}
		}
	}

	func metadataOutput(
		_ output: AVCaptureMetadataOutput,
		didOutput metadataObjects: [AVMetadataObject],
		from connection: AVCaptureConnection
	) {
		guard
			!finished,
			let value = metadataObjects
				.compactMap({
					($0 as? AVMetadataMachineReadableCodeObject)
						?.stringValue
				})
				.first
		else { return }

		finished = true
		stop()
		result(value)
	}
}
