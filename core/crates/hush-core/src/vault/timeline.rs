//! What a project knows of dates, in order. They are read in the details of its cards, as people wrote them:
//! « 2019 », « juin 2021 », « 15/06/2021 ». What is not understood is told as it is, never guessed.

use chrono::{Datelike, NaiveDate, Timelike};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use super::Vault;
use crate::error::Result;
use crate::model::Item;

/// How the person who reads writes dates.
#[derive(Debug, Clone, Copy, Default, Deserialize)]
pub struct Reading {
    /// « 03/04/2021 » is the 4th of March.
    #[serde(default)]
    pub month_first: bool,
    /// They also count years from the Hegira: a small year is not one of ours.
    #[serde(default)]
    pub other_calendar: bool,
}

/// A date of a card. Without a year, it was not understood.
#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct Moment {
    pub item: Uuid,
    /// The detail it is in. None: the date of the card itself.
    pub field: Option<String>,
    /// As it was written.
    pub value: String,
    pub year: Option<i32>,
    pub month: Option<u32>,
    pub day: Option<u32>,
    /// The day and the month could be the other way round.
    pub unsure: bool,
}

#[derive(Debug, Clone, Copy, PartialEq)]
struct When {
    year: i32,
    month: Option<u32>,
    day: Option<u32>,
    /// Of the day, only to put two dates of one day in order.
    minutes: u32,
    unsure: bool,
}

/// The details of the catalog that hold a date (DetailFields.swift).
const DATES: [&str; 10] = [
    "date", "date de naissance", "date de décès", "date de création", "date d'expiration", "première apparition", "dernière apparition",
    "dernière connexion", "délivré le", "modifié le",
];
/// These may look like a date without being one.
const NEVER: [&str; 8] = ["mot de passe", "identifiant", "numéro du document", "pseudo", "nom affiché", "source", "étiquettes", "code postal"];
/// In a name someone made up, these say that a date follows.
const SAY_DATE: [&str; 8] = ["date", "fecha", "datum", "дата", "tarih", "tarihi", "تاريخ", "تاریخ"];

/// The names of the months, without accents, in the languages of Hush. A shorter one of three letters or more is known too.
const MONTHS: [&str; 12] = [
    "janvier january enero janeiro januar ocak январь января يناير ژانویه",
    "fevrier february febrero fevereiro februar subat февраль февраля فبراير فوریه",
    "mars march marzo marco marz maerz mart март марта مارس",
    "avril april abril nisan апрель апреля أبريل ابريل إبريل آوریل",
    "mai may mayo maio mayis май мая مايو مه",
    "juin june junio junho juni haziran июнь июня يونيو ژوئن",
    "juillet july julio julho juli temmuz июль июля يوليو ژوئیه جولای",
    "aout august agosto agustos август августа أغسطس اغسطس اوت",
    "septembre september septiembre setembro eylul сентябрь сентября سبتمبر سپتامبر",
    "octobre october octubre outubro oktober ekim октябрь октября أكتوبر اكتوبر اکتبر",
    "novembre november noviembre novembro kasim ноябрь ноября نوفمبر نوامبر",
    "decembre december diciembre dezembro dezember aralik декабрь декабря ديسمبر دسامبر",
];
/// Words around a date that change nothing to it.
const AROUND: &str = " le de del du of the er st nd rd th den г год года a as at um las utc gmt cet cest z t 年 月 日 号 م \
    monday tuesday wednesday thursday friday saturday sunday mon tue wed thu fri sat sun \
    lundi mardi mercredi jeudi vendredi samedi dimanche lunes martes miercoles jueves viernes sabado domingo \
    montag dienstag mittwoch donnerstag freitag samstag sonntag ";

