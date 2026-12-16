// Sources/Stafet/Relay.swift stafet-ios
import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct RelayError: LocalizedError {
	let status: Int
	var errorDescription: String? {
		"Relay HTTP \(status)"
	}
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
	func urlSession(
		_ session: URLSession,
		task: URLSessionTask,
		willPerformHTTPRedirection response: HTTPURLResponse,
		newRequest request: URLRequest,
		completionHandler: @escaping (URLRequest?) -> Void
	) {
		completionHandler(nil)
	}
}

struct Relay {
	let address: String

	private static let session: URLSession = {
		let c = URLSessionConfiguration.ephemeral
		c.timeoutIntervalForRequest = 40
		c.timeoutIntervalForResource = 45
		c.httpShouldSetCookies = false
		c.httpCookieStorage = nil
		c.urlCredentialStorage = nil
		c.urlCache = nil
		c.requestCachePolicy = .reloadIgnoringLocalCacheData
		return URLSession(
			configuration: c,
			delegate: NoRedirect(),
			delegateQueue: nil
		)
	}()

	private func request(
		_ path: String,
		_ method: String = "GET",
		token: String? = nil,
		body: Data? = nil
	) async throws -> Data {
		let a = try origin(address)

		guard let url = URL(string: a + path)
		else { throw StafetError("Invalid relay URL") }

		var r = URLRequest(url: url)
		r.httpMethod = method
		r.httpBody = body

		if let token {
			r.setValue(
				"Bearer " + token,
				forHTTPHeaderField: "Authorization"
			)
		}
		if body != nil {
			r.setValue(
				"application/json",
				forHTTPHeaderField: "Content-Type"
			)
		}

		let (data, response) = try await Self.session.data(for: r)

		guard let h = response as? HTTPURLResponse
		else { throw StafetError("Invalid HTTP response") }

		guard (200...299).contains(h.statusCode)
		else { throw RelayError(status: h.statusCode) }

		try require(
			data.count <= 1_100_000,
			"Oversized relay response"
		)
		return data
	}

	private struct Info: Decodable {
		let version: Int
		let inviteProtocol: Int?
		let draftTTLSeconds: Int?
	}

	func create() async throws -> Mailbox {
		let info = try JSONDecoder().decode(
			Info.self,
			from: try await request("/v1/info")
		)
		try require(
			info.version == 1 &&
				info.inviteProtocol == 1 &&
				(info.draftTTLSeconds ?? 0) > 0,
			"Обновите relay: нет поддержки QR"
		)
		let m = try JSONDecoder().decode(
			Mailbox.self,
			from: try await request(
				"/v1/mailboxes?draft=1",
				"POST"
			)
		)
		try m.validate()
		return m
	}

	func activate(_ m: Mailbox) async throws {
		try m.validate()
		_ = try await request(
			"/v1/mailboxes/\(m.id)/activate",
			"POST",
			token: m.readToken,
			body: Data(
				"{\"writeToken\":\(jsonQuote(m.writeToken))}"
					.utf8
			)
		)
	}

	func delete(_ m: Mailbox) async throws {
		try m.validate()
		do {
			_ = try await request(
				"/v1/mailboxes/\(m.id)",
				"DELETE",
				token: m.readToken
			)
		} catch let e as RelayError where e.status == 404 {}
	}

	func send(
		_ p: Packet,
		to peer: Invitation
	) async throws {
		try peer.validate()
		_ = try await request(
			"/v1/mailboxes/\(peer.id)/send",
			"POST",
			token: peer.writeToken,
			body: try p.encode()
		)
	}

	func poll(_ m: Mailbox) async throws -> [Packet] {
		try m.validate()
		let data = try await request(
			"/v1/mailboxes/\(m.id)/poll",
			token: m.readToken
		)

		guard
			let objects = try JSONSerialization.jsonObject(
				with: data
			) as? [[String: Any]],
			objects.count <= 32,
			objects.allSatisfy({
				Set($0.keys) == Set(["v", "id", "body"])
			})
		else {
			throw StafetError("Некорректная очередь relay")
		}

		let list = try JSONDecoder().decode(
			[Packet].self,
			from: data
		)
		for p in list { try p.validate() }
		return list
	}

	func ack(
		_ m: Mailbox,
		_ ids: [String]
	) async throws {
		try m.validate()
		try require(
			ids.count <= 32 &&
			ids.allSatisfy { validID($0) }
		)
		_ = try await request(
			"/v1/mailboxes/\(m.id)/ack",
			"POST",
			token: m.readToken,
			body: try JSONEncoder().encode(ids)
		)
	}
}
