import AppKit
import Foundation

/// This Mac's account (docs/SYNC.md §1 bis). It is there without any vault open; the open vault is
/// told when it changes.
extension VaultStore {
    func loadAccount() {
        do {
            try take(HushCore.decode(HushCore.account("state")))
        } catch { self.error = error.localizedDescription }
    }

    private func take(_ s: AccountState) {
        struct Photo: Decodable { let data: String? }
        account = s.account
        needsAccount = s.account == nil && !s.converting
        let p: Photo? = try? HushCore.decode(HushCore.account("photo"))
        photo = p?.data.flatMap { Data(base64Encoded: $0) }.flatMap(NSImage.init(data:))
    }

    /// Changes the account, then tells the open vault.
    private func change(_ op: String, _ args: [String: Any?] = [:], tell: Bool = false) {
        do {
            try take(HushCore.decode(HushCore.account(op, args)))
            guard let handle else { return }
            try handle.call("account_changed")
            reload()
            // the members see it now, not at the next round
            if tell { Task { await sync(quiet: true) } }
        } catch { self.error = error.localizedDescription }
    }

    func createAccount(_ name: String) { change("create", ["name": name]) }
    func setIdentityName(_ name: String) { change("set_name", ["name": name], tell: true) }
    func setPhoto(_ data: Data?) { change("set_photo", ["data": data?.base64EncodedString()], tell: true) }
    func sharePhoto(_ on: Bool) { change("share_photo", ["on": on], tell: true) }
}
