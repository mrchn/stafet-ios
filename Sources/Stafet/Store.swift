// Sources/Stafet/Store.swift stafet-ios
import Foundation
import Combine

@MainActor final class Store: ObservableObject {
    @Published private(set) var state = DeviceState()
    @Published private(set) var status: [String: String] = [:]
    @Published private(set) var fatal: String?
    @Published private(set) var loaded = false
    private var vault: Vault?
    private var workers: [String: [Task<Void, Never>]] = [:]
    private var active = false
    func boot() {
        guard !loaded else { return }
        do { let v = try Vault(); let s = try v.load(); vault = v; state = s; loaded = true; if active { resume() } }
        catch { fatal = error.localizedDescription }
    }
    func commit(_ next: DeviceState) throws {
        guard let vault, fatal == nil else { throw StafetError("Хранилище недоступно") }
        do { try vault.save(next); state = next } catch { fatal = "Ошибка записи. Перезапустите Stafet: \(error.localizedDescription)"; pause(); throw error }
    }
    func put(_ chat: Chat) throws { var next = state; if let i = next.chats.firstIndex(where: { $0.id == chat.id }) { next.chats[i] = chat } else { next.chats.append(chat) }; try commit(next) }
    func chat(_ id: String) -> Chat? { state.chats.first { $0.id == id } }
    func saveSettings(_ value: Settings) throws { try value.validate(); var next = state; next.settings = value; for i in next.chats.indices { next.chats[i].prune(value.retentionDays) }; try commit(next) }
    func label(_ c: Chat) -> String { c.failure ?? (c.pendingJoin != nil ? "Ожидание подтверждения · \(c.sessionCode)" : c.needsActivation ? "Активация ящика…" : status[c.id] ?? "Восстановление соединения…") }
    func resume() { active = true; guard loaded && fatal == nil else { return }; for c in state.chats { start(c.id) } }
    func pause() { active = false; for tasks in workers.values { tasks.forEach { $0.cancel() } }; workers.removeAll() }
    private func start(_ id: String) {
        guard active && workers[id] == nil && chat(id)?.failure == nil && fatal == nil else { return }
        workers[id] = [Task { await self.pollLoop(id) }, Task { await self.flushLoop(id) }]
    }
    private func fail(_ id: String, _ reason: String) { guard var c = chat(id), !Task.isCancelled else { return }; c.failure = reason; try? put(c); status[id] = reason; workers.removeValue(forKey: id)?.forEach { $0.cancel() } }
    private func live(_ id: String) -> Bool { !Task.isCancelled && active && fatal == nil && chat(id)?.failure == nil && chat(id) != nil }
    private func delay(_ seconds: UInt64 = 2) async { try? await Task.sleep(nanoseconds: seconds * 1_000_000_000) }
    private func permanent(_ error: Error, _ codes: [Int] = [400,401,403,404,409]) -> Bool { (error as? RelayError).map { codes.contains($0.status) } ?? false }
    func createDraft(_ address: String) async throws -> Draft {
        let address = try origin(address); let r = try Olm.new(); let account = try r.checked(r.account); let identity = try r.checked(r.identity); let otk = try r.checked(r.oneTime)
        let box = try await Relay(address: address).create()
        do { try Task.checkCancellation(); let i = Invitation(origin: address, id: box.id, writeToken: box.writeToken, identity: identity, oneTime: otk); try i.validate(); return Draft(id: randomID(), origin: address, local: box, invitation: i, account: account) }
        catch { Task { try? await Relay(address: address).delete(box) }; throw error }
    }
    func discard(_ d: Draft) { if chat(d.id) == nil { Task { try? await Relay(address: d.origin).delete(d.local) } } }
    func title(_ text: String) throws -> String { let s = text.trimmingCharacters(in: .whitespacesAndNewlines); try require(s.utf16.count <= 80, "Имя не длиннее 80 символов"); return s.isEmpty ? "Собеседник" : s }
    func rename(_ id: String, name: String) throws {
        guard var c = chat(id) else { throw StafetError("Диалог удалён") }
        let updated = try title(name)
        guard c.title != updated else { return }
        c.title = updated
        try put(c)
    }
    func join(_ d: Draft, _ peer: Invitation, name: String) throws -> String {
        try peer.validate(); try require(peer.identity != d.invitation.identity && (peer.id != d.local.id || peer.origin != d.origin), "Нельзя подключиться к себе")
        let r = try Olm.outbound(d.account, peer); let j = randomID(); var c = Chat(id: d.id, title: try title(name), origin: d.origin, local: d.local, invitation: d.invitation, peer: peer, role: "initiator", account: d.account, session: try r.checked(r.session), pendingJoin: j, sessionCode: try r.checked(r.id))
        let p = try c.encrypt(Event(type: "join", id: j, target: peer.id, invitation: d.invitation.raw())); c.queue(p, joinId: j); try put(c); start(c.id); return c.id
    }
    func waitProposal(_ d: Draft) async throws -> Proposal {
        let relay = Relay(address: d.origin)
        while !Task.isCancelled {
            let packets: [Packet]
            do { packets = try await relay.poll(d.local) } catch { if permanent(error) || Task.isCancelled { throw error }; await delay(); continue }
            try Task.checkCancellation()
            for p in packets {
                let proposal: Proposal?
                do {
                    let r = try Olm.inbound(d.account, unb64(p.body, max: 24576)); let e = try Event.decode(Data(try r.checked(r.bytes)))
                    try require(e.type == "join" && e.target == d.local.id); let peer = try Invitation.parse(r.checked(e.invitation))
                    try require(peer.identity == r.identity && peer.identity != d.invitation.identity && (peer.id != d.local.id || peer.origin != d.origin))
                    proposal = Proposal(packet: p, peer: peer, joinId: e.id, account: try r.checked(r.account), session: try r.checked(r.session), code: try r.checked(r.id))
                } catch { proposal = nil }
                if let proposal { return proposal }
                try await relay.ack(d.local, [p.id])
            }
        }; throw CancellationError()
    }
    func reject(_ d: Draft, _ p: Proposal) async throws { try await Relay(address: d.origin).ack(d.local, [p.packet.id]) }
    func accept(_ d: Draft, _ p: Proposal, name: String) throws -> String {
        var box = d.local; box.writeToken = randomID(32); var invitation = d.invitation; invitation.writeToken = box.writeToken
        var c = Chat(id: d.id, title: try title(name), origin: d.origin, local: box, invitation: invitation, peer: p.peer, role: "responder", account: p.account, session: p.session, needsActivation: true, sessionCode: p.code)
        let receipt = try c.encrypt(Event(type: "join-ack", id: randomID(), joinId: p.joinId, writeToken: box.writeToken)); c.queue(receipt); c.seenEvents.insert(p.joinId); c.seenPackets.append(Seen(id: p.packet.id, receipt: receipt))
        // Persist new token + ratchet + encrypted ACK before the idempotent activation request.
        try put(c); start(c.id); return c.id
    }
    func send(_ id: String, text: String) throws {
        guard var c = chat(id), c.ready, fatal == nil else { throw StafetError("Сессия не готова") }
        try require(c.outbox.filter { $0.messageId != nil }.count < 32, "Исходящая очередь заполнена")
        let text = trimJS(text); let mid = randomID(); let now = nowMS(); let packet = try c.encrypt(Event(type: "message", id: mid, createdAt: now, text: text)); c.queue(packet, messageId: mid); c.messages.append(Message(id: mid, text: text, createdAt: now, outgoing: true, status: "pending")); try put(c)
    }
    func retry(_ id: String) throws {
        guard var c = chat(id), c.failure != nil else { return }
        if c.pendingJoin != nil && !c.outbox.contains(where: { $0.joinId == c.pendingJoin }) { throw StafetError("Срок приглашения истёк. Создайте новый чат.") }
        c.failure = nil; c.prune(state.settings.retentionDays); try put(c); status[id] = "Восстановление соединения…"; start(id)
    }
    func remove(_ id: String) throws {
        guard let c = chat(id) else { return }; var next = state; next.chats.removeAll { $0.id == id }; try commit(next); workers.removeValue(forKey: id)?.forEach { $0.cancel() }; status.removeValue(forKey: id)
        Task { try? await Relay(address: c.origin).delete(c.local) }
    }
    private func activate(_ id: String) async throws {
        guard let c = chat(id), c.needsActivation else { return }; try await Relay(address: c.origin).activate(c.local)
        guard live(id), var latest = chat(id), latest.needsActivation else { return }; latest.needsActivation = false; try put(latest)
    }
    private func pollLoop(_ id: String) async {
        while live(id) {
            guard let c = chat(id) else { return }
            do {
                if c.needsActivation { try await activate(id); continue }
                let relay = Relay(address: c.origin); let packets = try await relay.poll(c.local); guard live(id) else { return }
                var ack: [String] = []
                for p in packets {
                    guard live(id), var latest = chat(id) else { return }
                    do { try latest.receive(p); latest.prune(state.settings.retentionDays); try put(latest) }
                    catch { fail(id, "Ошибка Olm/протокола: \(error.localizedDescription)"); return }
                    if latest.needsActivation { try await activate(id); guard live(id) else { return } }
                    ack.append(p.id)
                }
                if !ack.isEmpty { try await relay.ack(c.local, ack) }; guard live(id) else { return }; status[id] = "Связь с relay установлена"
            } catch { guard live(id) else { return }; if permanent(error) { fail(id, "Ящик недоступен: \(error.localizedDescription). Возможно, relay перезапущен."); return }; status[id] = "Повтор получения: \(error.localizedDescription)"; await delay() }
        }
    }
    private func flushLoop(_ id: String) async {
        while live(id) {
            guard var c = chat(id) else { return }
            let before = c; c.prune(state.settings.retentionDays)
            do { if c != before { try put(c) } } catch { return }
            if let reason = c.failure { fail(id, reason); return }
            guard !c.needsActivation, let item = c.outbox.first(where: { $0.nextAttempt <= nowMS() }) else { await delay(); continue }
            do {
                try await Relay(address: c.peer.origin).send(item.packet, to: c.peer); guard live(id), var latest = chat(id), let i = latest.outbox.firstIndex(where: { $0.packet.id == item.packet.id }) else { continue }
                if let mid = item.messageId { latest.delivery(mid, "accepted"); latest.outbox[i].nextAttempt = nowMS() + 60_000 }
                else if item.joinId != nil { latest.outbox[i].nextAttempt = nowMS() + 60_000 }
                else { latest.outbox.remove(at: i) }; try put(latest); status[id] = "Связь с relay установлена"
            } catch {
                guard live(id), var latest = chat(id), let i = latest.outbox.firstIndex(where: { $0.packet.id == item.packet.id }) else { continue }
                if item.joinId != nil && permanent(error, [401,404,409]) { latest.outbox[i].nextAttempt = nowMS() + 60_000; try? put(latest) }
                else if permanent(error) { fail(id, "Отправка остановлена: \(error.localizedDescription)"); return }
                else { status[id] = "Повтор отправки: \(error.localizedDescription)" }; await delay()
            }
        }
    }
}
