use super::*;
use std::io::{BufRead, BufReader, Write};
use std::net::TcpListener;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};

fn street(n: u32) -> Piece {
    let line = |kind, name: &str, points: &[(i32, i32)]| Line { kind, name: name.into(), points: points.into() };
    Piece {
        lines: vec![line(Kind::Water, "", &[(-80, 0), (4176, 0), (9, 4176)]), line(Kind::Minor, &format!("Rua {n}"), &[(100, 100), (1100, 110), (2100, 100), (2100, 900)])],
        places: vec![Place { kind: Kind::Village, name: "Alfama".into(), x: 12, y: 4000 }],
        ..Piece::default()
    }
}

/// GitHub, as Hush sees it: an address that leads to another, which gives parts.
struct Fake {
    from: String,
    asked: Arc<AtomicUsize>,
    ended: Arc<AtomicBool>,
    file: Arc<Mutex<Vec<u8>>>,
}

fn fake(file: Vec<u8>) -> Fake {
    let l = TcpListener::bind("127.0.0.1:0").unwrap();
    let from = format!("http://{}/", l.local_addr().unwrap());
    let (asked, ended) = (Arc::new(AtomicUsize::new(0)), Arc::new(AtomicBool::new(false)));
    let file = Arc::new(Mutex::new(file));
    let (n, over, kept) = (asked.clone(), ended.clone(), file.clone());
    std::thread::spawn(move || {
        for s in l.incoming() {
            let (mut s, mut line, mut range) = (s.unwrap(), String::new(), None);
            let mut r = BufReader::new(s.try_clone().unwrap());
            r.read_line(&mut line).unwrap();
            loop {
                let mut h = String::new();
                r.read_line(&mut h).unwrap();
                if h.trim().is_empty() {
                    break;
                }
                if let Some(v) = h.to_lowercase().strip_prefix("range: bytes=") {
                    let (a, b) = v.trim().split_once('-').unwrap();
                    range = Some((a.parse::<usize>().unwrap(), b.parse::<usize>().unwrap()));
                }
            }
            n.fetch_add(1, Ordering::SeqCst);
            // another zone comes before
            let file = [b"other", &kept.lock().unwrap()[..]].concat();
            let path = line.split(' ').nth(1).unwrap();
            let zones = br#"{"date": "20261224", "zones": {"map-streets-1/pt-15-12": [[121, 98, 5]], "../x": [[1, 1, 0]]}}"#;
            let mut say = |head: &str, b: &[u8]| {
                let _ = write!(s, "HTTP/1.1 {head}\r\nContent-Length: {}\r\nConnection: close\r\n\r\n", b.len()).and_then(|()| s.write_all(b));
            };
            match (path, range) {
                ("/map-lists/zones.json" | "/map-lists/buildings.json", _) => say("200 OK", zones),
                ("/map-streets-1/pt-15-12.streets", _) => {
                    over.store(false, Ordering::SeqCst);
                    say("302 Found\r\nLocation: /signed", b"")
                }
                ("/signed", _) if over.load(Ordering::SeqCst) => say("403 Forbidden", b""),
                ("/signed", Some((a, b))) => say("206 Partial Content", &file[a.min(file.len())..(b + 1).min(file.len())]),
                _ => say("404 Not Found", b""),
            }
        }
    });
    Fake { from, asked, ended, file }
}

#[test]
fn a_piece_is_the_same_once_unpacked() {
    let p = street(1);
    let b = p.pack();
    assert_eq!(Piece::unpack(&b), Some(p));
    // cut or changed, it is nothing or another one, never a crash
    for n in 0..b.len() {
        assert_eq!(Piece::unpack(&b[..n]), None);
        for bit in 0..8 {
            let mut c = b.clone();
            c[n] ^= 1 << bit;
            if let Some(p) = Piece::unpack(&c) {
                p.labels();
            }
        }
    }
}

#[test]
fn a_name_is_on_the_straight_part_of_its_street() {
    let l = street(1).labels();
    assert_eq!(l.len(), 1);
    assert_eq!((l[0].x, l[0].y, l[0].angle, l[0].long), (1100.0, 100.0, 0.0, 2000.0));
    // read from left to right, whichever way the street goes
    let back = |points: Vec<(i32, i32)>| Piece { lines: vec![Line { kind: Kind::Major, name: "A".into(), points }], ..Piece::default() }.labels()[0].angle;
    assert_eq!(back(vec![(1000, 1000), (0, 0)]), back(vec![(0, 0), (1000, 1000)]));
    // the next piece writes it
    assert!(Piece { lines: vec![Line { kind: Kind::Major, name: "A".into(), points: vec![(4000, 5), (4300, 5)] }], ..Piece::default() }.labels().is_empty());
}