/// In lower case, without accents, with the digits of everywhere written alike.
fn simple(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c))
        .map(|c| match c {
            'à'..='ä' => 'a',
            'è'..='ë' => 'e',
            'ì'..='ï' | 'ı' => 'i',
            'ò'..='ö' => 'o',
            'ù'..='ü' => 'u',
            'ç' => 'c',
            'ñ' => 'n',
            'ğ' => 'g',
            'ş' => 's',
            '٠'..='٩' => char::from(b'0' + (c as u32 - '٠' as u32) as u8),
            '۰'..='۹' => char::from(b'0' + (c as u32 - '۰' as u32) as u8),
            ',' | '،' | '(' | ')' | '\u{200e}' | '\u{200f}' => ' ',
            c => c,
        })
        .collect()
}

fn month(word: &str) -> Option<u32> {
    let all = |m: &&str, exact: bool| m.split(' ').any(|n| n == word || !exact && n.starts_with(word));
    let long = word.chars().count() >= 3;
    if let Some(n) = MONTHS.iter().position(|m| all(&m, true)) {
        return Some(n as u32 + 1);
    }
    // « jui » or « mar » alone may start two of them: a shorter name counts when it starts only one
    let mut found = MONTHS.iter().enumerate().filter(|(_, m)| long && all(m, false));
    match (found.next(), found.next()) {
        (Some((n, _)), None) => Some(n as u32 + 1),
        _ => match word {
            "sept" => Some(9),
            _ => None,
        },
    }
}

/// « 14:30 », « 14:30:05.123Z » or « 14:30+02:00 », in minutes.
fn time(word: &str) -> Option<u32> {
    let end = word.find(['+', '-', 'z']).unwrap_or(word.len());
    if !word[end..].chars().all(|c| c.is_ascii_digit() || "+-:z".contains(c)) {
        return None;
    }
    let mut parts = word[..end].split(':');
    let (h, m) = (parts.next()?.parse::<u32>().ok()?, parts.next()?.parse::<u32>().ok()?);
    let rest = parts.next().is_none_or(|s| s.parse::<f32>().is_ok_and(|s| s < 61.0));
    (h < 24 && m < 60 && rest && parts.next().is_none()).then_some(h * 60 + m)
}

fn read(value: &str, how: Reading) -> Option<When> {
    if value.chars().count() > 60 {
        return None;
    }
    let mut text = simple(value.trim());
    // « 2021-06-15T14:30 »
    if text.is_char_boundary(10) && text.as_bytes().get(10) == Some(&b't') && text.as_bytes()[..10].iter().all(|b| b.is_ascii_digit() || *b == b'-') {
        text.replace_range(10..11, " ");
    }
    let (mut numbers, mut named, mut minutes, mut late, mut dots) = (vec![], None, None, None, true);
    for word in text.split_whitespace() {
        if word.contains(':') || minutes.is_some() && word.starts_with(['+', '-']) {
            if !word.starts_with(['+', '-']) {
                if minutes.is_some() {
                    return None;
                }
                minutes = Some(time(word)?);
            }
            continue;
        }
        if matches!(word, "am" | "pm") {
            late = Some(word == "pm");
            continue;
        }
        let mut rest = word;
        while let Some(c) = rest.chars().next() {
            let same = |f: fn(char) -> bool| rest.find(|c| !f(c)).unwrap_or(rest.len());
            if c.is_ascii_digit() {
                let (n, after) = rest.split_at(same(|c| c.is_ascii_digit()));
                numbers.push((n, n.parse::<u32>().ok()?));
                rest = after;
            } else if "年月日号".contains(c) {
                rest = &rest[c.len_utf8()..];
            } else if c.is_alphabetic() {
                let (w, after) = rest.split_at(same(|c| c.is_alphabetic() && !"年月日号".contains(c)));
                match month(w) {
                    Some(m) if named.is_none() => named = Some(m),
                    Some(_) => return None,
                    None if AROUND.contains(&format!(" {w} ")) => {}
                    None => return None,
                }
                rest = after;
            } else if "/-.".contains(c) {
                // between two parts; after the last one, only the end of a sentence or of a short name
                if c != '.' && (numbers.is_empty() && named.is_none() || rest.len() == 1) {
                    return None;
                }
                dots &= c == '.';
                rest = &rest[1..];
            } else {
                return None;
            }
        }
    }
    let is_year = |n: &(&str, u32)| n.0.len() == 4;
    let small = |n: &(&str, u32)| n.0.len() <= 2;
    let (year, month, day, unsure) = match (named, numbers.as_slice()) {
        (Some(m), [y]) if is_year(y) => (y.1, Some(m), None, false),
        (Some(m), [d, y]) if small(d) && is_year(y) => (y.1, Some(m), Some(d.1), false),
        (Some(m), [y, d]) if small(d) && is_year(y) => (y.1, Some(m), Some(d.1), false),
        (None, [y]) if is_year(y) => (y.1, None, None, false),
        // « 20210615 »: the other way round, the month would be 19 or 20
        (None, [(t, n)]) if t.len() == 8 && (1900..2100).contains(&(n / 10000)) => (n / 10000, Some(n / 100 % 100), Some(n % 100), false),
        (None, [y, m]) if is_year(y) && small(m) => (y.1, Some(m.1), None, false),
        (None, [m, y]) if is_year(y) && small(m) => (y.1, Some(m.1), None, false),
        (None, [y, m, d]) if is_year(y) && small(m) && small(d) => (y.1, Some(m.1), Some(d.1), false),
        (None, [a, b, y]) if small(a) && small(b) && is_year(y) => {
            let (a, b) = (a.1, b.1);
            // with dots, the day always comes first
            let sure = dots || a > 12 || b > 12 || a == b;
            let turned = if sure { b > 12 } else { how.month_first };
            if turned { (y.1, Some(a), Some(b), !sure) } else { (y.1, Some(b), Some(a), !sure) }
        }
        _ => return None,
    };
    if year < if how.other_calendar { 1600 } else { 1000 } {
        return None;
    }
    let year = year as i32;
    NaiveDate::from_ymd_opt(year, month.unwrap_or(1), day.unwrap_or(1))?;
    let minutes = minutes.map_or(0, |m| match late {
        Some(pm) => m % 720 + if pm { 720 } else { 0 },
        None => m,
    });
    Some(When { year, month, day, minutes, unsure })
}

