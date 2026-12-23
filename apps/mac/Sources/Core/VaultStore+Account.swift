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
    private func change(_ op: String, _ args: [String: String?] = [:]) {
        do {
            try take(HushCore.decode(HushCore.account(op, args)))
            guard let handle else { return }
            try handle.call("account_changed")
            reload()
        } catch { self.error = error.localizedDescription }
    }

    func createAccount(_ name: String) { change("create", ["name": name]) }
    func setIdentityName(_ name: String) { change("set_name", ["name": name]) }
    func setPhoto(_ data: Data?) { change("set_photo", ["data": data?.base64EncodedString()]) }
    func noteAccountKey() { change("note_key") }
    func saveAccountBackup(_ url: URL) { change("save_backup", ["path": url.path]) }

    func accountKey() -> String? {
        struct Out: Decodable { let key: String }
        do {
            let out: Out = try HushCore.decode(HushCore.account("key"))
            return out.key
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    /// nil when it worked. A vault that was open closes: someone else is there now.
    func restoreAccount(_ key: String, backup: URL?) -> String? {
        do {
            let s: AccountState = try HushCore.decode(HushCore.account("restore", ["key": key, "backup": backup?.path, "name": author]))
            if isOpen { close() }
            showAccount = false
            take(s)
            return nil
        } catch { return error.localizedDescription }
    }
}
