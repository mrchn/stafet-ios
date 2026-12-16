// Sources/Stafet/Olm.swift stafet-ios
import Foundation
import CStafet

struct OlmResult: Decodable {
	var account: String?
	var session: String?
	var identity: String?
	var oneTime: String?
	var id: String?
	var bytes: [UInt8]?

	func checked<T>(_ value: T?) throws -> T {
		guard let value else {
			throw StafetError("Invalid Olm result")
		}
		return value
	}
}

enum Olm {
	private struct Response: Decodable {
		var value: OlmResult?
		var error: String?
	}

	static func call(
		_ op: String,
		_ args: [String: Any] = [:]
	) throws -> OlmResult {
		var args = args
		args["op"] = op
		let data = try JSONSerialization.data(
			withJSONObject: args
		)
		guard
			let text = String(
				data: data, encoding: .utf8
			),
			let ptr = text.withCString({
				stafet_crypto_call($0)
			})
		else {
			throw StafetError("Olm bridge failed")
		}
		defer { stafet_crypto_free(ptr) }
		let result = try JSONDecoder().decode(
			Response.self,
			from: Data(String(cString: ptr).utf8)
		)
		guard let value = result.value else {
			throw StafetError(result.error ?? "Olm failed")
		}
		return value
	}

	static func new() throws -> OlmResult {
		try call("new")
	}

	static func outbound(
		_ account: String,
		_ peer: Invitation
	) throws -> OlmResult {
		try call(
			"outbound",
			[
				"account": account,
				"identity": peer.identity,
				"oneTime": peer.oneTime
			]
		)
	}

	static func inbound(
		_ account: String,
		_ bytes: Data
	) throws -> OlmResult {
		try call(
			"inbound",
			[
				"account": account,
				"bytes": Array(bytes)
			]
		)
	}

	static func encrypt(
		_ session: String,
		_ bytes: Data
	) throws -> OlmResult {
		try call(
			"encrypt",
			[
				"session": session,
				"bytes": Array(bytes)
			]
		)
	}

	static func decrypt(
		_ session: String,
		_ bytes: Data
	) throws -> OlmResult {
		try call(
			"decrypt",
			[
				"session": session,
				"bytes": Array(bytes)
			]
		)
	}
}
