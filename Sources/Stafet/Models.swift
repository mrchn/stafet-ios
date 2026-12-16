// Sources/Stafet/Models.swift stafet-ios
import Foundation

struct Settings: Codable, Equatable {
	var configured = false
	var retentionDays = 7
	var host = ""
	var port = "443"
	var web = ""

	func validate() throws {
		try require(
			[0,1,3,7,30].contains(retentionDays),
			"Некорректный срок"
		)
		if !host.isEmpty {
			_ = try relayAddress(host, port)
		} else {
			try require(
				Int(port).map {
					(1...65535).contains($0)
				} ?? false,
				"Некорректный порт"
			)
		}
		if !web.isEmpty {
			guard
				let u = URLComponents(string: web),
				u.scheme == "https",
				let h = u.host,
				!h.isEmpty,
				u.user == nil,
				u.password == nil,
				u.query == nil,
				u.fragment == nil
			else {
				throw StafetError(
					"Укажите HTTPS-адрес веб-клиента без query и fragment"
				)
			}
		}
	}
}

struct Message: Codable, Identifiable, Equatable {
	var id: String
	var text: String
	var createdAt: Int64
	var outgoing: Bool
	var status: String? = nil
}

struct Outgoing: Codable, Equatable {
	var packet: Packet
	var messageId: String? = nil
	var joinId: String? = nil
	var nextAttempt: Int64 = 0
	var queuedAt: Int64 = nowMS()
}

struct Seen: Codable, Equatable {
	var id: String
	var receipt: Packet?
}

struct Chat: Codable, Identifiable, Equatable {
	var id: String
	var title: String
	var origin: String
	var local: Mailbox
	var invitation: Invitation
	var peer: Invitation
	var role: String
	var account: String
	var session: String
	var messages: [Message] = []
	var outbox: [Outgoing] = []
	var seenPackets: [Seen] = []
	var seenEvents: Set<String> = []
	var pendingJoin: String? = nil
	var needsActivation = false
	var failure: String? = nil
	var sessionCode: String = ""
	var ready: Bool {
		pendingJoin == nil &&
		!needsActivation &&
		failure == nil
	}
	mutating func queue(
		_ p: Packet,
		messageId: String? = nil,
		joinId: String? = nil
	) {
		if !outbox.contains(
			where: { $0.packet.id == p.id }
		) {
			outbox.append(
				Outgoing(
					packet: p,
					messageId: messageId,
					joinId: joinId
				)
			)
		}
	}
	mutating func delivery(
		_ id: String,
		_ status: String
	) {
		if let i = messages.firstIndex(
			where: {
				$0.id == id &&
				$0.outgoing &&
				$0.status != "delivered"
			}
		) {
			messages[i].status = status
		}
	}
	mutating func prune(_ days: Int) {
		let now = nowMS()
		if days > 0 {
			messages.removeAll {
				$0.createdAt <= now - Int64(days) * 86_400_000
			}
		}
		let expired = outbox.filter {
			now - $0.queuedAt >= (
				$0.joinId == nil
					? 604_800_000
					: 600_000
			)
		}
		for item in expired {
			if let id = item.messageId {
				delivery(id, "expired")
			}
			if let j = item.joinId, j == pendingJoin {
				failure = "Срок приглашения истёк. Создайте новый чат."
			}
		}
		let ids = Set(expired.map(\.packet.id))
		outbox.removeAll { ids.contains($0.packet.id) }
	}
	mutating func encrypt(_ e: Event) throws -> Packet {
		let r = try Olm.encrypt(
			session,
			e.encode()
		)
		let p = Packet(
			id: randomID(),
			body: b64(
				Data(try r.checked(r.bytes))
			)
		)
		try p.validate()
		session = try r.checked(r.session)
		return p
	}
	mutating func receive(_ p: Packet) throws {
		if let previous = seenPackets
			.first(
				where: { $0.id == p.id }
			) {
				if let receipt = previous.receipt {
					queue(receipt)
				}
				return
			}
		let r = try Olm.decrypt(
			session,
			unb64(p.body, max: 24576)
		)
		let e = try Event.decode(
			Data(try r.checked(r.bytes))
		)
		session = try r.checked(r.session)
		var receipt: Packet?
		switch e.type {
			case "join-ack":
				try require(
					role == "initiator" &&
						pendingJoin != nil &&
						e.joinId == pendingJoin,
					"Неожиданное подтверждение подключения"
				)
				peer.writeToken = try r.checked(e.writeToken)
				outbox.removeAll {
					$0.joinId == pendingJoin
				}
				pendingJoin = nil
				needsActivation = true
			case "message":
				try require(
					pendingJoin == nil,
					"Сообщение до подтверждения подключения"
				)
				let response = try encrypt(
					Event(
						type: "receipt",
						id: randomID(),
						messageId: e.id
					)
				)
				receipt = response
				queue(response)
				if !seenEvents.contains(e.id) {
					messages.append(
						Message(
							id: e.id,
							text:
								try r.checked(e.text),
							createdAt:
								try r.checked(e.createdAt),
							outgoing: false
						)
					)
				}
			case "receipt":
				if !seenEvents.contains(e.id),
					let id = e.messageId,
					outbox.contains(
						where: { $0.messageId == id }
					) {
						outbox.removeAll {
							$0.messageId == id
						}
						delivery(id, "delivered")
					}
			default: throw StafetError(
				"Неожиданный запрос подключения"
			)
		}
		seenEvents.insert(e.id)
		seenPackets.append(
			Seen(id: p.id, receipt: receipt)
		)
	}
}

struct DeviceState: Codable {
	var version = 1
	var settings = Settings()
	var chats: [Chat] = []
}

struct Draft: Equatable {
	let id: String
	let origin: String
	let local: Mailbox
	let invitation: Invitation
	let account: String
}

struct Proposal: Equatable {
	let packet: Packet
	let peer: Invitation
	let joinId: String
	let account: String
	let session: String
	let code: String
}
