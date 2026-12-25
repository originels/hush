//! What a project knows of dates, in order. They are read in the details of its cards, as people wrote them:
//! « 2019 », « juin 2021 », « 15/06/2021 14:30 UTC+2 », « vers 2019 », « 2019 – 2021 », « depuis 2021 ».
//! What is not understood is told as it is, never guessed.

use chrono::{Datelike, Duration, Months, NaiveDate, NaiveDateTime, Timelike};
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

/// A date as it is shown: of an hour written with its time zone, the one it was in UTC.
#[derive(Debug, Clone, Copy, PartialEq, Serialize)]
pub struct Part {
    pub year: i32,
    pub month: Option<u32>,
    pub day: Option<u32>,
    pub hour: Option<u32>,
    pub minute: Option<u32>,
    pub second: Option<u32>,
    /// The time zone that was written, in minutes from UTC. None: it is not known, and the hour is as written.
    pub zone: Option<i32>,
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
    pub hour: Option<u32>,
    pub minute: Option<u32>,
    pub second: Option<u32>,
    pub zone: Option<i32>,
    /// The day and the month could be the other way round.
    pub unsure: bool,
    /// « vers 2019 », « 2019 ? »
    pub about: bool,
    /// It lasts: « 2019 – 2021 », « depuis 2019 », « jusqu'en 2021 ».
    pub period: bool,
    /// The last date of a period that has two.
    pub to: Option<Part>,
    /// The detail that last date is in, and how it was written there, when it is not in the same one.
    pub until: Option<(String, String)>,
    /// All that it covers, in seconds since 1970, the end left out: « 2019 » is the whole year, and « vers 2019 »
    /// half of one more on each side. An hour without a time zone counts as UTC. A period without a start
    /// or without an end has none.
    pub start: Option<i64>,
    pub end: Option<i64>,
}

/// One date, as it was written.
#[derive(Debug, Clone, Copy, PartialEq)]
struct When {
    year: i32,
    month: Option<u32>,
    day: Option<u32>,
    clock: Option<Clock>,
    unsure: bool,
}

#[derive(Debug, Clone, Copy, PartialEq)]
struct Clock {
    hour: u32,
    minute: Option<u32>,
    second: Option<u32>,
    zone: Option<i32>,
}

impl When {
    /// The first second it covers, and the one after the last. None: there is no such day.
    fn covers(&self) -> Option<(NaiveDateTime, NaiveDateTime)> {
        let first = NaiveDate::from_ymd_opt(self.year, self.month.unwrap_or(1), self.day.unwrap_or(1))?.and_hms_opt(0, 0, 0)?;
        let Some(c) = self.clock else {
            let end = match (self.month, self.day) {
                (_, Some(_)) => first.checked_add_signed(Duration::days(1))?,
                (Some(_), None) => first.checked_add_months(Months::new(1))?,
                _ => first.checked_add_months(Months::new(12))?,
            };
            return Some((first, end));
        };
        let start = first.date().and_hms_opt(c.hour, c.minute.unwrap_or(0), c.second.unwrap_or(0))? - Duration::minutes(c.zone.unwrap_or(0) as i64);
        let lasts = if c.second.is_some() { 1 } else if c.minute.is_some() { 60 } else { 3600 };
        Some((start, start + Duration::seconds(lasts)))
    }

    fn part(&self) -> Part {
        let whole = Part { year: self.year, month: self.month, day: self.day, hour: None, minute: None, second: None, zone: None };
        let (Some(c), Some((t, _))) = (self.clock, self.covers()) else { return whole };
        Part {
            year: t.year(),
            month: Some(t.month()),
            day: Some(t.day()),
            hour: Some(t.hour()),
            // half an hour away from UTC, « 14 h » starts at half past
            minute: c.minute.map(|_| t.minute()).or((t.minute() != 0).then(|| t.minute())),
            second: c.second,
            zone: c.zone,
        }
    }
}

/// What a detail says: a date, or a period between two of them, or since or until one.
#[derive(Debug, Clone, Copy, PartialEq)]
struct Said {
    from: Option<When>,
    to: Option<When>,
    period: bool,
    about: bool,
}

impl Said {
    fn one(w: When, about: bool) -> Self {
        Self { from: Some(w), to: None, period: false, about }
    }

    /// The date it is put at: its first one, or its last one when it has no other.
    fn at(&self) -> Option<When> {
        self.from.or(self.to)
    }

    fn covers(&self) -> (Option<i64>, Option<i64>) {
        let of = |w: Option<When>| w.and_then(|w| w.covers()).map(|(a, b)| {
            let more = if self.about { (b - a).num_seconds() / 2 } else { 0 };
            (a.and_utc().timestamp() - more, b.and_utc().timestamp() + more)
        });
        let last = if self.period { self.to } else { self.from };
        (of(self.from).map(|x| x.0), of(last).map(|x| x.1))
    }
}

