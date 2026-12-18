//! A cautious estimate of a password's strength, and how long it would resist (FEATURES §1).

use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Strength {
    /// Estimated entropy in bits.
    pub bits: f64,
    pub label: &'static str,
    /// Time for an attacker to find it, against Argon2id at the default cost.
    pub crack_time: String,
    /// Strong enough for a vault.
    pub acceptable: bool,
}

const COMMON: &[&str] = &[
    "password", "motdepasse", "123456", "12345678", "123456789", "azerty", "qwerty", "azertyuiop",
    "qwertyuiop", "111111", "000000", "abc123", "iloveyou", "admin", "welcome", "bonjour", "soleil",
    "doudou", "loulou", "hush", "secret", "letmein", "football", "dragon", "monkey", "password1",
];

/// Guesses per second for a well-equipped attacker against 256 MiB Argon2id.
const GUESSES_PER_SECOND: f64 = 10_000.0;

pub fn estimate(pw: &str) -> Strength {
    let lower = pw.to_lowercase();
    let chars: Vec<char> = pw.chars().collect();
    let mut bits = if chars.is_empty() || COMMON.iter().any(|c| lower == *c || lower.trim_end_matches(|c: char| c.is_ascii_digit() || c == '!') == *c) {
        0.0
    } else {
        let mut pool = 0f64;
        if chars.iter().any(|c| c.is_ascii_lowercase()) { pool += 26.0; }
        if chars.iter().any(|c| c.is_ascii_uppercase()) { pool += 26.0; }
        if chars.iter().any(|c| c.is_ascii_digit()) { pool += 10.0; }
        if chars.iter().any(|c| c.is_ascii_punctuation() || *c == ' ') { pool += 33.0; }
        if chars.iter().any(|c| !c.is_ascii()) { pool += 100.0; }
        let mut distinct = chars.clone();
        distinct.sort_unstable();
        distinct.dedup();
        // repetitions and runs count for less
        let effective = chars.len().min(distinct.len() * 3) as f64;
        effective * pool.log2()
    };
    // a passphrase: words of letters separated by spaces or dashes (about 11 bits per word)
    let words: Vec<&str> = pw.split([' ', '-', '_', '.']).filter(|w| w.len() >= 3).collect();
    if words.len() >= 4 && words.iter().all(|w| w.chars().all(|c| c.is_alphabetic())) {
        bits = bits.min(words.len() as f64 * 11.0 + 4.0);
    }
    let label = match bits {
        b if b < 40.0 => "très faible",
        b if b < 60.0 => "faible",
        b if b < 80.0 => "correct",
        b if b < 100.0 => "fort",
        _ => "très fort",
    };
    Strength { bits: bits.round(), label, crack_time: human_time(bits), acceptable: bits >= 60.0 }
}

fn human_time(bits: f64) -> String {
    if bits <= 0.0 {
        return "immédiat".into();
    }
    let seconds = 2f64.powf(bits - 1.0) / GUESSES_PER_SECOND;
    let year = 365.25 * 86_400.0;
    match seconds {
        s if s < 1.0 => "moins d'une seconde".into(),
        s if s < 3600.0 => format!("{} minutes", (s / 60.0).ceil()),
        s if s < 86_400.0 => format!("{} heures", (s / 3600.0).ceil()),
        s if s < year => format!("{} jours", (s / 86_400.0).ceil()),
        s if s < 1000.0 * year => format!("{} ans", (s / year).ceil()),
        s if s < 1e6 * year => "des milliers d'années".into(),
        _ => "des millions d'années et plus".into(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn weak_and_strong() {
        assert!(!estimate("azerty").acceptable);
        assert!(!estimate("Password1").acceptable);
        assert!(!estimate("aaaaaaaaaaaaaaaaaaaa").acceptable);
        assert!(!estimate("cheval-orange-tuile-brume").acceptable, "4 words are not enough");
        assert!(estimate("cheval-orange-tuile-brume-seize-pivot").acceptable);
        assert!(estimate("t9#Lq2!vRw8@xZ4p").acceptable);
    }
}
