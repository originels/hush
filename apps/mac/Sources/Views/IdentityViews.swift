import SwiftUI

// Who wrote what (docs/SYNC.md §1): the members of an investigation,
// and whether each version's signature checks out.

/// Who made a version: their picture, then « Moi » for one's own, the name for the others. Only a signature that
/// checks out counts: anyone can write any name.
struct VersionAuthor: View {
    @EnvironmentObject var store: VaultStore
    let version: VersionInfo
    var size: CGFloat = 16
    var font: CGFloat = 11

    var body: some View {
        let signer = version.trust == .verified ? version.signer : nil
        let mine = signer != nil && signer == store.meHere?.key
        let member = signer.flatMap { key in store.membersData?.view.members.first { $0.key == key } }
        HStack(spacing: 5) {
            Group {
                if mine {
                    ProfilePhoto(size: size)
                } else if let member, member.photo != nil {
                    MemberPhoto(member: member, size: size)
                } else {
                    Text(verbatim: String(version.author.prefix(1)).uppercased())
                        .font(.system(size: size * 0.42, weight: .semibold)).foregroundColor(HushTheme.text)
                        .frame(width: size, height: size)
                        .background(Circle().fill(Color.white.opacity(0.12)))
                        .accessibilityHidden(true)
                }
            }
            // level with the name when the line follows its text
            .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + font * 0.36 }
            (mine ? Text("Moi") : Pseudo.text(version.signedBy))
                .font(.system(size: font, weight: .semibold)).foregroundColor(HushTheme.body).lineLimit(1)
        }
        .help(version.signedBy)
    }
}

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
