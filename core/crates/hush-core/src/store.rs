//! The append-only file: header, then OBJECT and REFS records (FORMAT.md §3).

use std::fs::{File, OpenOptions};
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};

use crate::error::{Error, Result};
use crate::header::HEADER_LEN;

pub const REC_OBJECT: u8 = 1;
pub const REC_REFS: u8 = 2;
/// type u8 · reserved u8[3] · nonce u8[24] · length u64
pub const REC_HEAD: u64 = 36;

#[derive(Debug, Clone, Copy)]
pub struct RecordMeta {
    pub at: u64,
    pub kind: u8,
    pub nonce: [u8; 24],
    pub len: u64,
}

impl RecordMeta {
    pub fn end(&self) -> u64 {
        self.at + REC_HEAD + self.len
    }
}

pub struct Store {
    pub path: PathBuf,
    file: File,
    /// Where the next record goes; also the length the file must still have (else: conflict).
    pub end: u64,
}

impl Store {
    pub fn create(path: &Path, header: &[u8; HEADER_LEN]) -> Result<Self> {
        let mut opts = OpenOptions::new();
        opts.read(true).write(true).create_new(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut file = opts.open(path).map_err(|e| match e.kind() {
            std::io::ErrorKind::AlreadyExists => Error::Invalid(format!("{} existe déjà", path.display())),
            _ => Error::Io(e),
        })?;
        file.try_lock().map_err(|_| Error::Locked)?;
        file.write_all(header)?;
        file.sync_all()?;
        sync_dir(path);
        Ok(Self { path: path.to_path_buf(), file, end: HEADER_LEN as u64 })
    }

    /// Opens and locks the file, returns it with its header bytes and every complete record.
    pub fn open(path: &Path) -> Result<(Self, Vec<u8>, Vec<RecordMeta>)> {
        let mut file = OpenOptions::new().read(true).write(true).open(path)?;
        file.try_lock().map_err(|_| Error::Locked)?;
        let len = file.metadata()?.len();
        let mut header = vec![0u8; HEADER_LEN];
        if len < HEADER_LEN as u64 {
            return Err(Error::NotAHush);
        }
        file.read_exact(&mut header)?;
        let mut records = Vec::new();
        let mut at = HEADER_LEN as u64;
        let mut head = [0u8; REC_HEAD as usize];
        while at + REC_HEAD <= len {
            file.seek(SeekFrom::Start(at))?;
            file.read_exact(&mut head)?;
            let kind = head[0];
            let rec_len = u64::from_le_bytes(head[28..36].try_into().unwrap());
            if !(kind == REC_OBJECT || kind == REC_REFS) || at + REC_HEAD + rec_len > len {
                break; // an interrupted write: everything after is ignored
            }
            let meta = RecordMeta { at, kind, nonce: head[4..28].try_into().unwrap(), len: rec_len };
            records.push(meta);
            at = meta.end();
        }
        Ok((Self { path: path.to_path_buf(), file, end: len }, header, records))
    }

    pub fn read_payload(&mut self, meta: &RecordMeta) -> Result<Vec<u8>> {
        let mut buf = vec![0u8; meta.len as usize];
        self.file.seek(SeekFrom::Start(meta.at + REC_HEAD))?;
        self.file.read_exact(&mut buf)?;
        Ok(buf)
    }

    pub fn read_meta(&mut self, at: u64) -> Result<RecordMeta> {
        let mut head = [0u8; REC_HEAD as usize];
        self.file.seek(SeekFrom::Start(at))?;
        self.file.read_exact(&mut head)?;
        Ok(RecordMeta {
            at,
            kind: head[0],
            nonce: head[4..28].try_into().unwrap(),
            len: u64::from_le_bytes(head[28..36].try_into().unwrap()),
        })
    }

    /// Drops what an interrupted save left after the last valid REFS.
    pub fn truncate_to(&mut self, end: u64) -> Result<()> {
        if self.file.metadata()?.len() != end {
            self.file.set_len(end)?;
            self.file.sync_all()?;
        }
        self.end = end;
        Ok(())
    }

    /// The file must still be the one we read: another program may have replaced it.
    pub fn check_unchanged(&self) -> Result<()> {
        let on_disk = std::fs::metadata(&self.path)?.len();
        let ours = self.file.metadata()?.len();
        if on_disk != self.end || ours != self.end {
            return Err(Error::Conflict);
        }
        Ok(())
    }

    pub fn append(&mut self, kind: u8, nonce: &[u8; 24], payload: &[u8]) -> Result<u64> {
        let at = self.end;
        let mut head = [0u8; REC_HEAD as usize];
        head[0] = kind;
        head[4..28].copy_from_slice(nonce);
        head[28..36].copy_from_slice(&(payload.len() as u64).to_le_bytes());
        self.file.seek(SeekFrom::Start(at))?;
        self.file.write_all(&head)?;
        self.file.write_all(payload)?;
        self.end = at + REC_HEAD + payload.len() as u64;
        Ok(at)
    }

    /// Overwrites a record's content for good; its place stays, so nothing else moves.
    pub fn wipe(&mut self, at: u64) -> Result<()> {
        let meta = self.read_meta(at)?;
        self.file.seek(SeekFrom::Start(at + REC_HEAD))?;
        std::io::copy(&mut std::io::repeat(0).take(meta.len), &mut self.file)?;
        Ok(())
    }

    pub fn sync(&mut self) -> Result<()> {
        self.file.sync_data()?;
        Ok(())
    }

    /// Writes a new file with another header and the same records, keeps the old one as `.hush.bak`,
    /// and swaps them atomically. Offsets do not move: the header keeps its size.
    pub fn rewrite_header(&mut self, header: &[u8; HEADER_LEN]) -> Result<()> {
        self.check_unchanged()?;
        let tmp = self.path.with_extension("hush.tmp");
        let bak = self.path.with_extension("hush.bak");
        self.copy_to(&tmp, Some(header))?;
        // through the handle that holds the lock: on Windows no other one may read a locked file, not even ours
        self.copy_to(&bak, None)?;
        // some disks of Windows (USB keys) do not replace a file that is open: it is let go for that moment
        #[cfg(windows)]
        {
            self.file = File::open(&bak)?;
        }
        let swapped = std::fs::rename(&tmp, &self.path);
        sync_dir(&self.path);
        let file = OpenOptions::new().read(true).write(true).open(&self.path)?;
        file.try_lock().map_err(|_| Error::Locked)?;
        self.file = file;
        Ok(swapped?)
    }

    /// Puts a finished file, closed, in the place of this one, of which nothing is kept. The vault has to be opened
    /// again; if it failed, this one is still there and still held.
    pub fn replace_with(&mut self, new: &Path) -> Result<()> {
        self.check_unchanged()?;
        #[cfg(windows)]
        {
            self.file = File::open("NUL")?;
        }
        let swapped = std::fs::rename(new, &self.path);
        #[cfg(windows)]
        if swapped.is_err() {
            self.file = OpenOptions::new().read(true).write(true).open(&self.path)?;
            self.file.try_lock().map_err(|_| Error::Locked)?;
        }
        sync_dir(&self.path);
        Ok(swapped?)
    }

    /// The whole file, with another header if one is given.
    fn copy_to(&mut self, to: &Path, header: Option<&[u8; HEADER_LEN]>) -> Result<()> {
        let mut opts = OpenOptions::new();
        opts.write(true).create(true).truncate(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            opts.mode(0o600);
        }
        let mut out = opts.open(to)?;
        let from = header.map_or(0, |h| h.len() as u64);
        if let Some(h) = header {
            out.write_all(h)?;
        }
        self.file.seek(SeekFrom::Start(from))?;
        std::io::copy(&mut (&mut self.file).take(self.end - from), &mut out)?;
        out.sync_all()?;
        Ok(())
    }
}

fn sync_dir(path: &Path) {
    if let Some(dir) = path.parent() {
        let dir = if dir.as_os_str().is_empty() { Path::new(".") } else { dir };
        if let Ok(d) = File::open(dir) {
            let _ = d.sync_all();
        }
    }
}
