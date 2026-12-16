// crypto/src/lib.rs stafet-ios
use serde_json::{ Value, json };
use std::ffi::{ CStr, CString, c_char };
use vodozemac::{
	Curve25519PublicKey,
	olm::{
		Account,
		AccountPickle,
		OlmMessage,
		Session,
		SessionConfig,
		SessionPickle
	},
};

type R<T> = Result<T, &'static str>;

fn field<'a>(v: &'a Value, k: &str) -> R<&'a str> {
	v[k].as_str().ok_or("Missing string")
}

fn account(v: &Value) -> R<Account> {
	let p: AccountPickle =
		serde_json::from_str(field(v, "account")?)
			.map_err(|_| "Invalid account")?;
	Ok(Account::from_pickle(p))
}

fn session(v: &Value) -> R<Session> {
	let p: SessionPickle =
		serde_json::from_str(field(v, "session")?)
			.map_err(|_| "Invalid session")?;
	Ok(Session::from_pickle(p))
}

fn ap(a: &Account) -> R<String> {
	serde_json::to_string(&a.pickle())
		.map_err(|_| "Account pickle failed")
}

fn sp(s: &Session) -> R<String> {
	serde_json::to_string(&s.pickle())
		.map_err(|_| "Session pickle failed")
}

fn key(s: &str) -> R<Curve25519PublicKey> {
	Curve25519PublicKey::from_base64(s)
		.map_err(|_| "Invalid key")
}

fn bytes(v: &Value) -> R<Vec<u8>> {
	let a = v["bytes"]
		.as_array()
		.ok_or("Missing bytes")?;
	if a.len() > 24576 {
		return Err("Oversized bytes");
	}
	a.iter()
		.map(|n| {
			n.as_u64()
				.and_then(|n| u8::try_from(n).ok())
				.ok_or("Invalid byte")
		})
		.collect()
}

fn message(v: &Value) -> R<OlmMessage> {
	let b = bytes(v)?;
	let (&kind, body) = b
		.split_first()
		.ok_or("Empty message")?;
	OlmMessage::from_parts(kind as usize, body)
		.map_err(|_| "Invalid Olm message")
}

fn run(v: &Value) -> R<Value> {
	match field(v, "op")? {
		"new" => {
			let mut a = Account::new();
			a.generate_one_time_keys(1);
			let otk = a
				.one_time_keys()
				.values()
				.next()
				.copied()
				.ok_or("No one-time key")?;
			a.mark_keys_as_published();
			Ok(
				json!({
					"account": ap(&a)?,
					"identity": a.curve25519_key()
						.to_base64(),
					"oneTime": otk.to_base64()
				}),
			)
		}
		"outbound" => {
			let a = account(v)?;
			let s = a
				.create_outbound_session(
					SessionConfig::version_1(),
					key(field(v, "identity")?)?,
					key(field(v, "oneTime")?)?,
				)
				.map_err(|_| "Outbound session failed")?;
			Ok(
				json!({
					"session": sp(&s)?,
					"id": s.session_id()
				})
			)
		}
		"inbound" => {
			let mut a = account(v)?;
			let OlmMessage::PreKey(m) = message(v)? else {
				return Err("Expected pre-key");
			};
			let identity = m.identity_key();
			let result = a
				.create_inbound_session(
					SessionConfig::version_1(),
					identity,
					&m
				)
				.map_err(|_| "Inbound session failed")?;
			Ok(
				json!({
					"account": ap(&a)?,
					"session": sp(&result.session)?,
					"bytes": result.plaintext,
					"identity": identity.to_base64(),
					"id": result.session.session_id()
				}),
			)
		}
		"encrypt" => {
			let mut s = session(v)?;
			let m = s
				.encrypt(&bytes(v)?)
				.map_err(|_| "Encryption failed")?;
			let (kind, body) = m.to_parts();
			let mut b = vec![kind as u8];
			b.extend_from_slice(&body);
			Ok(
				json!({
					"session": sp(&s)?,
					"bytes": b
				})
			)
		}
		"decrypt" => {
			let mut s = session(v)?;
			let b = s
				.decrypt(&message(v)?)
				.map_err(|_| "Decryption failed")?;
			Ok(
				json!({
					"session": sp(&s)?,
					"bytes": b
				})
			)
		}
		_ => Err("Unknown operation"),
	}
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn stafet_crypto_call(
	request: *const c_char
) -> *mut c_char {
	let result = if request.is_null() {
		Err("Null request")
	} else {
		unsafe { CStr::from_ptr(request) }
			.to_str()
			.map_err(|_| "Invalid UTF-8")
			.and_then(|s| {
				serde_json::from_str::<Value>(s)
					.map_err(|_| "Invalid JSON")
			})
			.and_then(|v| run(&v))
	};
	let response = match result {
		Ok(value) => json!({ "value": value }),
		Err(error) => json!({ "error": error }),
	};
	CString::new(response.to_string())
		.map(CString::into_raw)
		.unwrap_or(std::ptr::null_mut())
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn stafet_crypto_free(
	response: *mut c_char
) {
	if !response.is_null() {
		drop(unsafe {
			CString::from_raw(response)
		});
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn roundtrip() {

		let a = run(
			&json!({ "op": "new" })
		).unwrap();

		let b = run(
			&json!({ "op": "new" })
		).unwrap();

		let s = run(
			&json!({
				"op": "outbound",
				"account": a["account"],
				"identity": b["identity"],
				"oneTime": b["oneTime"]
			})
		).unwrap();

		let p = run(
			&json!({
				"op": "encrypt",
				"session": s["session"],
				"bytes": [104, 105]
			})
		).unwrap();

		let r = run(
			&json!({
				"op": "inbound",
				"account": b["account"],
				"bytes": p["bytes"]
			})
		).unwrap();

		assert_eq!(
			r["identity"], a["identity"]
		);
		assert_eq!(
			r["bytes"], json!([104, 105])
		);
		assert_eq!(
			r["id"], s["id"]
		);

		let reply = run(
			&json!({
				"op": "encrypt",
				"session": r["session"],
				"bytes": [42]
			})
		).unwrap();

		let clear = run(
			&json!({
				"op": "decrypt",
				"session": p["session"],
				"bytes": reply["bytes"]
			})
		).unwrap();

		assert_eq!(clear["bytes"], json!([42]));
	}
}