/// The details of the catalog that hold a date (DetailFields.swift).
const DATES: [&str; 10] = [
    "date", "date de naissance", "date de décès", "date de création", "date d'expiration", "première apparition", "dernière apparition",
    "dernière connexion", "délivré le", "modifié le",
];
/// These may look like a date without being one.
const NEVER: [&str; 9] = [
    "mot de passe", "identifiant", "numéro du document", "pseudo", "nom affiché", "source", "étiquettes", "code postal",
    // when it was found is not when it happened
    "trouvé le",
];
/// In a name someone made up, these say that a date follows.
const SAY_DATE: [&str; 18] = [
    "date", "fecha", "datum", "дата", "tarih", "tarihi", "تاريخ", "تاریخ", "période", "period", "periodo", "período", "zeitraum", "dönem", "период", "فترة", "دوره",
    "期间",
];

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
const AROUND: &str = " le de del du of the er st nd rd th den г год года году в a as at um las los en in im t 年 月 日 号 م سال عام سنة yili yilinda \
    monday tuesday wednesday thursday friday saturday sunday mon tue wed thu fri sat sun \
    lundi mardi mercredi jeudi vendredi samedi dimanche lunes martes miercoles jueves viernes sabado domingo \
    montag dienstag mittwoch donnerstag freitag samstag sonntag ";
/// The date is not exact, wherever these are written.
const ABOUT: &str = " vers environ env environs alentours aux ca circa about around approximately approx roughly hacia alrededor aproximadamente cerca volta por \
    etwa ungefahr gegen rund yaklasik tahminen civari civarinda около примерно приблизительно حوالي نحو تقريبا حدود حدودا حوالی تقریبا ";
/// The same, written against the date.
const ABOUT_HAN: [&str; 6] = ["大约", "大概", "约", "左右", "前后", "≈"];
/// These start a period that has no end.
const SINCE: [&str; 17] =
    ["depuis", "a partir de", "a partir du", "des", "since", "from", "starting", "desde", "seit", "ab", "с", "начиная с", "منذ", "من", "از", "自从", "自"];
/// These end one that has no start.
const UNTIL: [&str; 17] =
    ["jusqu'a", "jusqu'au", "jusqu'en", "until", "till", "up to", "hasta", "ate", "bis", "bis zum", "до", "по", "حتى", "تا", "截至", "直到", "截止"];
/// The same, after the date.
const SINCE_AFTER: [&str; 8] = ["den beri", "dan beri", "ten beri", "tan beri", "den itibaren", "dan itibaren", "以来", "起"];
const UNTIL_AFTER: [&str; 5] = ["e kadar", "a kadar", "ye kadar", "ya kadar", "为止"];
/// What may come before the first date of a period, and mean nothing without a second one.
const FROM: [&str; 11] = ["from", "desde", "von", "vom", "с", "من", "از", "从", "自", "between", "entre"];
/// Two dates are a period « between … and … » only.
const BETWEEN: [&str; 6] = ["entre", "between", "zwischen", "между", "بين", "بین"];
const AND: [&str; 9] = [" et ", " and ", " y ", " e ", " und ", " и ", " و", " ile ", "和"];
/// Between the two dates of a period, those that could be anything else last.
const TO: [&str; 30] = [
    "–", "—", "→", "->", " - ", "..", "~", "至", "到", " to ", " until ", " till ", " through ", " jusqu'a ", " jusqu'au ", " jusqu'en ", " au ", " al ", " ao ", " hasta ",
    " ate ", " bis zum ", " bis ", " по ", " до ", " إلى ", " الى ", " حتى ", " تا ", " a ",
];
/// Turkish says it with the end of the words: « 2019'dan 2021'e kadar ».
const TO_TURKISH: [&str; 4] = [" den ", " dan ", " ten ", " tan "];
/// A period that ends with one of these is not over.
const NOW: [&str; 32] = [
    "aujourd'hui", "maintenant", "ce jour", "present", "the present", "now", "today", "hoy", "ahora", "la actualidad", "actualidad", "presente", "el presente", "o presente",
    "hoje", "agora", "heute", "jetzt", "bugun", "gunumuz", "simdi", "настоящее время", "сейчас", "сегодня", "الآن", "الان", "اليوم", "اکنون", "کنون", "امروز", "今", "现在",
];
/// Time zones that have one meaning. « CST » is in America or in China: it is not guessed.
const ZONES: [(&str, i32); 21] = [
    ("utc", 0), ("gmt", 0), ("z", 0), ("wet", 0), ("west", 60), ("cet", 60), ("cest", 120), ("mez", 60), ("mesz", 120), ("eet", 120), ("eest", 180), ("msk", 180), ("мск", 180),
    ("trt", 180), ("jst", 540), ("est", -300), ("edt", -240), ("mdt", -360), ("pst", -480), ("pdt", -420), ("brt", -180),
];

/// In lower case, without accents, with the digits of everywhere written alike.
fn simple(s: &str) -> String {
    s.to_lowercase()
        .chars()
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c) && !('\u{64b}'..='\u{652}').contains(c))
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
            ',' | '،' | '，' | '(' | ')' | '（' | '）' | '\u{200e}' | '\u{200f}' | '\u{a0}' | '\u{202f}' => ' ',
            '：' => ':',
            '？' | '؟' => '?',
            '～' | '〜' => '~',
            '’' => '\'',
            // the minus sign of « UTC−3 »
            '\u{2212}' | '\u{2010}' | '\u{2011}' => '-',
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

