// Sources/Stafet/App.swift stafet-ios
import SwiftUI
import UIKit

@main @MainActor struct StafetApp: App {
	@StateObject private var store = Store()
	@Environment(\.scenePhase) private var phase

	var body: some Scene {
		WindowGroup {
			RootView()
				.background {
					Color(uiColor: .systemBackground)
						.ignoresSafeArea()
				}
				.environmentObject(store)
				.task {
					store.boot()
					if phase == .active { store.resume() }
				}
				.onChange(of: phase) { _, value in
					if value == .active { store.resume() }
					else { store.pause() }
				}
		}
	}
}

@MainActor struct RootView: View {
	@EnvironmentObject private var store: Store
	@State private var path: [String] = []
	@State private var modal: Modal?
	@State private var pendingLink: String?
	@State private var linkError = ""
	@State private var showLinkError = false

	private enum Modal: Identifiable {
		case settings
		case newChat(String)
		var id: String {
			switch self {
			case .settings: "settings"
			case .newChat: "newChat"
			}
		}
	}

	var body: some View {
		NavigationStack(path: $path) {
			Group {
				if let fatal = store.fatal {
					ContentUnavailableView(
						"Не удалось открыть Stafet",
						systemImage: "lock.trianglebadge.exclamationmark",
						description: Text(fatal)
					)
				} else if !store.loaded {
					ProgressView("Загрузка…")
				} else if !store.state.settings.configured {
					SettingsView(
						initial: store.state.settings,
						first: true
					) { presentPendingLink() }
				} else {
					ChatsView { modal = .newChat("") }
				}
			}
				.frame(
					maxWidth: .infinity,
					maxHeight: .infinity
				)
				.navigationTitle(
					store.loaded && !store.state.settings.configured ? "Настройки" : "Чаты"
				)
				.toolbar {
					if store.loaded && store.state.settings.configured && store.fatal == nil {
						ToolbarItem(placement: .topBarLeading) {
							Button(
								"Настройки",
								systemImage: "gearshape"
							) { modal = .settings }
						}
						ToolbarItem(placement: .topBarTrailing) {
							Button(
								"Новый чат",
								systemImage: "square.and.pencil"
							) { modal = .newChat("") }
						}
					}
				}
				.navigationDestination(for: String.self) { id in
					ChatView(id: id) {
						if !path.isEmpty { path.removeLast() }
					}
				}
		}
			.sheet(
				item: $modal, onDismiss: presentPendingLink
			) { destination in
				NavigationStack {
					switch destination {
						case .settings:
							SettingsView(
								initial: store.state.settings,
								first: false
							) { modal = nil }
						case .newChat(let link):
							NewChatView(
								settings: store.state.settings,
								initialLink: link
							) { id in
								modal = nil
								path = [id]
							}
					}
				}
			}
			.onOpenURL { url in
				do {
					_ = try Invitation.fromLink(
						url.absoluteString
					)
					pendingLink = url.absoluteString
					presentPendingLink()
				} catch {
					linkError = error.localizedDescription
					showLinkError = true
				}
			}
			.onChange(of: store.loaded) {
				_, _ in presentPendingLink()
			}
			.alert(
				"Не удалось открыть приглашение",
				isPresented: $showLinkError
			) {
				Button("OK", role: .cancel) {}
			} message: { Text(linkError) }
	}

	private func presentPendingLink() {
		guard store.loaded, store.fatal == nil, store.state.settings.configured,
			modal == nil, let link = pendingLink else { return }
		pendingLink = nil
		modal = .newChat(link)
	}
}

@MainActor struct ChatsView: View {
	@EnvironmentObject private var store: Store
	var newChat: () -> Void
	@State private var query = ""
	@State private var deletion: Chat?
	@State private var renaming: Chat?
	@State private var error = ""
	@State private var showError = false

	private var chats: [Chat] {
		let sorted = store.state.chats.sorted {
			let a = $0.messages.last?.createdAt ?? 0
			let b = $1.messages.last?.createdAt ?? 0
			return a == b ? $0.id < $1.id : a > b
		}
		let q = query.trimmingCharacters(
			in: .whitespacesAndNewlines
		)
		guard !q.isEmpty else { return sorted }
		return sorted.filter {
			$0.title.localizedCaseInsensitiveContains(q)
		}
	}

	var body: some View {
		List {
			ForEach(chats) { chat in
				NavigationLink(value: chat.id) {
					ChatRow(
						chat: chat,
						status: store.label(chat)
					)
				}
					.swipeActions(
						edge: .trailing,
						allowsFullSwipe: false
					) {
						Button(
							"Удалить",
							systemImage: "trash",
							role: .destructive
						) {
							deletion = chat
						}
						Button(
							"Переименовать",
							systemImage: "pencil"
						) {
							renaming = chat
						}
							.tint(.blue)
					}
						.contextMenu {
							Button(
								"Переименовать",
								systemImage: "pencil"
							) {
								renaming = chat
							}
							Button(
								"Удалить",
								systemImage: "trash",
								role: .destructive
							) {
								deletion = chat
							}
						}
			}
		}
			.listStyle(.plain)
			.searchable(
				text: $query,
				prompt: "Поиск чатов"
			)
			.overlay {
				if store.state.chats.isEmpty {
					ContentUnavailableView {
						Label(
							"Нет диалогов",
							systemImage: "bubble.left.and.bubble.right"
						)
					} description: {
						Text(
							"Создайте приглашение, чтобы начать защищённую переписку."
						)
					} actions: {
						Button(
							"Новый чат",
							systemImage: "square.and.pencil",
							action: newChat
						)
							.buttonStyle(.glassProminent)
					}
				} else if chats.isEmpty {
					ContentUnavailableView.search(text: query)
				}
			}
				.sheet(item: $renaming) { chat in
					RenameChatView(
						id: chat.id,
						initialName: chat.title
					)
				}
				.alert(
					"Удалить диалог?",
					isPresented: Binding(get: { deletion != nil },
					set: { if !$0 { deletion = nil } }),
					presenting: deletion
				) { chat in
					Button(
						"Удалить",
						role: .destructive
					) {
						do {
							try store.remove(chat.id)
						}
						catch {
							self.error = error.localizedDescription
							showError = true
						}
						deletion = nil
					}
					Button(
						"Отмена",
						role: .cancel
					) {
						deletion = nil
					}
				} message: { chat in
					Text(
						"Переписка с «\(chat.title)» и локальная сессия будут удалены."
					)
				}
					.alert(
						"Не удалось удалить диалог",
						isPresented: $showError
					) {
						Button("OK", role: .cancel) {}
					} message: { Text(error) }
	}
}

