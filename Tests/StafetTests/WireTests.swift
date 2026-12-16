// Tests/StafetTests/WireTests.swift stafet-ios
import XCTest
@testable import Stafet

final class WireTests: XCTestCase {
	private let id = "AAAAAAAAAAAAAAAAAAAAAA"
	private let token = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

	func testCanonicalEvent() throws {
		let e = Event(
			type: "message",
			id: id,
			createdAt: 0,
			text: "Привет 🌍\u{FEFF}\n/\"\\"
		)
		let expected = "{\"v\":1,\"type\":\"message\",\"id\":\"\(id)\",\"createdAt\":0,\"text\":\"Привет 🌍\u{FEFF}\\n/\\\"\\\\\"}"

		XCTAssertEqual(
			try e.encode(), Data(expected.utf8)
		)
		XCTAssertEqual(
			try Event.decode(Data(expected.utf8)), e
		)
		XCTAssertThrowsError(
			try Event.decode(Data((" " + expected).utf8))
		)
		XCTAssertThrowsError(
			try Event.decode(
				Data(
					expected.replacingOccurrences(
						of: "\"v\":1",
						with: "\"v\":1,\"v\":1"
					).utf8
				)
			)
		)
		XCTAssertThrowsError(
			try Event(
				type: "message",
				id: id,
				createdAt: 0,
				text: String(repeating: "я", count: 1025)
			).encode()
		)
		XCTAssertNoThrow(
			try Event(
				type: "message",
				id: id,
				createdAt: 0,
				text: String(repeating: "я", count: 1024)
			).encode()
		)
		XCTAssertThrowsError(
			try Event(
				type: "message",
				id: id,
				createdAt: 0,
				text: "\u{FEFF}"
			).encode()
		)
	}

	func testPacketAndInvitation() throws {
		XCTAssertEqual(b64(Data([255, 254])), "__4")
		XCTAssertEqual(
			try unb64("__4", max: 2), Data([255, 254])
		)
		for bad in ["__4=", "__5", "/+4", "A", "__4\n"] {
			XCTAssertThrowsError(try unb64(bad, max: 16))
		}
		XCTAssertEqual(
			try Packet(id: id, body: "ASo").encode(),
			Data(
				"{\"v\":1,\"id\":\"\(id)\",\"body\":\"ASo\"}"
					.utf8
			)
		)
		let invitation = Invitation(
			origin: "https://relay.example:8443",
			id: id,
			writeToken: token,
			identity: token,
			oneTime: token
		)
		XCTAssertEqual(
			try Invitation.fromLink(
				invitation.link(
					web: "https://example.com/stafet/"
				)
			),
			invitation
		)
		XCTAssertEqual(
			try Invitation.fromLink(
				invitation.link(web: "")
			),
			invitation
		)
		XCTAssertThrowsError(
			try origin("http://relay.example")
		)
		XCTAssertThrowsError(
			try origin("https://relay.example/path")
		)
	}

	func testOlmRoundTrip() throws {
		let alice = try Olm.new()
		let bob = try Olm.new()

		let invitation = Invitation(
			origin: "https://relay.example",
			id: id,
			writeToken: token,
			identity: try bob.checked(bob.identity),
			oneTime: try bob.checked(bob.oneTime)
		)

		let outbound = try Olm.outbound(
			alice.checked(alice.account),
			invitation
		)

		let first = try Olm.encrypt(
			outbound.checked(outbound.session),
			Data("hello".utf8)
		)
		let inbound = try Olm.inbound(
			bob.checked(bob.account),
			Data(first.checked(first.bytes))
		)

		XCTAssertEqual(inbound.identity, alice.identity)
		XCTAssertEqual(inbound.id, outbound.id)
		XCTAssertEqual(inbound.bytes, Array("hello".utf8))

		let reply = try Olm.encrypt(
			inbound.checked(inbound.session),
			Data("reply".utf8)
		)
		let clear = try Olm.decrypt(
			first.checked(first.session),
			Data(reply.checked(reply.bytes))
		)

		XCTAssertEqual(clear.bytes, Array("reply".utf8))
	}
}