/// « +2 », « +0200 » or « +02:00 », in minutes.
fn offset(s: &str) -> Option<i32> {
    let (sign, rest) = match s.split_at_checked(1)? {
        ("+", r) => (1, r),
        ("-", r) => (-1, r),
        _ => return None,
    };
    let (h, m) = match rest.split_once(':') {
        Some((h, m)) if m.len() == 2 => (h, m),
        None if rest.len() == 4 && rest.is_ascii() => rest.split_at(2),
        None => (rest, "0"),
        _ => return None,
    };
    if !(1..=2).contains(&h.len()) || !(h.to_string() + m).bytes().all(|c| c.is_ascii_digit()) {
        return None;
    }
    let (h, m) = (h.parse::<i32>().ok()?, m.parse::<i32>().ok()?);
    (h * 60 + m <= 14 * 60 && m < 60).then_some(sign * (h * 60 + m))
}

/// « CEST », « UTC+2 » or « +02:00 », in minutes from UTC.
fn zone(word: &str) -> Option<i32> {
    ZONES.iter().find(|z| z.0 == word).map(|z| z.1).or_else(|| offset(word.strip_prefix("utc").or(word.strip_prefix("gmt")).unwrap_or(word)))
}

/// « 14:30 », « 14:30:05.123Z », « 14:30+02:00 », or « 14: » for the whole hour.
fn time(word: &str) -> Option<Clock> {
    let end = word.find(|c: char| !(c.is_ascii_digit() || c == ':' || c == '.')).unwrap_or(word.len());
    let zone = if end < word.len() { Some(zone(&word[end..])?) } else { None };
    let mut parts = word[..end].split(':');
    let two = |s: &str| (s.len() <= 2).then(|| s.parse::<u32>().ok()).flatten();
    let hour = two(parts.next()?)?;
    let minute = match parts.next()? {
        "" => None,
        m => Some(two(m)?),
    };
    let second = match parts.next() {
        None => None,
        Some(s) => {
            let (s, part) = s.split_once('.').unwrap_or((s, ""));
            // the second added to some years is the last one
            Some(two(s).filter(|s| *s < 61 && minute.is_some() && part.bytes().all(|c| c.is_ascii_digit()))?.min(59))
        }
    };
    (hour < 24 && minute.unwrap_or(0) < 60 && parts.next().is_none()).then_some(Clock { hour, minute, second, zone })
}

/// Hours are written « 14:30 » everywhere, or « 14: » alone, and the halves of a day « am » and « pm ».
fn hours(text: &str) -> String {
    let mut text = format!(" {text} ");
    for (from, to) in [
        ("a. m.", "am"), ("p. m.", "pm"), ("a.m.", "am"), ("p.m.", "pm"), (" oo ", " am "), (" os ", " pm "), ("上午", " am "), ("下午", " pm "), ("晚上", " pm "),
        ("قبل از ظهر", "am"), ("بعد از ظهر", "pm"), ("ق.ظ", "am"), ("ب.ظ", "pm"), ("صباحا", "am"), ("مساء", "pm"),
    ] {
        text = text.replace(from, to);
    }
    let c: Vec<char> = text.chars().collect();
    let digits = |i: usize| c[i..].iter().take_while(|c| c.is_ascii_digit()).count();
    let blank = |i: usize| i + c[i..].iter().take_while(|c| **c == ' ').count();
    // the length of a unit at this place: a letter must not start a word
    let unit = |i: usize, names: &[&str]| {
        names.iter().map(|n| n.chars().collect::<Vec<_>>()).find(|n| c[i..].starts_with(n) && (n[0] as u32 > 0x2e80 || !c.get(i + n.len()).is_some_and(|c| c.is_alphabetic()))).map(|n| n.len())
    };
    let (mut out, mut i) = (String::new(), 0);
    while i < c.len() {
        let n = digits(i);
        if n == 0 {
            out.push(c[i]);
            i += 1;
            continue;
        }
        let number = |i: usize, n: usize| c[i..i + n].iter().collect::<String>();
        let at = blank(i + n);
        let marker = if n <= 2 && !matches!(out.chars().last(), Some('.' | '/' | '-' | ':')) { unit(at, &["heures", "h", "ч", "时", "時", "点", "點"]) } else { None };
        let Some(len) = marker else {
            out += &number(i, n);
            i += n;
            continue;
        };
        out += &format!(" {}:", number(i, n));
        i = at + len;
        for names in [["min", "мин", "分"], ["sec", "сек", "秒"]] {
            let (from, first) = (blank(i), names[0] == "min");
            let n = digits(from);
            let after = blank(from + n);
            let named = unit(after, &names);
            // « 14 h 30 », but not the year of « 14 h 2021 »
            if !(1..=2).contains(&n) || named.is_none() && (!first || c.get(from + n).is_some_and(|c| !" +-zu".contains(*c))) {
                break;
            }
            out += &format!("{}{}", if first { "" } else { ":" }, number(from, n));
            i = named.map_or(from + n, |l| after + l);
        }
        if !matches!(c.get(i), Some('+' | '-' | 'z')) {
            out.push(' ');
        }
    }
    // « 14.30 Uhr », « 3 pm », and the Arabic halves of a day
    let mut words: Vec<String> = vec![];
    for w in out.split_whitespace() {
        let half = ["am", "pm"].into_iter().find_map(|h| w.strip_suffix(h).filter(|n| n.starts_with(|c: char| c.is_ascii_digit())).map(|n| (n, h)));
        let (n, w) = half.map_or((None, w), |(n, h)| (Some(n), h));
        words.extend(n.map(String::from));
        let last = words.last_mut().filter(|l| l.starts_with(|c: char| c.is_ascii_digit()));
        match (w, last) {
            ("uhr" | "am" | "pm", Some(l)) if l.split('.').all(|n| n.len() <= 2) && !l.contains(':') => {
                *l = if l.contains('.') { l.replace('.', ":") } else { format!("{l}:") };
                if w != "uhr" {
                    words.push(w.into());
                }
            }
            ("uhr", Some(l)) if l.contains(':') => {}
            ("ص", Some(l)) if l.contains(':') => words.push("am".into()),
            ("م", Some(l)) if l.contains(':') => words.push("pm".into()),
            _ => words.push(w.into()),
        }
    }
    words.join(" ")
}

