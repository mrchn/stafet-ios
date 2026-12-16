// Sources/Stafet/Vault.swift stafet-ios
import Foundation
import CryptoKit
import Security

final class Vault {
	private let file: URL
	private let service = "stafet.vault.v1"
	private let key: SymmetricKey

	init() throws {
		let manager = FileManager.default

		var dir = try manager.url(
			for: .applicationSupportDirectory,
			in: .userDomainMask,
			appropriateFor: nil,
			create: true
		).appendingPathComponent(
			"Stafet", isDirectory: true
		)

		try manager.createDirectory(
			at: dir,
			withIntermediateDirectories: true,
			attributes: [
				.protectionKey:
					FileProtectionType
						.completeUntilFirstUserAuthentication
			]
		)

		var values = URLResourceValues()
		values.isExcludedFromBackup = true

		try dir.setResourceValues(values)
		file = dir.appendingPathComponent("state.v1")

		let query: [String: Any] = [
			kSecClass as String: kSecClassGenericPassword,
			kSecAttrService as String: service,
			kSecAttrAccount as String: "device",
			kSecReturnData as String: true,
			kSecMatchLimit as String: kSecMatchLimitOne
		]

		var item: CFTypeRef?
		let status = SecItemCopyMatching(
			query as CFDictionary,
			&item
		)

		if status == errSecSuccess, let d = item as? Data, d.count == 32 {
			key = SymmetricKey(data: d)
		}
		else if status == errSecItemNotFound && !manager.fileExists(atPath: file.path) {
			let k = SymmetricKey(size: .bits256)
			let d = k.withUnsafeBytes { Data($0) }
			let add: [String: Any] = [
				kSecClass as String: kSecClassGenericPassword,
				kSecAttrService as String: service,
				kSecAttrAccount as String: "device",
				kSecAttrAccessible as String:
					kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
				kSecValueData as String: d
			]
			let result = SecItemAdd(
				add as CFDictionary, nil
			)
			try require(
				result == errSecSuccess,
				"Ошибка Keychain: \(result)"
			)
			key = k
		} else {
			throw StafetError(
				"Не удалось открыть ключ хранилища: \(status)"
			)
		}
	}

	func load() throws -> DeviceState {
		if !FileManager.default.fileExists(atPath: file.path) {
			return DeviceState()
		}
		let data = try Data(contentsOf: file)
		let clear = try AES.GCM.open(
			AES.GCM.SealedBox(combined: data),
			using: key
		)
		let state = try JSONDecoder().decode(
			DeviceState.self,
			from: clear
		)
		try require(
			state.version == 1,
			"Неизвестная версия хранилища"
		)
		try state.settings.validate()
		for c in state.chats {
			try c.local.validate()
			try c.invitation.validate()
			try c.peer.validate()
			try require(
				c.origin == c.invitation.origin &&
					c.local.id == c.invitation.id &&
					c.local.writeToken == c.invitation.writeToken &&
					validID(c.id),
				"Некорректное состояние сессии"
			)
		}
		return state
	}

	func save(_ state: DeviceState) throws {
		let data = try JSONEncoder().encode(state)
		let sealed = try AES.GCM.seal(data, using: key)

		guard let combined = sealed.combined
		else {
			throw StafetError("Ошибка шифрования хранилища")
		}

		try combined.write(
			to: file,
			options: [
				.atomic,
				.completeFileProtectionUntilFirstUserAuthentication
			]
		)
	}
}