/// « Date #2 » is another « Date ».
pub(super) fn base(name: &str) -> &str {
    match name.rsplit_once(" #") {
        Some((b, n)) if !b.is_empty() && !n.is_empty() && n.bytes().all(|c| c.is_ascii_digit()) => b,
        _ => name,
    }
}

/// The dates of these cards, the oldest first, then those that were not understood.
fn moments(items: &[Item], how: Reading) -> Vec<Moment> {
    let mut all: Vec<(Option<When>, Moment)> = vec![];
    for i in items {
        if let Some(d) = i.date {
            let w = When { year: d.year(), month: Some(d.month()), day: Some(d.day()), minutes: d.hour() * 60 + d.minute(), unsure: false };
            all.push((Some(w), moment(i.uuid, None, d.to_rfc3339(), Some(w))));
        }
        for f in &i.fields {
            let name = base(f.name.trim()).to_lowercase().replace('’', "'");
            if f.value.trim().is_empty() || NEVER.contains(&name.as_str()) {
                continue;
            }
            let when = read(&f.value, how);
            let expected = DATES.contains(&name.as_str()) || name.split(|c: char| !c.is_alphabetic()).any(|w| SAY_DATE.contains(&w));
            // elsewhere, « 2019 » may count anything: only a whole date is one
            if expected || when.is_some_and(|w| w.day.is_some()) {
                all.push((when, moment(i.uuid, Some(f.name.clone()), f.value.clone(), when)));
            }
        }
    }
    all.sort_by_key(|(w, _)| w.map_or((true, 0, 0, 0, 0), |w| (false, w.year, w.month.unwrap_or(0), w.day.unwrap_or(0), w.minutes)));
    all.into_iter().map(|(_, m)| m).collect()
}

fn moment(item: Uuid, field: Option<String>, value: String, w: Option<When>) -> Moment {
    Moment { item, field, value, year: w.map(|w| w.year), month: w.and_then(|w| w.month), day: w.and_then(|w| w.day), unsure: w.is_some_and(|w| w.unsure) }
}