/// One date alone, in a text already made simple.
fn read(text: &str, how: Reading) -> Option<When> {
    let (mut numbers, mut named, mut clock, mut place, mut late, mut dots) = (vec![], None, None::<Clock>, None, None, true);
    for word in text.split_whitespace() {
        if let Some(z) = zone(word).filter(|_| clock.is_some() || !word.starts_with(['+', '-'])) {
            // « UTC +2 »
            if place.is_some_and(|p| p != 0) {
                return None;
            }
            place = Some(z);
            continue;
        }
        if word.contains(':') {
            if clock.is_some() {
                return None;
            }
            let c = time(word)?;
            place = c.zone.or(place);
            clock = Some(c);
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
    let clock = match (clock, late) {
        // an hour of an unknown day, or half of a day alone
        (Some(_), _) if day.is_none() => return None,
        (None, Some(_)) => return None,
        (c, late) => c.map(|c| Clock { hour: late.map_or(c.hour, |pm| c.hour % 12 + if pm { 12 } else { 0 }), zone: place, ..c }),
    };
    let when = When { year: year as i32, month, day, clock, unsure };
    when.covers()?;
    Some(when)
}

/// Takes « vers » or « ? » out of a text, and tells if there was one.
fn about(text: &str) -> (String, bool) {
    let (mut text, mut found) = (text.trim().to_string(), false);
    for w in ABOUT_HAN {
        if text.contains(w) {
            text = text.replace(w, " ");
            found = true;
        }
    }
    if let Some(t) = text.strip_suffix('?').or(text.strip_prefix('~')) {
        text = t.into();
        found = true;
    }
    let all = text.split_whitespace().count();
    let words: Vec<&str> = text
        .split_whitespace()
        .enumerate()
        // in German, « um 2019 » is about, and « um 14:30 » is not
        .filter(|(n, w)| !(ABOUT.contains(&format!(" {} ", w.trim_end_matches('.'))) || *n == 0 && all > 1 && matches!(*w, "um" | "c." | "c")))
        .map(|(_, w)| w)
        .collect();
    (words.join(" "), found || words.len() < all)
}

/// What comes after one of these words, or right after one of these signs.
fn after<'a>(text: &'a str, words: &[&str]) -> Option<&'a str> {
    // « a partir de » before « a »
    words.iter().filter_map(|w| text.strip_prefix(w).filter(|r| r.starts_with(' ') || !w.is_ascii() && w.starts_with(han))).min_by_key(|r| r.len()).map(str::trim)
}

fn before<'a>(text: &'a str, words: &[&str]) -> Option<&'a str> {
    words.iter().filter_map(|w| text.strip_suffix(w).filter(|r| r.ends_with(' ') || w.starts_with(han))).min_by_key(|r| r.len()).map(str::trim)
}

fn han(c: char) -> bool {
    ('\u{4e00}'..='\u{9fff}').contains(&c)
}

/// The date or the period a detail says.
fn said(value: &str, how: Reading) -> Option<Said> {
    if value.chars().count() > 100 {
        return None;
    }
    let mut text = simple(value.trim());
    // « 2021-06-15T14:30 », once or twice
    let dated = |s: &[u8]| s.iter().all(|b| b.is_ascii_digit() || *b == b'-');
    for i in (10..text.len()).filter(|i| text.as_bytes()[*i] == b't' && dated(&text.as_bytes()[i - 10..*i])).collect::<Vec<_>>() {
        text.replace_range(i..i + 1, " ");
    }
    // « 2019'dan »
    let mut whole = String::new();
    for c in text.chars() {
        whole.push(if c == '\'' && whole.ends_with(|c: char| c.is_ascii_digit()) { ' ' } else { c });
    }
    let text = hours(&whole);
    let one = |t: &str| {
        let (t, about) = about(t);
        read(&t, how).map(|w| (w, about))
    };
    if let Some((w, about)) = one(&text) {
        return Some(Said::one(w, about));
    }
    if let Some((w, about)) = after(&text, &SINCE).and_then(one).or_else(|| before(after(&text, &["自从", "自", "从"]).unwrap_or(&text), &SINCE_AFTER).and_then(one)) {
        return Some(Said { from: Some(w), to: None, period: true, about });
    }
    if let Some((w, about)) = after(&text, &UNTIL).and_then(one).or_else(|| before(&text, &UNTIL_AFTER).and_then(one)) {
        return Some(Said { from: None, to: Some(w), period: true, about });
    }
    let inside = before(&text, &["arasi", "arasinda"]);
    let (text, between) = match after(&text, &BETWEEN) {
        Some(t) => (t, true),
        None => (after(&text, &FROM).unwrap_or(inside.unwrap_or(&text)), inside.is_some()),
    };
    let ways = AND.iter().filter(|_| between).chain(&TO).chain(&TO_TURKISH);
    ways.chain(&["-", "/"]).find_map(|sep| text.match_indices(sep).find_map(|(i, _)| two(&text[..i], &text[i + sep.len()..], *sep == "/", how)))
}