#[test]
fn only_what_is_in_sight_is_asked_for() {
    let f = fake(bind((121, 98), &LEVELS, |z, x, y| (z < 14 || x % 2 == 0).then(|| street(z * 1000 + x + y))));
    let s = Streets::new(&f.from);
    assert_eq!(f.asked.load(Ordering::SeqCst), 0);
    assert_eq!(s.covered(), Ok(vec![(121, 98)]));
    let (x, y) = (121 << 6, 98 << 6);
    // from outside of the zone to its second piece
    let r = s.row(14, y + 5, x - 1, x + 1).unwrap();
    assert_eq!(r, vec![None, Some(street(14000 + x + y + 5)), Some(Piece::default())]);
    // the zones, the first address, the start, the pieces
    assert_eq!(f.asked.load(Ordering::SeqCst), 4);
    assert_eq!(s.row(8, 98, 121, 121).unwrap(), vec![Some(street(8219))]);
    assert_eq!(s.row(14, y + 63, x + 62, x + 64).unwrap(), vec![Some(street(14000 + x + 62 + y + 63)), Some(Piece::default()), None]);
    assert_eq!(f.asked.load(Ordering::SeqCst), 6);
    // the address GitHub gave has ended: another one
    f.ended.store(true, Ordering::SeqCst);
    assert_eq!(s.row(10, 98 << 2, 121 << 2, 121 << 2).unwrap(), vec![Some(street(10000 + (121 << 2) + (98 << 2)))]);
    assert_eq!(f.asked.load(Ordering::SeqCst), 9);
    // nothing there, and nothing asked
    assert_eq!(s.row(14, 0, 0, 2).unwrap(), vec![None, None, None]);
    assert_eq!(f.asked.load(Ordering::SeqCst), 9);
    for bad in [(9, 0, 0, 0), (8, 256, 0, 0), (8, 0, 3, 2), (14, 0, 0, 90)] {
        assert_eq!(s.row(bad.0, bad.1, bad.2, bad.3), Err(Fault::Unreadable));
    }
}

#[test]
fn a_file_that_was_replaced_is_read_again() {
    let f = fake(bind((121, 98), &LEVELS, |z, x, y| Some(street(z * 1000 + x + y))));
    let s = Streets::new(&f.from);
    assert_eq!(s.row(8, 98, 121, 121).unwrap(), vec![Some(street(8219))]);
    *f.file.lock().unwrap() = bind((121, 98), &LEVELS, |z, x, y| (z > 8).then(|| street(z * 999 + x + y)));
    let (x, y) = (121 << 6, 98 << 6);
    assert_eq!(s.row(14, y + 9, x + 9, x + 9).unwrap(), vec![Some(street(14 * 999 + x + y + 18))]);
}

#[test]
fn without_a_connection_there_are_no_streets() {
    let s = Streets::new("http://127.0.0.1:1/");
    assert_eq!(s.covered(), Err(Fault::Unreachable));
    assert_eq!(s.row(8, 98, 121, 121), Err(Fault::Unreachable));
    // a file that is not one of ours
    let f = fake(b"something else, long enough".to_vec());
    assert_eq!(Streets::new(&f.from).row(8, 98, 121, 121), Err(Fault::Unreadable));
}

#[test]
fn buildings_have_files_of_their_own() {
    let house = |n: u32| Piece { buildings: vec![Building { height: 12, base: 3, rings: vec![vec![(0, 0), (90, 0), (90, n as i32), (0, 80)], vec![(20, 20), (20, 40), (40, 40)]] }], ..Piece::default() };
    assert_eq!(Piece::unpack(&house(7).pack()), Some(house(7)));
    assert_eq!(serde_json::to_string(&house(80)).unwrap(), r#"{"lines":[],"labels":[],"places":[],"buildings":[[12,3,[[0,0,90,0,0,80,-90,0],[20,20,0,20,20,0]]]]}"#);
    let f = fake(bind((121, 98), &BUILT, |_, x, y| Some(house(x + y))));
    let (x, y) = (121 << 6, 98 << 6);
    assert_eq!(Streets::buildings(&f.from).row(14, y + 2, x + 63, x + 64), Ok(vec![Some(house(x + y + 65)), None]));
    assert_eq!(Streets::buildings(&f.from).row(12, y >> 2, x >> 2, x >> 2), Err(Fault::Unreadable));
}

/// Asks GitHub: cargo test -p hush-streets -- --ignored --nocapture. `AT`: « 35.8989,14.5146 38.71,-9.14 ».
#[test]
#[ignore]
fn the_streets_that_are_published() {
    let s = Streets::new(FROM);
    println!("{} zones", s.covered().unwrap().len());
    for at in std::env::var("AT").unwrap_or("35.8989,14.5146".into()).split(' ') {
        let (lat, lon) = at.split_once(',').unwrap();
        let (lat, lon) = (lat.parse::<f64>().unwrap().to_radians(), lon.parse::<f64>().unwrap());
        let n = f64::from(1 << 14);
        let (x, y) = (((lon + 180.0) / 360.0 * n) as u32, ((1.0 - lat.tan().asinh() / std::f64::consts::PI) / 2.0 * n) as u32);
        let since = Instant::now();
        let p = s.row(14, y, x, x).unwrap().remove(0).expect(at);
        let names: Vec<_> = p.lines.iter().map(|l| &l.name[..]).filter(|n| !n.is_empty()).collect::<std::collections::BTreeSet<_>>().into_iter().take(5).collect();
        println!("{at}: {} lines, {} ms, {}", p.lines.len(), since.elapsed().as_millis(), names.join(", "));
        assert!(p.lines.len() > 5, "{at}");
    }
}