impl Vault {
    /// The dates of a project, the oldest first, then those that were not understood.
    pub fn timeline(&mut self, inv: Uuid, how: Reading) -> Result<Vec<Moment>> {
        Ok(moments(&self.items(inv)?, how))
    }
}

#[cfg(test)]
mod tests {
    use super::{read, Reading};

    fn day_first(v: &str) -> Option<(i32, u32, u32)> {
        read(v, Reading::default()).map(|w| (w.year, w.month.unwrap_or(0), w.day.unwrap_or(0)))
    }

    #[test]
    fn dates_as_people_write_them() {
        for v in [
            "2021-06-15", "2021/6/15", "15/06/2021", "06/15/2021", "15.06.2021", "15-6-2021", "20210615", "15 juin 2021", "Le 15 Juin 2021", "mardi 15 juin 2021",
            "June 15, 2021", "Jun 15th, 2021", "15 jun. 2021", "15. Juni 2021", "15 de junio de 2021", "15 de junho de 2021", "15 Haziran 2021", "15 июня 2021 г.",
            "2021年6月15日", "١٥/٠٦/٢٠٢١", "15 يونيو 2021", "۱۵ ژوئن ۲۰۲۱", "2021-06-15T14:30:05.123Z", "2021-06-15 14:30:05+02:00", "Tue, 15 Jun 2021 10:00:00 GMT",
            "Tue Jun 15 10:00:00 +0000 2021", "6/15/2021 2:30 PM",
        ] {
            assert_eq!(day_first(v), Some((2021, 6, 15)), "{v}");
        }
        for v in ["2021-06", "06/2021", "juin 2021", "Juin 2021", "June 2021", "2021年6月"] {
            assert_eq!(day_first(v), Some((2021, 6, 0)), "{v}");
        }
        assert_eq!(day_first(" 2019 "), Some((2019, 0, 0)));
        for (v, m) in [("août 2020", 8), ("aou\u{302}t 2020", 8), ("févr. 2020", 2), ("Şubat 2020", 2), ("März 2020", 3), ("sept. 2020", 9), ("déc 2020", 12), ("Dez 2020", 12), ("1er mai 2020", 5)] {
            assert_eq!(day_first(v).map(|d| (d.0, d.1)), Some((2020, m)), "{v}");
        }
    }

    #[test]
    fn what_is_not_sure_is_not_guessed() {
        for v in [
            "été dernier", "vers 2019", "2019 ?", "2019-2021", "15 juin", "15/06", "15/06/21", "31/02/2021", "2021-13-01", "juin", "", "?", "192.168.1.1", "1.2.3", "12", "99999",
            "2021-06-15 25:00", "-2019", "2019-", "jui 2021", "0612345678", "2021-06-15 2021-07-01",
        ] {
            assert_eq!(day_first(v), None, "{v}");
        }
        // one of the Hegira, for who may write one
        assert_eq!(day_first("1400"), Some((1400, 0, 0)));
        assert!(read("1400/03/25", Reading { other_calendar: true, ..Default::default() }).is_none());
    }

    #[test]
    fn the_day_or_the_month_first() {
        let us = Reading { month_first: true, ..Default::default() };
        let (a, b) = (read("03/04/2021", Reading::default()).unwrap(), read("03/04/2021", us).unwrap());
        assert_eq!((a.month, a.day, a.unsure), (Some(4), Some(3), true));
        assert_eq!((b.month, b.day, b.unsure), (Some(3), Some(4), true));
        // only one way to read these
        for v in ["13/04/2021", "04/13/2021", "04/04/2021", "3.4.2021", "2021-04-03"] {
            assert!(!read(v, us).unwrap().unsure, "{v}");
        }
        assert_eq!(read("3.4.2021", us).unwrap().month, Some(4));
        let at = |v| read(v, us).unwrap().minutes;
        assert_eq!((at("6/15/2021 2:30 PM"), at("6/15/2021 12:05 am"), at("2021-06-15 14:30"), at("2021-06-15 00:10")), (870, 5, 870, 10));
    }
}