/// The period between these two dates.
fn two(first: &str, last: &str, strict: bool, how: Reading) -> Option<Said> {
    let ((a, x), (b, y)) = (about(first), about(last));
    // « 2019-03/2021-06 »: with a slash, only as a norm writes it
    if strict && !(a.len() >= 4 && b.len() >= 4 && [&a, &b].iter().all(|t| t.bytes().take(4).all(|c| c.is_ascii_digit()))) {
        return None;
    }
    let b = ["e kadar", "a kadar", "ye kadar", "ya kadar", " e", " a", " ye", " ya"].iter().find_map(|e| b.strip_suffix(e)).unwrap_or(&b).trim();
    if let Some(w) = read(&a, how).filter(|_| NOW.contains(&b)) {
        return Some(Said { from: Some(w), to: None, period: true, about: x });
    }
    let (mut from, mut to) = match (read(&a, how), read(b, how)) {
        (Some(from), Some(to)) => (from, to),
        // « 15 juin 2021, 14:30 – 16:00 »
        (Some(from), None) if from.clock.is_some() => {
            let words: Vec<&str> = b.split(' ').collect();
            if !words[0].contains(':') {
                return None;
            }
            (from, read(&format!("{:04}-{:02}-{:02} {b}", from.year, from.month?, from.day?), how)?)
        }
        // « 12 – 15 juin 2021 », « juin – août 2021 »
        (None, Some(to)) if !a.contains([':', '/']) => {
            let day = a.split(' ').filter(|w| !AROUND.contains(&format!(" {w} "))).collect::<Vec<_>>().join(" ");
            let day = day.trim_end_matches('.');
            if day.is_empty() {
                return None;
            }
            let from = match day.parse::<u32>() {
                Ok(_) if day.len() <= 2 && to.day.is_some() && b.contains(|c: char| c.is_alphabetic()) => When { day: day.parse().ok(), ..to },
                Err(_) => read(&format!("{a} {:04}", to.year), how)?,
                _ => return None,
            };
            if to.clock.is_some() || from.day.is_some() != to.day.is_some() {
                return None;
            }
            (from, to)
        }
        _ => return None,
    };
    // a time zone written once is the one of both
    if let (Some(a), Some(b)) = (&mut from.clock, &mut to.clock) {
        (a.zone, b.zone) = (a.zone.or(b.zone), b.zone.or(a.zone));
    }
    let (start, end) = (from.covers()?, to.covers()?);
    (start.0 <= end.0).then_some(Said { from: Some(from), to: Some(to), period: true, about: x || y })
}

/// « Date #2 » is another « Date ».
pub(super) fn base(name: &str) -> &str {
    match name.rsplit_once(" #") {
        Some((b, n)) if !b.is_empty() && !n.is_empty() && n.bytes().all(|c| c.is_ascii_digit()) => b,
        _ => name,
    }
}

/// Whether a detail is there to hold a date, by its name. None: it never does, whatever it looks like.
fn expects(name: &str) -> Option<bool> {
    let name = base(name.trim()).to_lowercase().replace('’', "'");
    if NEVER.contains(&name.as_str()) {
        return None;
    }
    Some(DATES.contains(&name.as_str()) || name.split(|c: char| !c.is_alphabetic()).any(|w| SAY_DATE.contains(&w)))
}

/// What the timeline will understand of a detail being written. None: it is not there to hold a date.
pub fn read_date(name: &str, value: &str, how: Reading) -> Option<Moment> {
    (expects(name) == Some(true)).then(|| moment(Uuid::nil(), Some(name.into()), value.into(), said(value, how)))
}

/// The dates of these cards, the oldest first, then those that were not understood.
fn moments(items: &[Item], how: Reading) -> Vec<Moment> {
    let mut all: Vec<(Option<Said>, Moment)> = vec![];
    for i in items {
        if let Some(d) = i.date {
            let clock = Clock { hour: d.hour(), minute: Some(d.minute()), second: Some(d.second()), zone: Some(0) };
            let w = Said::one(When { year: d.year(), month: Some(d.month()), day: Some(d.day()), clock: Some(clock), unsure: false }, false);
            all.push((Some(w), moment(i.uuid, None, d.to_rfc3339(), Some(w))));
        }
        for f in &i.fields {
            let Some(expected) = expects(&f.name) else { continue };
            if f.value.trim().is_empty() {
                continue;
            }
            let said = said(&f.value, how);
            // elsewhere, « 2019 » or « 1000 – 2000 » may count anything: only whole dates are
            if expected || said.is_some_and(|s| [s.from, s.to].iter().flatten().all(|w| w.day.is_some())) {
                all.push((said, moment(i.uuid, Some(f.name.clone()), f.value.clone(), said)));
            }
        }
    }
    // the first and the last time something was seen are the two ends of one period
    for i in items {
        let of = |all: &[(Option<Said>, Moment)], name: &str| {
            all.iter().position(|(s, m)| m.item == i.uuid && s.is_some_and(|s| !s.period) && m.field.as_ref().is_some_and(|f| f.trim().to_lowercase() == name))
        };
        let (Some(a), Some(b)) = (of(&all, "première apparition"), of(&all, "dernière apparition")) else { continue };
        let (Some(first), Some(last)) = (all[a].0, all[b].0) else { continue };
        let both = Said { from: first.from, to: last.from, period: true, about: first.about || last.about };
        if both.covers().0 > both.covers().1 || both.from.and_then(|w| w.covers()).map(|w| w.0) > both.to.and_then(|w| w.covers()).map(|w| w.0) {
            continue;
        }
        let (field, value) = (all[b].1.field.clone().unwrap_or_default(), all[b].1.value.clone());
        let m = moment(i.uuid, all[a].1.field.clone(), all[a].1.value.clone(), Some(both));
        all[a] = (Some(both), Moment { until: Some((field, value)), ..m });
        all.remove(b);
    }
    // of two that start together, the one that says less comes first: « 2019 », then « janvier 2019 »
    all.sort_by_key(|(s, _)| s.and_then(|s| s.at()).and_then(|w| w.covers()).map_or((true, 0, 0), |(a, b)| (false, a.and_utc().timestamp(), -b.and_utc().timestamp())));
    all.into_iter().map(|(_, m)| m).collect()
}

