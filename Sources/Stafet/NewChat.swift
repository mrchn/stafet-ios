// Sources/Stafet/NewChat.swift stafet-ios
import SwiftUI
import UIKit
import CoreImage.CIFilterBuiltins

@MainActor struct NewChatView: View {
	@EnvironmentObject var store: Store
	@Environment(\.dismiss) private var dismiss
	@Environment(\.scenePhase) private var phase
	let settings: Settings
	let initialLink: String
	var finish: (String) -> Void
	@State private var host = ""
	@State private var port = "443"
	@State private var name = ""
	@State private var input = ""
	@State private var status = ""
	@State private var draft: Draft?
	@State private var proposal: Proposal?
	@State private var incoming: Invitation?
	@State private var work: Task<Void, Never>?
	@State private var scanning = false
	@State private var busy = false
	@State private var expanded = false
	@State private var initialized = false
	@State private var error = ""
	@State private var showError = false

	var body: some View {
		Form {
			relaySection
			if let p = proposal {
				proposalSection(p)
			} else if let peer = incoming {
				incomingSection(peer)
			} else {
				invitationSection
				scannerSection
			}
			if !status.isEmpty {
				Section {
					Text(status)
						.font(.footnote)
						.foregroundStyle(.secondary)
				}
			}
		}
			.navigationTitle("Новый чат")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				ToolbarItem(
					placement: .cancellationAction
				) {
					Button(
						"Закрыть",
						systemImage: "xmark"
					) {
						dismiss()
					}
				}
			}
			.interactiveDismissDisabled(busy)
			.fullScreenCover(
				isPresented: $scanning,
				onDismiss: resumeListening
			) {
				QRScannerScreen { value in
					scanning = false
					read(value)
				} failure: { reason in
					scanning = false
					show(reason)
				}
			}
			.alert(
				"Не удалось выполнить действие",
				isPresented: $showError
			) {
				Button("OK", role: .cancel) {}
			} message: { Text(error) }
			.task {
				guard !initialized else { return }
				initialized = true
				host = settings.host
				port = settings.port
				expanded = host.isEmpty
				if !initialLink.isEmpty { read(initialLink) }
				else if !host.isEmpty { generate() }
			}
			.onDisappear { if !scanning { clear() } }
			.onChange(of: phase) { _, value in
				if value == .active { resumeListening() }
				else if value == .background {
					work?.cancel()
					if scanning { scanning = false }
					if busy {
						busy = false
						status = "Подключение прервано. Повторите попытку."
					}
				}
			}
	}

	private var relaySection: some View {
		Section {
			DisclosureGroup(
				"Relay",
				isExpanded: $expanded
			) {
				LabeledContent("Хост") {
					TextField(
						"Не указан",
						text: $host
					)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.multilineTextAlignment(.trailing)
				}
					.disabled(
						busy ||
						draft != nil ||
						incoming != nil
					)
				LabeledContent("Порт") {
					TextField("443", text: $port)
						.keyboardType(.numberPad)
						.multilineTextAlignment(.trailing)
				}
					.disabled(
						busy ||
						draft != nil ||
						incoming != nil
					)
				if draft != nil {
					Button(
						"Изменить relay",
						systemImage: "pencil"
					) {
						clear(); expanded = true
					}
						.disabled(busy)
				}
			}
		} header: { EmptyView() } footer: {
			if !expanded && !host.isEmpty {
				Text("\(host):\(port)")
			}
		}
	}

	private func proposalSection(_ p: Proposal) -> some View {
		Section {
			LabeledContent(
				"Relay собеседника",
				value: p.peer.origin
			)
			Text(p.code)
				.font(
					.system(
						.footnote,
						design: .monospaced
					)
				)
				.textSelection(.enabled)
			Button(
				"Принять",
				systemImage: "checkmark"
			) {
				accept(p)
			}
				.disabled(busy)
			Button(
				"Отклонить",
				systemImage: "xmark",
				role: .destructive
			) {
				reject(p)
			}
				.disabled(busy)
		} header: {
			Text("Запрос на подключение")
		} footer: {
			Text("Сравните код с собеседником по доверенному каналу, прежде чем принять запрос.")
		}
	}

	private func incomingSection(
		_ peer: Invitation
	) -> some View {
		Section {
			LabeledContent(
				"Relay собеседника",
				value: peer.origin
			)
			if busy { ProgressView("Подключение") }
			Button(
				"Подключиться",
				systemImage: "checkmark"
			) {
				connect(peer)
			}
				.disabled(busy)
			Button("Отмена", role: .cancel) {
				incoming = nil
				resumeListening()
			}
				.disabled(busy)
		} header: {
			Text("Входящее приглашение")
		} footer: {
			Text("Проверьте адрес relay. При подключении через другой relay ему станет известен ваш IP.")
		}
	}

	private var invitationSection: some View {
		Section {
			if let d = draft {
				invitationActions(
					d.invitation.link(web: settings.web)
				)
			} else if busy {
				ProgressView("Создаём приглашение…")
					.frame(
						maxWidth: .infinity,
						alignment: .center
					)
			} else {
				Button(
					"Создать приглашение",
					systemImage: "qrcode"
				) {
					generate()
				}
					.disabled(
						host.trimmingCharacters(
							in: .whitespacesAndNewlines
						).isEmpty
					)
			}
		} header: {
			Text("Ваше приглашение")
		} footer: {
			Text("Одноразовое приглашение действует 10 минут. Покажите QR собеседнику или отправьте ссылку лично.")
		}
	}

	@ViewBuilder private func invitationActions(_ link: String) -> some View {
		QRView(value: link)
			.frame(maxWidth: 250)
			.frame(maxWidth: .infinity)
			.padding(.vertical, 16)
			.accessibilityLabel("QR-приглашение")
		Button("Копировать ссылку", systemImage: "document.on.document") { copyLink(link) }
		ShareLink(item: link) { Label("Поделиться", systemImage: "square.and.arrow.up") }
		Button("Обновить приглашение", systemImage: "arrow.clockwise") { generate() }
			.disabled(busy)
	}

	private var scannerSection: some View {
		Section {
			Button("Сканировать QR", systemImage: "qrcode.viewfinder") {
				work?.cancel()
				scanning = true
			}.disabled(busy)
			TextField("Вставьте ссылку-приглашение", text: $input, axis: .vertical)
				.lineLimit(1...3).textInputAutocapitalization(.never).autocorrectionDisabled()
				.disabled(busy)
			Button("Открыть приглашение", systemImage: "link") { read(input) }
				.disabled(busy || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
		} header: { Text("Подключиться к собеседнику") }
	}

	private func copyLink(_ link: String) {
		let items: [[String: Any]] = [["public.utf8-plain-text": link]]
		let options: [UIPasteboard.OptionsKey: Any] = [.localOnly: true, .expirationDate: Date().addingTimeInterval(600)]
		UIPasteboard.general.setItems(items, options: options)
		status = "Скопировано. Ожидаем подключение…"
	}

	private func show(_ reason: String) { error = reason; status = reason; showError = true }

	private func resumeListening() {
		if phase == .active, !scanning, !busy, proposal == nil, incoming == nil, let d = draft { listen(d) }
	}

	private func clear() {
		work?.cancel(); work = nil
		if let d = draft { store.discard(d) }
		draft = nil; proposal = nil; busy = false
	}

	private func generate() {
		clear(); incoming = nil; status = "Создаём приглашение…"; busy = true
		work = Task {
			do {
				let d = try await store.createDraft(relayAddress(host, port))
				if Task.isCancelled { store.discard(d); return }
				draft = d; busy = false
				status = "Покажите QR собеседнику. Ожидаем подключение…"
				listen(d)
			} catch { if !Task.isCancelled { busy = false; show(error.localizedDescription) } }
		}
	}

	private func listen(_ d: Draft) {
		work?.cancel()
		work = Task {
			do {
				let p = try await store.waitProposal(d)
				if !Task.isCancelled && draft == d && incoming == nil { proposal = p }
			} catch {
				if !Task.isCancelled && draft == d {
					store.discard(d); draft = nil; show(error.localizedDescription)
				}
			}
		}
	}

	private func read(_ value: String) {
		do {
			let peer = try Invitation.fromLink(value.trimmingCharacters(in: .whitespacesAndNewlines))
			if peer.identity == draft?.invitation.identity { throw StafetError("Нельзя подключиться к своему QR") }
			work?.cancel(); proposal = nil; incoming = peer; status = ""
			if host.isEmpty, let u = URLComponents(string: peer.origin) {
				host = u.host ?? ""; port = String(u.port ?? 443)
			}
		} catch { show(error.localizedDescription); resumeListening() }
	}

	private func connect(_ peer: Invitation) {
		clear(); busy = true
		work = Task {
			var created: Draft?
			do {
				let d = try await store.createDraft(relayAddress(host, port)); created = d
				try Task.checkCancellation()
				let id = try store.join(d, peer, name: name)
				created = nil; busy = false; finish(id)
			} catch {
				if let d = created { store.discard(d) }
				if !Task.isCancelled { busy = false; show(error.localizedDescription) }
			}
		}
	}

	private func accept(_ p: Proposal) {
		guard let d = draft else { return }
		do {
			let id = try store.accept(d, p, name: name)
			draft = nil; proposal = nil; finish(id)
		} catch { show(error.localizedDescription) }
	}

	private func reject(_ p: Proposal) {
		guard let d = draft else { return }
		busy = true
		work = Task {
			do {
				try await store.reject(d, p)
				if !Task.isCancelled { proposal = nil; busy = false; listen(d) }
			} catch {
				if !Task.isCancelled { busy = false; show(error.localizedDescription) }
			}
		}
	}
}

