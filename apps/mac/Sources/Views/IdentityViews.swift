import SwiftUI

// Who wrote what (docs/SYNC.md §1): the members of an investigation,
// and whether each version's signature checks out.

/// A small mark after the author of a version.
struct TrustBadge: View {
    let trust: Trust

    var body: some View {
        switch trust {
        case .verified:
            Label("signée", systemImage: "checkmark.seal.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(HushTheme.green)
                .help("Signature vérifiée : cette version n'a pas changé depuis que son auteur l'a écrite.")
        case .unsigned:
            Text("non signée")
                .font(.system(size: 10))
                .foregroundColor(HushTheme.muted)
                .help("Écrite avant que Hush signe les versions.")
        case .invalid:
            Label("signature invalide", systemImage: "xmark.seal.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(HushTheme.red)
                .help("Cette version a été modifiée après avoir été signée, ou la signature n'est pas celle de son auteur.")
        }
    }
}