fn moment(item: Uuid, field: Option<String>, value: String, said: Option<Said>) -> Moment {
    let at = said.and_then(|s| s.at()).map(|w| w.part());
    let (start, end) = said.map_or((None, None), |s| s.covers());
    Moment {
        item,
        field,
        value,
        year: at.map(|p| p.year),
        month: at.and_then(|p| p.month),
        day: at.and_then(|p| p.day),
        hour: at.and_then(|p| p.hour),
        minute: at.and_then(|p| p.minute),
        second: at.and_then(|p| p.second),
        zone: at.and_then(|p| p.zone),
        unsure: said.is_some_and(|s| [s.from, s.to].iter().flatten().any(|w| w.unsure)),
        about: said.is_some_and(|s| s.about),
        period: said.is_some_and(|s| s.period),
        to: said.filter(|s| s.from.is_some()).and_then(|s| s.to).map(|w| w.part()),
        until: None,
        start,
        end,
    }
}

impl Vault {
    /// The dates of a project, the oldest first, then those that were not understood.
    pub fn timeline(&mut self, inv: Uuid, how: Reading) -> Result<Vec<Moment>> {
        Ok(moments(&self.items(inv)?, how))
    }
}

#[cfg(test)]
mod tests {
    /// The window of a card shows ways to write a date: Hush understands each of them, in each language.
    #[test]
    fn the_examples_shown_are_understood() {
        const KEY: &str = "Tu peux écrire « 15 juin 2021, 14:30 », « 2019 – 2021 », « depuis 2019 » ou « vers 2019 ».";
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../../../i18n");
        let mut all = vec![("fr".to_string(), KEY.to_string())];
        for code in ["en", "es", "pt-BR", "ru", "ar", "fa", "zh-Hans", "de", "tr"] {
            let texts: serde_json::Value = serde_json::from_str(&std::fs::read_to_string(dir.join(format!("{code}.json"))).unwrap()).unwrap();
            all.push((code.into(), texts[KEY].as_str().unwrap().into()));
        }
        for (code, text) in all {
            // between the quotes of that language, « », “ ”, „ “ or 「 」
            let marks: Vec<&str> = text.split(['«', '»', '“', '”', '„', '"', '「', '」']).collect();
            let found: Vec<_> = marks.iter().skip(1).step_by(2).map(|x| x.trim()).collect();
            let how = Reading { month_first: code == "en", other_calendar: code == "ar" || code == "fa" };
            let [exact, period, since, about] = found[..] else { panic!("{code}: {found:?}") };
            let read = |s| super::read_date("Date", s, how).unwrap();
            let e = read(exact);
            assert_eq!((e.year, e.month, e.day, e.hour, e.minute, e.period, e.about), (Some(2021), Some(6), Some(15), Some(14), Some(30), false, false), "{code}: {exact}");
            let p = read(period);
            assert_eq!((p.year, p.to.map(|t| t.year), p.period), (Some(2019), Some(2021), true), "{code}: {period}");
            let s = read(since);
            assert_eq!((s.year, s.period, s.end), (Some(2019), true, None), "{code}: {since}");
            let a = read(about);
            assert_eq!((a.year, a.about, a.period), (Some(2019), true, false), "{code}: {about}");
        }
    }

    #[test]
    fn only_the_details_made_for_a_date_are_read_while_written() {
        let how = Reading::default();
        assert!(super::read_date("Pseudo", "2019", how).is_none());
        assert!(super::read_date("Trouvé le", "15/06/2021", how).is_none());
        assert_eq!(super::read_date("Date", "", how).unwrap().year, None);
        assert_eq!(super::read_date("Date #2", "2019", how).unwrap().year, Some(2019));
        assert_eq!(super::read_date("Date", "l'été dernier", how).unwrap().year, None);
    }

    use super::{said, Reading, When};
    use chrono::DateTime;

    fn read(v: &str, how: Reading) -> Option<When> {
        said(v, how).filter(|s| !s.period && !s.about).and_then(|s| s.from)
    }

    fn day_first(v: &str) -> Option<(i32, u32, u32)> {
        read(v, Reading::default()).map(|w| (w.year, w.month.unwrap_or(0), w.day.unwrap_or(0)))
    }

