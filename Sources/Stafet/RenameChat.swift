// Sources/Stafet/RenameChat.swift stafet-ios
import SwiftUI
import UIKit

@MainActor struct RenameChatView: View {
	@EnvironmentObject private var store: Store
	@Environment(\.dismiss) private var dismiss
	@FocusState private var focused: Bool
	@State private var name: String
	@State private var error = ""
	@State private var showError = false
	let id: String

	init(id: String, initialName: String) {
		self.id = id
		_name = State(initialValue: initialName)
	}

	private var valid: Bool {
		name.trimmingCharacters(
			in: .whitespacesAndNewlines
		).utf16.count <= 80
	}

	var body: some View {
		NavigationStack {
			Form {
				Section {
					TextField(
						"Имя собеседника",
						text: $name
					)
						.textContentType(.nickname)
						.focused($focused)
						.submitLabel(.done)
						.onSubmit { if valid { save() } }
				} footer: {
					Text(
						valid
							? "Имя хранится только на вашем устройстве. Если оставить поле пустым, будет использовано «Собеседник»."
							: "Имя должно быть не длиннее 80 символов."
					)
						.foregroundStyle(
							valid
								? Color.secondary
								: Color.red
						)
				}
			}
				.navigationTitle("Имя собеседника")
				.navigationBarTitleDisplayMode(.inline)
				.toolbar {
					ToolbarItem(
						placement: .cancellationAction
					) {
						Button(
							"Назад",
							systemImage: "chevron.left"
						) {
							dismiss()
						}
							.labelStyle(.iconOnly)
					}
					ToolbarItem(
						placement: .confirmationAction
					) {
						Button(role: .confirm, action: save)
							.tint(Color(uiColor: .systemBlue))
							.accessibilityLabel("Готово")
							.disabled(!valid)
					}
				}
				.alert(
					"Не удалось изменить имя",
					isPresented: $showError
				) {
					Button("OK", role: .cancel) {}
				} message: {
					Text(error)
				}
				.task { focused = true }
		}
	}

	private func save() {
		do {
			try store.rename(id, name: name)
			dismiss()
		} catch {
			self.error = error.localizedDescription
			showError = true
		}
	}
}
