import AppKit
import Foundation

// The Members page: roles, decisions, invitation links, the waiting room and alerts.
// Each change is a signed decision written by the core, then saved at once.
extension VaultStore {
    /// The investigation shown, on its own page or on Files, Members…
    var shownInvestigation: UUID? { current?.tree.uuid }

    /// Who one is here: in an investigation, the name and key used there; the vault's otherwise.
    var myHandle: String { (meHere ?? identity)?.handle ?? author }

    /// The name and key used in the open investigation.
    var meHere: IdentityInfo? { currentInvestigation == nil ? nil : membersData?.me }

    func loadMembers() {
        guard let h = handle, let inv = shownInvestigation else {
            membersData = nil
            return
        }
        do {
            let view: MembersView = try h.get("members", ["inv": inv])
            let decisions: [DecisionInfo] = (try? h.get("decisions", ["inv": inv])) ?? []
            let links: [LinkInfo] = (try? h.get("links", ["inv": inv])) ?? []
            let requests: [JoinRequest] = (try? h.get("requests", ["inv": inv])) ?? []
            let alerts: [AlertInfo] = ((try? h.get("alerts")) ?? [AlertInfo]()).filter { $0.investigation == inv }
            let me: IdentityInfo? = try? h.get("identity_for", ["inv": inv])
            membersData = MembersPageData(view: view, decisions: decisions, links: links, requests: requests, alerts: alerts, me: me)
        } catch {
            membersData = nil
        }
    }

    /// Who knocked at a link while Tor was up: cheap enough for the 3-second watch.
    func refreshDoor() {
        guard let h = handle, let inv = shownInvestigation, var d = membersData else { return }
        let requests: [JoinRequest] = (try? h.get("requests", ["inv": inv])) ?? d.requests
        let alerts: [AlertInfo] = ((try? h.get("alerts")) ?? [AlertInfo]()).filter { $0.investigation == inv }
        guard requests != d.requests || alerts != d.alerts else { return }
        if requests.count > d.requests.count, let r = requests.last {
            syncNote = tr("\(r.handle) attend en salle d'attente.")
        }
        d.requests = requests
        d.alerts = alerts
        // a link used by someone: its count moved
        d.links = (try? h.get("links", ["inv": inv])) ?? d.links
        membersData = d
    }

    private func decide(_ op: String, _ args: [String: Any?] = [:]) {
        guard let inv = shownInvestigation else { return }
        var a = args
        a["inv"] = inv
        write { try $0.call(op, a) }
    }

    func setRole(_ key: String, _ role: Role) { decide("set_role", ["key": key, "role": role.rawValue]) }
    func exclude(_ key: String) { decide("exclude", ["key": key]) }
    func approve(_ decision: String) { decide("approve", ["decision": decision]) }
    func transfer(_ key: String) { decide("transfer", ["key": key]) }
    func leave() { decide("leave") }
    func setTwoAdmins(_ on: Bool) { decide("set_two_admins", ["on": on]) }
    func setSuccessor(_ key: String?, days: Int) { decide("set_successor", ["key": key, "days": days]) }
    func claimInvestigation() { decide("claim") }
    func stillHere() { decide("alive") }

    func setPersonaName(_ name: String) {
        guard let inv = shownInvestigation else { return }
        let n = name.trimmingCharacters(in: .whitespaces)
        write { try $0.call("set_persona_name", ["inv": inv, "name": n.isEmpty || n == account?.identity.name ? nil : n]) }
    }

    /// A new invitation link. Waits for nothing: the link works once Tor is online.
    func createLink(name: String, role: Role, uses: Int, days: Int, password: String?, waitingRoom: Bool) async -> LinkInfo? {
        struct Made: Decodable, Sendable { let id: String; let link: LinkInfo? }
        guard let h = handle, let inv = shownInvestigation else { return nil }
        if tor?.enabled != true { setTor(true) }
        do {
            let m: Made = try await h.getInBackground("create_link", [
                "inv": inv, "name": name, "role": role.rawValue, "max_uses": uses, "days": days,
                "password": password, "waiting_room": waitingRoom,
            ])
            try h.call("save")
            refreshTor()
            loadMembers()
            return m.link
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    func revokeLink(_ id: String) { write { try $0.call("revoke_link", ["id": id]) } }
    func unlockLink(_ id: String) { write { try $0.call("unlock_link", ["id": id]) } }
    func accept(_ r: JoinRequest) { write { try $0.call("accept_request", ["link": r.link, "key": r.key]) } }
    func refuse(_ r: JoinRequest) { write { try $0.call("refuse_request", ["link": r.link, "key": r.key]) } }
    func clearAlerts() { write { try $0.call("clear_alerts") } }

    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}
