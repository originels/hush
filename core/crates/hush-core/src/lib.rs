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
mod unknown;
pub mod vault;

pub use crypto::{Credentials, KdfParams};
pub use error::{Error, Result};
pub use header::HeaderInfo;
pub use id::Id;
pub use model::{clean_fields, Extra, Act, Alert, Conflict, Decision, Field, Item, JoinRequest, Member, Persona, ItemKind, Link, Place, Point, Role, Seat, Status, Tree, VersionKind};
pub use vault::{read_date, fold, area, sights, Area, Card, Cut, Sight, Stop, Wanted, atlas, cities_in, Atlas, CityName, CountryName, Choice, Precision, Spot, Looked, Moment, Reading, Same, AccountInfo, AccountKey, Device, DecisionInfo, MemberInfo, MembersView, decision_id, onion_address, replay, serve_peer_at, Door, sync_with_password, Gov, LinkInfo, LinkOptions, fingerprint, handle, long_fingerprint, info, normalize_code, parse_invite, serve_peer, sync_with, Ask, IdentityInfo, SyncInfo, Trust, CreateOptions, Diff, InvSummary, Overview, OverviewItem, NewItem, CopyInfo, Offer, OfferedCopy, Pick, Outcome, Received, Incoming, ManualStatus, Stage, Unlock, Vault, VersionInfo};

pub const VERSION: &str = env!("CARGO_PKG_VERSION");
