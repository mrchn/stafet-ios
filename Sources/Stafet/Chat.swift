// Sources/Stafet/Chat.swift stafet-ios
import SwiftUI
import UIKit

@MainActor struct ChatView: View {
	@EnvironmentObject private var store: Store
	let id: String
	var close: () -> Void
	@State private var text = ""
	@State private var error = ""
	@State private var confirm = false
	@State private var showCode = false
	@State private var showRename = false
	@State private var nearBottom = true
	@FocusState private var focused: Bool
	private var trimmed: String { trimJS(text) }

	var body: some View {
		Group {
			if let chat = store.chat(id) {
				conversation(chat)
					.navigationTitle(chat.title)
					.navigationBarTitleDisplayMode(.inline)
					.toolbar {
						ToolbarItem(
							placement: .topBarTrailing
						) {
							menu(chat)
						}
					}
					.sheet(isPresented: $showCode) {
						SessionDetails(
							chat: chat,
							status: store.label(chat)
						)
					}
					.sheet(isPresented: $showRename) {
						RenameChatView(
							id: chat.id,
							initialName: chat.title
						)
					}
			} else {
				ContentUnavailableView(
					"Диалог удалён",
					systemImage: "bubble.left"
				)
			}
		}
			.frame(
				maxWidth: .infinity,
				maxHeight: .infinity
			)
			.background {
				Color(uiColor: .systemBackground)
					.ignoresSafeArea()
			}
			.alert(
				"Удалить диалог?",
				isPresented: $confirm
			) {
				Button("Отмена", role: .cancel) {}
				Button("Удалить", role: .destructive) {
					do {
						try store.remove(id)
						close()
					}
					catch {
						self.error = error.localizedDescription
					}
				}
			} message: {
				Text("Переписка и локальная сессия будут удалены. Для новой связи нужно новое приглашение.")
			}
	}

	private func conversation(_ chat: Chat) -> some View {
		ScrollViewReader { proxy in
			ScrollView {
				LazyVStack(spacing: 8) {
					ForEach(chat.messages) { message in
						MessageBubble(message: message)
							.id(message.id)
					}
					Color.clear
						.frame(height: 1)
						.id("chat-bottom")
				}
					.padding(.horizontal, 12)
					.padding(.vertical, 8)
			}
				.defaultScrollAnchor(
					.bottom,
					for: .initialOffset
				)
				.defaultScrollAnchor(
					.bottom,
					for: .alignment
				)
				.scrollDismissesKeyboard(.interactively)
				.onScrollGeometryChange(for: Bool.self) {
					geometry in geometry.contentSize.height - geometry.visibleRect.maxY < 96
				} action: {
					_, value in nearBottom = value
				}
				.onChange(of: chat.messages.last?.id) { _, _ in
					if nearBottom || chat.messages.last?.outgoing == true {
						withAnimation(
							.easeOut(duration: 0.2)
						) {
							proxy.scrollTo(
								"chat-bottom",
								anchor: .bottom
							)
						}
					}
				}
				.onChange(of: focused) { _, value in
					if value && nearBottom {
						proxy.scrollTo(
							"chat-bottom",
							anchor: .bottom
						)
					}
				}
				.safeAreaBar(
					edge: .bottom,
					spacing: 0
				) {
					composer(chat)
				}
		}
	}

	private func composer(_ chat: Chat) -> some View {
		VStack(spacing: 6) {
			if !error.isEmpty {
				Text(error)
					.font(.footnote)
					.foregroundStyle(.red)
			}
			if trimmed.utf8.count > 2048 {
				Text("Сообщение слишком длинное · \(trimmed.utf8.count)/2048 байт")
					.font(.caption)
					.foregroundStyle(.red)
			}
			GlassEffectContainer(spacing: 8) {
				HStack(alignment: .bottom, spacing: 8) {
					TextField(
						"Сообщение",
						text: $text,
						axis: .vertical
					)
						.textFieldStyle(.plain)
						.lineLimit(1...5)
						.focused($focused)
						.padding(.horizontal, 16)
						.padding(.vertical, 8)
						.frame(minHeight: 44)
						.glassEffect(.regular, in: .capsule)
						.disabled(!chat.ready)
					let canSend = chat.ready && !trimmed.isEmpty && trimmed.utf8.count <= 2048
					Button(action: send) {
						Image(systemName: "arrow.up")
							.font(
								.system(
									size: 17,
									weight: .semibold
								)
							)
							.foregroundStyle(
								canSend
									? Color.white
									: Color.secondary
							)
							.frame(width: 44, height: 44)
							.contentShape(Circle())
							.glassEffect(
								.regular.tint(
									canSend
										? Color.accentColor
										: Color.clear
								).interactive(),
								in: .circle
							)
					}
						.buttonStyle(.plain)
						.disabled(!canSend)
						.accessibilityLabel(
							"Отправить сообщение"
						)
				}
			}
		}
			.padding(.horizontal, 12)
			.padding(.vertical, 8)
	}