    /// What a text covers, its end left out: « 2021-06-15T12:30 ».
    fn covers(v: &str) -> Option<(String, String)> {
        let say = |t: Option<i64>| t.map_or("…".into(), |t| DateTime::from_timestamp(t, 0).unwrap().format("%Y-%m-%dT%H:%M:%S").to_string().trim_end_matches(":00").trim_end_matches("T00").to_string());
        said(v, Reading::default()).map(|s| s.covers()).map(|(a, b)| (say(a), say(b)))
    }

    fn all_cover(texts: &[&str], from: &str, to: &str) {
        for v in texts {
            assert_eq!(covers(v), Some((from.into(), to.into())), "{v}");
        }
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
            "été dernier", "15 juin", "15/06", "15/06/21", "31/02/2021", "2021-13-01", "juin", "", "?", "192.168.1.1", "1.2.3", "12", "99999",
            "2021-06-15 25:00", "-2019", "2019-", "jui 2021", "0612345678", "2021-06-15 2021-07-01",
            // half of a period, one that ends before it starts, two dates that are not one
            "2021 – 2019", "2019 –", "– 2019", "vers", "depuis", "depuis toujours", "2019 et 2021", "2019 – 21", "2019-2021-2022", "été 2019 – 2021", "avant 2019", "15 juin 2021 22:00 – 02:00",
            // an hour without its day, a time zone that is two of them
            "14:30", "juin 2021 14:30", "2021-06-15 14:30 CST", "2021-06-15 14:30 UTC+25", "2021-06-15 14:30 +02:75", "2021 pm", "2021-06-15 14:61",
        ] {
            assert_eq!(said(v, Reading::default()), None, "{v}");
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
    }

    #[test]
    fn hours_in_every_language() {
        all_cover(
            &[
                "15/06/2021 14:30", "15 juin 2021 à 14h30", "15 juin 2021, 14 h 30", "2021-06-15T14:30", "June 15, 2021 at 2:30 PM", "June 15, 2021 2:30pm", "15 de junio de 2021, 2:30 p. m.",
                "15 de junho de 2021 às 14h30", "15. Juni 2021 um 14:30 Uhr", "15.06.2021 14.30 Uhr", "15 Haziran 2021 14:30", "15 Haziran 2021 ÖS 2:30", "15 июня 2021 г. в 14:30",
                "15 июня 2021, 14 ч 30 мин", "15 يونيو 2021 2:30 م", "۱۵ ژوئن ۲۰۲۱ ۲:۳۰ ب.ظ", "2021年6月15日 14:30", "2021年6月15日14时30分", "2021年6月15日下午2点30分", "2021年6月15日 14：30",
            ],
            "2021-06-15T14:30", "2021-06-15T14:31",
        );
        all_cover(&["15 juin 2021 14h", "June 15, 2021 2 pm", "15. Juni 2021 14 Uhr", "2021年6月15日14点", "15 июня 2021 14 ч"], "2021-06-15T14", "2021-06-15T15");
        all_cover(&["2021-06-15 14:30:05", "2021-06-15T14:30:05.123", "2021年6月15日14时30分5秒"], "2021-06-15T14:30:05", "2021-06-15T14:30:06");
        all_cover(&["6/15/2021 12:05 am", "15 يونيو 2021 12:05 ص"], "2021-06-15T00:05", "2021-06-15T00:06");
    }

    #[test]
    fn hours_with_a_time_zone_are_told_in_utc() {
        all_cover(
            &[
                "15/06/2021 14:30 UTC+2", "15/06/2021 14:30 UTC +2", "15 juin 2021 14h30 CEST", "2021-06-15T14:30+02:00", "2021-06-15 14:30 +0200", "2021-06-15 12:30Z", "2021-06-15 12:30 GMT",
                "2021-06-15 09:30 UTC−3", "Tue Jun 15 08:30 EDT 2021", "15 июня 2021 15:30 МСК", "2021-06-15 18:00 UTC+5:30",
            ],
            "2021-06-15T12:30", "2021-06-15T12:31",
        );
        // the day before, in UTC
        let w = read("01/01/2021 00:30 UTC+2", Reading::default()).unwrap().part();
        assert_eq!((w.year, w.month, w.day, w.hour, w.minute, w.zone), (2020, Some(12), Some(31), Some(22), Some(30), Some(120)));
        // without one, the hour is as written and says so
        let w = read("01/01/2021 00:30", Reading::default()).unwrap().part();
        assert_eq!((w.year, w.hour, w.minute, w.zone), (2021, Some(0), Some(30), None));
    }

    #[test]
    fn about_a_date_in_every_language() {
        let all = [
            "vers 2019", "2019 ?", "2019?", "env. 2019", "aux environs de 2019", "~2019", "≈ 2019", "ca. 2019", "c. 2019", "around 2019", "about 2019", "hacia 2019", "alrededor de 2019",
            "por volta de 2019", "cerca de 2019", "um 2019", "etwa 2019", "ungefähr 2019", "yaklaşık 2019", "2019 civarı", "около 2019 года", "примерно 2019", "حوالي 2019", "تقريبًا 2019",
            "حدود ۲۰۱۹", "حوالی ۲۰۱۹", "大约2019年", "约2019年", "2019年左右",
        ];
        for v in all {
            assert!(said(v, Reading::default()).is_some_and(|s| s.about && !s.period), "{v}");
        }
        // half a year more on each side
        all_cover(&all, "2018-07-02T12", "2020-07-01T12");
        assert!(said("15 juin 2021 vers 14h30", Reading::default()).unwrap().about);
        assert!(!said("15.06.2021 um 14:30", Reading::default()).unwrap().about);
    }

