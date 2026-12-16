#!/usr/bin/env bash

set -euo pipefail
cd "$(dirname "$0")/.."

tmp="$(mktemp -d)"

trap 'rm -rf "$tmp"' EXIT

cat > "$tmp/main.swift" << 'SWIFT'

import Foundation

let id = "AAAAAAAAAAAAAAAAAAAAAA"
let token = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"

func expect(_ condition: Bool, _ label: String) {
	if !condition { fatalError(label) }
}

func reject(_ label: String, _ f: () throws -> Void) {
	do {
		try f()
		fatalError("Accepted invalid \(label)")
	} catch {}
}

let message = Event(
	type: "message",
	id: id,
	createdAt: 0,
	text: "Привет 🌍\u{FEFF}\n/\"\\"
)
let expected = "{\"v\":1,\"type\":\"message\",\"id\":\"\(id)\",\"createdAt\":0,\"text\":\"Привет 🌍\u{FEFF}\\n/\\\"\\\\\"}"
let bytes = try message.encode()

expect(
	bytes == Data(expected.utf8),
	"canonical message"
)
expect(
	try Event.decode(bytes) == message,
	"roundtrip"
)

reject("noncanonical") {
	_ = try Event.decode(Data((" " + expected).utf8))
}
reject("duplicate key") {
	_ = try Event.decode(
		Data(
			expected.replacingOccurrences(
				of: "\"v\":1",
				with: "\"v\":1,\"v\":1"
			).utf8
		)
	)
}

for event in [
	Event(
		type: "receipt",
		id: id,
		messageId: id
	),
	Event(
		type: "join",
		id: id,
		target: id,
		invitation: "{\"v\":1}"
	),
	Event(
		type: "join-ack",
		id: id,
		joinId: id,
		writeToken: token
	)
] {
	expect(
		try Event.decode(event.encode()) == event,
		"event \(event.type)"
	)
}

let packet = Packet(id: id, body: "ASo")

expect(
	try packet.encode() == Data(
		"{\"v\":1,\"id\":\"\(id)\",\"body\":\"ASo\"}"
			.utf8
	),
	"canonical packet"
)

reject("envelope") {
	_ = try Packet(id: id, body: "Aio").encode()
}

expect(
	b64(Data([255, 254])) == "__4",
	"base64url"
)
expect(
	try unb64("__4", max: 2) == Data([255, 254]),
	"decode"
)

for bad in ["__4=", "__5", "/+4", "A", "__4\n"] {
	reject(bad) { _ = try unb64(bad, max: 16) }
}

reject("oversized text") {
	_ = try Event(
		type: "message",
		id: id,
		createdAt: 0,
		text: String(repeating: "я", count: 1025)
	).encode()
}

_ = try Event(
	type: "message",
	id: id,
	createdAt: 0,
	text: String(repeating: "я", count: 1024)
).encode()

reject("BOM whitespace") {
	_ = try Event(
		type: "message",
		id: id,
		createdAt: 0,
		text: "\u{FEFF}"
	).encode()
}

let invitation = Invitation(
	origin: "https://relay.example:8443",
	id: id,
	writeToken: token,
	identity: token,
	oneTime: token
)

for url in ["", "https://web.example/stafet/"] {
	expect(
		try Invitation.fromLink(invitation.link(web: url)) == invitation,
		"QR link"
	)
}

reject("insecure relay") {
	_ = try origin("http://relay.example")
}

reject("relay path") {
	_ = try origin("https://relay.example/a")
}

print("Wire tests passed: canonical JSON, UTF-8 limits, Base64URL, packet envelope, invite links, HTTPS origin")

SWIFT

swiftc Sources/Stafet/Wire.swift "$tmp/main.swift" -o "$tmp/test-wire"
"$tmp/test-wire"