struct QRView: View {
	let value: String
	var body: some View {
		if let image = image() {
			Image(uiImage: image)
				.interpolation(.none).resizable().scaledToFit()
				.padding(16).background(.white, in: RoundedRectangle(cornerRadius: 16))
		} else { Text("Не удалось создать QR").foregroundStyle(.red) }
	}
	private func image() -> UIImage? {
		let filter = CIFilter.qrCodeGenerator()
		filter.message = Data(value.utf8); filter.correctionLevel = "M"
		guard let output = filter.outputImage, let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
		return UIImage(cgImage: cg)
	}
}

private struct QRScannerScreen: View {
	@Environment(\.dismiss) private var dismiss
	let result: (String) -> Void
	let failure: (String) -> Void
	var body: some View {
		NavigationStack {
			ZStack {
				Color.black.ignoresSafeArea()
				ScannerView(result: result, failure: failure).ignoresSafeArea()
				VStack(spacing: 18) {
					Image(systemName: "viewfinder")
						.resizable().scaledToFit().frame(width: 235, height: 235)
						.fontWeight(.ultraLight)
						.foregroundStyle(.white.opacity(0.9))
					Text("Наведите камеру на QR-код Stafet")
						.font(.subheadline.weight(.medium))
						.padding(.horizontal, 16).padding(.vertical, 10)
						.glassEffect(.regular, in: .capsule)
				}
				.allowsHitTesting(false)
			}
			.navigationTitle("Сканировать QR")
			.navigationBarTitleDisplayMode(.inline)
			.toolbar { ToolbarItem(placement: .cancellationAction) { Button("Закрыть", systemImage: "xmark") { dismiss() } } }
		}
		.preferredColorScheme(.dark)
	}
}