struct ChatRow: View {
	let chat: Chat
	let status: String
	var body: some View {
		HStack(spacing: 12) {
			Image(systemName: "person.crop.circle.fill")
				.font(.system(size: 48))
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			VStack(alignment: .leading, spacing: 4) {
				HStack {
					Text(chat.title).font(.headline).lineLimit(1)
					Spacer(minLength: 4)
					if let last = chat.messages.last {
						Text(
							Date(
								timeIntervalSince1970: Double(last.createdAt) / 1000
							), style: .time
						)
							.font(.caption)
							.foregroundStyle(.secondary)
					}
				}
				HStack(spacing: 4) {
					if chat.messages.last?.outgoing == true {
						Image(systemName: "arrow.up.right")
							.font(.caption)
					}
					Text(chat.messages.last?.text ?? status)
						.lineLimit(2)
				}
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
		}
			.padding(.vertical, 6)
			.contentShape(Rectangle())
	}
}

@MainActor struct SettingsView: View {
	@EnvironmentObject private var store: Store
	@State var initial: Settings
	let first: Bool
	var done: () -> Void
	@State private var error = ""
	@State private var showError = false
	@State private var confirmation = false

	var body: some View {
		Form {

			Section {
				Picker(
					"Автоудаление истории",
					selection: $initial.retentionDays
				) {
					Text("1 день").tag(1)
					Text("3 дня").tag(3)
					Text("7 дней").tag(7)
					Text("30 дней").tag(30)
					Text("Никогда").tag(0)
				}
					.pickerStyle(.inline)
					.labelsHidden()
			} header: {
				Text("Автоудаление истории")
			} footer: {
				Text("Сообщения автоматически удаляются с этого устройства по истечении выбранного срока.")
			}

			Section {
				LabeledContent("Хост") {
					TextField(
						"Не указан",
						text: $initial.host
					)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
						.multilineTextAlignment(.trailing)
				}
				LabeledContent("Порт") {
					TextField("443", text: $initial.port)
						.keyboardType(.numberPad)
						.multilineTextAlignment(.trailing)
				}
			} header: {
				Text("Relay по умолчанию")
			} footer: {
				Text("Этот адрес используется при создании новых диалогов. Можно оставить его пустым и указать при подключении.")
			}

			Section {
				TextField(
					"https://…", text: $initial.web
				)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
			} header: {
				Text("Адрес веб-клиента")
			} footer: {
				Text("Необязательно. Укажите точный адрес stafet-web, включая путь, чтобы QR-приглашения открывались и в браузере.")
			}
		}
			.navigationTitle("Настройки")
			.navigationBarTitleDisplayMode(
				first ? .large : .inline
			)
			.toolbar {
				if !first {
					ToolbarItem(
						placement: .cancellationAction
					) {
						Button(
							"Назад",
							systemImage: "chevron.left",
							action: done
						)
							.labelStyle(.iconOnly)
					}
				}
				ToolbarItem(
					placement: .confirmationAction
				) {
					Button(
						role: .confirm,
						action: requestSave
					)
						.tint(Color(uiColor: .systemBlue))
						.accessibilityLabel(
							first ? "Продолжить" : "Готово"
						)
				}
			}
			.alert(
				initial.retentionDays == 0
					? "Отключить автоудаление?"
					: "Удалить старые сообщения?",
				isPresented: $confirmation
			) {
				Button("Отмена", role: .cancel) {}
				Button(
					"Продолжить",
					role: initial.retentionDays == 0
						? nil
						: .destructive
				) { save() }
			} message: {
				Text(
					initial.retentionDays == 0
						? "История больше не будет удаляться автоматически."
						: "Сообщения старше выбранного срока будут удалены с этого устройства."
				)
			}
			.alert(
				"Не удалось сохранить настройки",
				isPresented: $showError
			) {
				Button("OK", role: .cancel) {}
			} message: { Text(error) }
	}

	private func requestSave() {
		let old = store.state.settings.retentionDays
		if initial.retentionDays != old && (initial.retentionDays == 0 || old == 0 || initial.retentionDays < old) {
			confirmation = true
		} else { save() }
	}

	private func save() {
		do {
			initial.host = initial.host.trimmingCharacters(
				in: .whitespacesAndNewlines
			)
			initial.port = initial.port.trimmingCharacters(
				in: .whitespacesAndNewlines
			)
			initial.web = initial.web.trimmingCharacters(
				in: .whitespacesAndNewlines
			)
			initial.configured = true
			try store.saveSettings(
				initial
			)
			done()
		} catch {
			self.error = error.localizedDescription
			showError = true
		}
	}
}
