//! Files taken out of the vault to be looked at with their own app. The copies are in a folder of this
//! user, removed when the vault closes; what a crash or an app still reading one left is removed later.

use std::fs::File;
use std::io;
use std::path::{Path, PathBuf};

use uuid::Uuid;

const LOCK: &str = "lock";

/// What opening may only show. The rest (programs, scripts, shortcuts, pages, macros) could run by itself:
/// it is exported first, on purpose.
const SHOWN: &str = "pdf epub png jpg jpeg gif webp bmp tif tiff heic heif avif txt md csv tsv log doc docx odt rtf xls xlsx ods ppt pptx odp \
    pages numbers key eml vcf ics mp3 m4a aac wav aif aiff flac ogg opus amr mp4 mov m4v avi mkv webm 3gp zip 7z rar tar gz";

pub fn only_shows(name: &str) -> bool {
    name.rsplit_once('.').is_some_and(|(_, end)| SHOWN.split_whitespace().any(|s| s.eq_ignore_ascii_case(end)))
}

/// A name any system takes, which shows its real ending: no path, no hidden stream, no reversed text.
pub fn safe_name(name: &str) -> String {
    let hidden = |c: char| c.is_control() || matches!(c, '\u{200b}'..='\u{200f}' | '\u{202a}'..='\u{202e}' | '\u{2060}'..='\u{2069}' | '\u{feff}');
    let clean: String = name.chars().filter(|c| !hidden(*c)).map(|c| if r#"<>:"/\|?*"#.contains(c) { '_' } else { c }).collect();
    let clean = clean.trim_end_matches(['.', ' ']).trim_start();
    // a long name keeps its ending
    let (stem, end) = clean.rsplit_once('.').filter(|(_, e)| e.len() <= 10).map_or((clean, String::new()), |(s, e)| (s, format!(".{e}")));
    let stem: String = stem.chars().take(100).collect();
    let first = stem.split('.').next().unwrap_or_default().trim().to_ascii_uppercase();
    let device = matches!(first.as_str(), "CON" | "PRN" | "AUX" | "NUL")
        || first.strip_prefix("COM").or(first.strip_prefix("LPT")).is_some_and(|n| n.chars().count() == 1);
    match (stem.is_empty(), device) {
        (true, _) => format!("Hush{end}"),
        (_, true) => format!("_{stem}{end}"),
        _ => format!("{stem}{end}"),
    }
}

/// Tells Windows that a file comes from elsewhere: Office opens it protected, a program asks first.
#[allow(unused_variables)]
pub fn from_elsewhere(path: &Path) {
    #[cfg(windows)]
    {
        let mut p = path.as_os_str().to_owned();
        p.push(":Zone.Identifier");
        // not every disk can keep it
        let _ = std::fs::write(p, "[ZoneTransfer]\r\nZoneId=3\r\n");
    }
}

/// The copies of one open vault. The lock says to the other windows of Hush that they are in use.
pub struct Copies {
    dir: PathBuf,
    lock: Option<File>,
}

impl Copies {
    pub fn new() -> io::Result<Self> {
        let dir = std::env::temp_dir().join(format!("hush-{}", Uuid::new_v4()));
        private(&dir)?;
        let lock = File::create(dir.join(LOCK))?;
        lock.lock()?;
        Ok(Self { dir, lock: Some(lock) })
    }

    /// Where to write a file so that it opens under its own name.
    pub fn place(&self, name: &str) -> io::Result<PathBuf> {
        let d = self.dir.join(Uuid::new_v4().to_string());
        private(&d)?;
        Ok(d.join(safe_name(name)))
    }
}

impl Drop for Copies {
    fn drop(&mut self) {
        self.lock = None;
        remove(&self.dir);
    }
}

fn private(dir: &Path) -> io::Result<()> {
    #[allow(unused_mut)]
    let mut b = std::fs::DirBuilder::new();
    #[cfg(unix)]
    std::os::unix::fs::DirBuilderExt::mode(&mut b, 0o700);
    b.create(dir)
}

/// The lock goes last: while a copy stays, the folder is still known as ours.
fn remove(dir: &Path) {
    let Ok(l) = std::fs::read_dir(dir) else { return };
    let mut all = true;
    for e in l.flatten().filter(|e| e.file_name() != LOCK) {
        all &= std::fs::remove_dir_all(e.path()).is_ok();
    }
    if all {
        let _ = std::fs::remove_dir_all(dir);
    }
}

/// Removes the copies nobody uses any more. When the app starts.
pub fn sweep() {
    let Ok(l) = std::fs::read_dir(std::env::temp_dir()) else { return };
    for e in l.flatten() {
        let name = e.file_name();
        let ours = name.to_str().and_then(|n| n.strip_prefix("hush-")).is_some_and(|u| Uuid::parse_str(u).is_ok());
        // a link to another folder is not followed
        if !ours || !e.file_type().is_ok_and(|t| t.is_dir()) {
            continue;
        }
        let free = File::open(e.path().join(LOCK)).is_ok_and(|f| f.try_lock().is_ok());
        if free {
            remove(&e.path());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_safe_and_show_their_ending() {
        for (from, to) in [
            ("photo.jpg", "photo.jpg"), ("../../a/b.txt", ".._.._a_b.txt"), ("a.pdf:b.exe", "a.pdf_b.exe"), ("fichier\u{202e}fdp.exe", "fichierfdp.exe"),
            ("CON.txt", "_CON.txt"), ("com1", "_com1"), ("command.txt", "command.txt"), ("a. . ", "a"), ("", "Hush"), ("été «1».pdf", "été «1».pdf"),
        ] {
            assert_eq!(safe_name(from), to, "{from}");
        }
        let long = safe_name(&("é".repeat(300) + ".pdf"));
        assert!(long.ends_with("é.pdf") && long.chars().count() == 104);
    }

    #[test]
    fn only_what_shows_is_opened() {
        assert!(["a.pdf", "A.PDF", "b.c.png"].iter().all(|n| only_shows(n)));
        assert!(["a.exe", "a.pdf.lnk", "a.bat", "a.html", "a.docm", "a.svg", "a.desktop", "pdf", "a."].iter().all(|n| !only_shows(n)));
    }

    #[test]
    fn copies_go_with_the_vault_and_those_left_behind_later() {
        let c = Copies::new().unwrap();
        let p = c.place("a.txt").unwrap();
        std::fs::write(&p, "x").unwrap();
        sweep();
        assert!(p.exists(), "in use");
        let dir = c.dir.clone();
        drop(c);
        assert!(!dir.exists());
        // as after a crash
        private(&dir).unwrap();
        std::fs::write(dir.join(LOCK), "").unwrap();
        sweep();
        assert!(!dir.exists());
    }
}