	private func send() {
		do {
			try store.send(id, text: trimmed)
			text = ""; error = ""
		}
		catch {
			self.error = error.localizedDescription
		}
	}

	private func menu(_ chat: Chat) -> some View {
		Menu {
			Button(
				"Переименовать",
				systemImage: "pencil"
			) {
				showRename = true
			}
			Button(
				"Сведения о сессии",
				systemImage: "lock"
			) {
				showCode = true
			}
			if chat.failure != nil {
				Button(
					"Повторить подключение",
					systemImage: "arrow.clockwise"
				) {
					do {
						try store.retry(id)
						error = ""
					}
					catch {
						self.error = error.localizedDescription
					}
				}
			}
			Button(
				"Удалить диалог",
				systemImage: "trash",
				role: .destructive
			) {
				confirm = true
			}
		} label: {
			Image(systemName: "ellipsis")
		}
			.accessibilityLabel("Действия с диалогом")
	}
}

struct MessageBubble: View {
	let message: Message
	private var outgoing: Bool { message.outgoing }

	var body: some View {
		HStack(spacing: 0) {
			if outgoing { Spacer(minLength: 52) }
			VStack(
				alignment: outgoing ? .trailing : .leading,
				spacing: 4
			) {
				Text(message.text)
					.font(.body)
					.foregroundStyle(
						outgoing
							? Color.white
							: Color.primary
					)
					.textSelection(.enabled)
					.padding(.horizontal, 14)
					.padding(.vertical, 10)
					.background(
						outgoing
							? Color(uiColor: .systemBlue)
							: Color(
								uiColor: .secondarySystemBackground
							),
						in: UnevenRoundedRectangle(
							topLeadingRadius: 19,
							bottomLeadingRadius:
								outgoing ? 19 : 6,
							bottomTrailingRadius:
								outgoing ? 6 : 19,
							topTrailingRadius: 19
						)
					)
				HStack(spacing: 4) {
					Text(
						Date(
							timeIntervalSince1970: Double(
								message.createdAt
							) / 1000
						),
						style: .time
					)
					if outgoing { delivery }
				}
					.font(.caption2)
					.foregroundStyle(.secondary)
					.padding(.horizontal, 4)
			}
			if !outgoing { Spacer(minLength: 52) }
		}
			.frame(
				maxWidth: .infinity,
				alignment: outgoing ? .trailing : .leading
			)
			.contextMenu {
				Button(
					"Копировать",
					systemImage: "document.on.document"
				) {
					UIPasteboard.general.setItems(
						[[
							"public.utf8-plain-text":
								message.text
						]],
						options: [
							.localOnly: true,
							.expirationDate:
								Date().addingTimeInterval(600)
						]
					)
				}
			}
	}

	@ViewBuilder private var delivery: some View {
		switch message.status {

			case "pending":
				Image(systemName: "clock")
					.accessibilityLabel("В очереди")

			case "accepted":
				Image(systemName: "checkmark")
					.accessibilityLabel("Принято relay")

			case "delivered":
				Image(systemName: "checkmark.circle")
					.accessibilityLabel("Доставлено")

			case "expired":
				Image(systemName: "exclamationmark.circle")
					.foregroundStyle(.red)
					.accessibilityLabel("Срок доставки истёк")

			default: EmptyView()
		}
	}
}

private struct SessionDetails: View {
	@Environment(\.dismiss) private var dismiss
	let chat: Chat
	let status: String

	var body: some View {
		NavigationStack {
			Form {
				Section("Подключение") {
					LabeledContent(
						"Собеседник",
						value: chat.title
					)
					LabeledContent(
						"Статус",
						value: status
					)
					LabeledContent(
						"Ваш relay",
						value: chat.origin
					)
					LabeledContent(
						"Relay собеседника",
						value: chat.peer.origin
					)
				}
				Section {
					Text(chat.sessionCode)
						.font(
							.system(
								.footnote,
								design: .monospaced
							)
						).textSelection(.enabled)
				} header: {
					Text("Код сессии")
				} footer: {
					Text("Сравните этот код с собеседником по доверенному каналу, чтобы проверить подлинность сессии.")
				}
			}
				.navigationTitle("Сведения")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(placement: .confirmationAction) {
						Button(role: .confirm) {
							dismiss()
						}
							.tint(Color(uiColor: .systemBlue))
							.accessibilityLabel("Готово")
					}
				}
		}
	}
}