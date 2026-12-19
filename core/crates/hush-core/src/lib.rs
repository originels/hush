//! Hush: a `.hush` file is a compressed, versioned folder of investigations, encrypted by default.
//!
//! The format is described in `docs/FORMAT.md`. This crate reads and writes it.

pub mod crypto;
pub mod error;
pub mod header;
pub mod id;
pub mod model;
pub mod shamir;
pub mod store;
pub mod strength;
pub mod vault;

pub use crypto::{Credentials, KdfParams};
pub use error::{Error, Result};
pub use header::HeaderInfo;
pub use id::Id;
pub use model::{Conflict, Item, Member, ItemKind, Link, Place, Point, Status, Tree, VersionKind};
pub use vault::{fingerprint, info, normalize_code, parse_invite, serve_peer, sync_with, Ask, IdentityInfo, SyncInfo, Trust, CreateOptions, Diff, InvSummary, NewItem, Outcome, Received, Unlock, Vault, VersionInfo};

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
