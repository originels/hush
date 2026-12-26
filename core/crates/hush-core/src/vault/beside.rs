//! What a vault keeps on this device, beside its file and never in it: the services someone connects, with their keys.
//! A share, a backup, the history or another member cannot have it, since none of them reads this place.

use base64::Engine;
use zeroize::Zeroizing;

use super::{Vault, B64};
use crate::crypto;
use crate::error::{Error, Result};
use crate::id::hex;

const SEALED: &str = "HUSH-SEALED-1\n";
const CLEAR: &str = "HUSH-CLEAR-1\n";

impl Vault {
    fn beside(&self) -> String {
        format!("explorations/{}", hex(&self.header.vault_id()))
    }

    /// The text kept there. None: nothing yet.
    pub fn read_beside(&self) -> Result<Option<Zeroizing<String>>> {
        let Some(text) = self.device.read(&self.beside())? else { return Ok(None) };
        if let Some(t) = text.strip_prefix(CLEAR) {
            return Ok(Some(Zeroizing::new(t.into())));
        }
        let bad = || Error::Corrupt("réglages d'exploration illisibles".into());
        let bytes = B64.decode(text.strip_prefix(SEALED).ok_or_else(bad)?.trim()).map_err(|_| bad())?;
        let (nonce, ct) = bytes.split_first_chunk::<24>().ok_or_else(bad)?;
        let key = crypto::subkey(self.dek.as_ref().ok_or_else(bad)?, "exploration");
        let plain = Zeroizing::new(crypto::open(&key, nonce, &self.header.vault_id(), ct).ok_or_else(bad)?);
        Ok(Some(Zeroizing::new(String::from_utf8(plain.to_vec()).map_err(|_| bad())?)))
    }

    /// Keeps a text there, sealed with the vault's own key. `secret`: it holds one, which a vault without a password
    /// cannot protect: it is refused.
    pub fn write_beside(&self, text: &str, secret: bool) -> Result<()> {
        let kept = match &self.dek {
            Some(dek) => {
                let (nonce, ct) = crypto::seal(&crypto::subkey(dek, "exploration"), &self.header.vault_id(), text.as_bytes());
                format!("{SEALED}{}", B64.encode([&nonce[..], &ct].concat()))
            }
            None if secret => return Err(Error::Invalid("ce coffre n'a pas de mot de passe : il ne peut pas garder une clé".into())),
            None => format!("{CLEAR}{text}"),
        };
        self.device.write(&self.beside(), &kept)
    }
}