    #[test]
    fn periods_in_every_language() {
        let all = [
            "2019 – 2021", "2019-2021", "2019 - 2021", "2019—2021", "2019 → 2021", "2019/2021", "de 2019 à 2021", "entre 2019 et 2021", "from 2019 to 2021", "between 2019 and 2021", "2019 to 2021",
            "de 2019 a 2021", "desde 2019 hasta 2021", "entre 2019 y 2021", "de 2019 até 2021", "entre 2019 e 2021", "von 2019 bis 2021", "zwischen 2019 und 2021", "2019 bis 2021",
            "2019'dan 2021'e kadar", "2019'dan 2021'e", "2019 ile 2021 arasında", "2019-2021 arası", "с 2019 по 2021", "с 2019 года до 2021 года", "между 2019 и 2021", "من 2019 إلى 2021", "بين 2019 و 2021",
            "بين 2019 و2021", "من ٢٠١٩ حتى ٢٠٢١", "از ۲۰۱۹ تا ۲۰۲۱", "بین ۲۰۱۹ و ۲۰۲۱", "2019年至2021年", "从2019年到2021年", "2019~2021",
        ];
        for v in all {
            assert!(said(v, Reading::default()).is_some_and(|s| s.period && !s.about), "{v}");
        }
        all_cover(&all, "2019-01-01", "2022-01-01");
        all_cover(
            &["septembre 2019 – mars 2022", "2019-09/2022-03", "09/2019-03/2022", "Sept 2019 to March 2022", "von September 2019 bis März 2022", "с сентября 2019 по март 2022", "2019年9月至2022年3月"],
            "2019-09-01", "2022-04-01",
        );
        all_cover(&["du 12 juin 2021 au 15 juin 2021", "12 – 15 juin 2021", "du 12 au 15 juin 2021", "vom 12. bis 15. Juni 2021", "12/06/2021 – 15/06/2021", "2021-06-12 - 2021-06-15"], "2021-06-12", "2021-06-16");
        all_cover(&["juin – août 2021", "June to August 2021"], "2021-06-01", "2021-09-01");
        all_cover(&["15 juin 2021, 14:30 – 16:00", "15 juin 2021 de 14h30 à 16h00", "2021-06-15T14:30/2021-06-15T16:00"], "2021-06-15T14:30", "2021-06-15T16:01");
        // the time zone of one is the one of the other
        all_cover(&["15 juin 2021, 14:30 – 16:00 UTC+2", "15 juin 2021, 14:30 UTC+2 – 16:00"], "2021-06-15T12:30", "2021-06-15T14:01");
        assert!(said("vers 2019 – 2021", Reading::default()).unwrap().about);
    }

    /// Whatever is written in a detail, it is read or it is not: nothing stops there.
    #[test]
    fn anything_can_be_written() {
        let bits = [
            "2019", "15", "06", "20210615", "juin", "–", "-", "/", ".", ":", " ", " ", "14:30", "14h", "h", "+02:00", "+", "utc", "z", "t", "pm", "a.m.", "م", "و", "至", "年", "时", "自", "起", "?", "~",
            "vers", "depuis", "de", "a", "entre", "et", "'", "'dan", "uhr", "é", "\u{301}", "\u{200f}", "😀", "9999", "0000", "99999999999", "…",
        ];
        let mut n = 7u64;
        for _ in 0..6_000 {
            let mut text = String::new();
            for _ in 0..n % 9 + 1 {
                n = n.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
                text += bits[(n >> 33) as usize % bits.len()];
            }
            if let Some(s) = said(&text, Reading::default()) {
                assert!(matches!(s.covers(), (a, b) if a.is_some() || b.is_some()) && s.at().is_some(), "{text}");
                if let (Some(a), Some(b)) = s.covers() {
                    assert!(a < b, "{text}");
                }
            }
        }
    }

    #[test]
    fn periods_without_an_end_or_a_start() {
        all_cover(
            &[
                "depuis 2021", "à partir de 2021", "dès 2021", "since 2021", "from 2021", "desde 2021", "a partir de 2021", "seit 2021", "ab 2021", "2021'den beri", "2021'den itibaren", "с 2021 года", "начиная с 2021",
                "منذ 2021", "منذ عام 2021", "از ۲۰۲۱", "از سال ۲۰۲۱", "自2021年以来", "2021年起", "2021年至今", "2021 – aujourd'hui", "2021 – present", "2021 to now", "2021 - heute", "2021 - hoy", "2021 – hoje",
                "2021 – bugün", "с 2021 по настоящее время", "من 2021 حتى الآن", "از ۲۰۲۱ تا کنون",
            ],
            "2021-01-01", "…",
        );
        all_cover(
            &["jusqu'en 2021", "jusqu’à 2021", "until 2021", "hasta 2021", "até 2021", "bis 2021", "2021'e kadar", "до 2021 года", "حتى 2021", "تا ۲۰۲۱", "截至2021年"],
            "…", "2022-01-01",
        );
        all_cover(&["depuis le 15 juin 2021 14:30 UTC+2"], "2021-06-15T12:30", "…");
    }
}
