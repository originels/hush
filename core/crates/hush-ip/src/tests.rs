use super::*;

fn v4(t: &str) -> u64 {
    u32::from(t.parse::<Ipv4Addr>().unwrap()).into()
}
fn v6(t: &str) -> u64 {
    (u128::from(t.parse::<Ipv6Addr>().unwrap()) >> 64) as u64
}
fn city(country: &str, city: &str, lat: f64, lon: f64) -> Place {
    Place { country: country.into(), region: "Région".into(), city: city.into(), lat, lon }
}

fn made() -> Maker {
    // many small ranges, so that there are several blocks
    let mut four = vec![(0, 0)];
    four.extend((0..5000).map(|i| (v4("5.0.0.0") + i * 256, 1 + (i % 300) as u32)));
    four.push((v4("6.0.0.0"), 0));
    four.push((v4("8.8.8.0"), 301));
    four.push((v4("8.8.8.7"), 302));
    four.push((v4("8.8.9.0"), 0));
    let mut places: Vec<_> = (0..300).map(|i| city("FR", &format!("Ville {i}"), i as f64 / 10., -(i as f64) / 10.)).collect();
    places.push(city("IS", "Þorlákshöfn", 63.855, -21.384));
    places.push(city("NZ", "", -90., 180.));
    Maker {
        year: 2026,
        month: 12,
        ranges: [four, vec![(0, 0), (v6("2a01::"), 301), (v6("2a01:1::"), 0)], vec![(0, 0), (v4("8.0.0.0"), 1)], vec![(0, 0), (v6("2a01:0:0:5::"), 1)]],
        places,
        networks: vec![Network { asn: 4_200_000_000, name: "Réseau d’essai".into() }],
    }
}

fn written(name: &str, b: &[u8]) -> std::path::PathBuf {
    let p = std::env::temp_dir().join(format!("hush-ip-{}-{name}", std::process::id()));
    std::fs::write(&p, b).unwrap();
    p
}

#[test]
fn finds_each_range_to_its_edges() {
    let p = written("edges", &made().pack());
    let mut b = Book::open(&p).unwrap();
    assert_eq!((b.year, b.month), (2026, 12));
    let mut at = |t: &str| b.look(parse(t).unwrap()).unwrap();
    for i in [0u64, 1, 2046, 2047, 2048, 4095, 4096, 4999] {
        for end in [0, 255] {
            let f = at(&shown(false, v4("5.0.0.0") + i * 256 + end).to_string());
            assert_eq!(f.place.unwrap().city, format!("Ville {}", i % 300), "{i} {end}");
            assert_eq!(f.network, None);
        }
    }
    assert_eq!(at("4.255.255.255"), Found::default());
    assert_eq!(at("6.0.0.0"), Found::default());
    let f = at("8.8.8.6");
    assert_eq!(f.place, Some(city("IS", "Þorlákshöfn", 63.855, -21.384)));
    assert_eq!(f.network, Some(Network { asn: 4_200_000_000, name: "Réseau d’essai".into() }));
    assert_eq!(at("8.8.8.7").place, Some(city("NZ", "", -90., 180.)));
    assert_eq!(at("8.8.9.0").place, None);
    assert_eq!(at("::ffff:8.8.8.6").place.unwrap().country, "IS", "an IPv4 written as an IPv6");
    assert_eq!(at("2a01::1").place.unwrap().country, "IS");
    assert_eq!(at("2a01::1").network, None);
    assert!(at("2a01:0:0:5::1").network.is_some());
    assert_eq!(at("2a01:1::").place, None);
    std::fs::remove_file(p).unwrap();
}

#[test]
fn says_what_an_address_is_for() {
    let k = |t: &str| kind(parse(t).unwrap());
    for t in ["10.1.2.3", "192.168.1.10", "172.16.0.1", "172.31.255.255", "169.254.1.1", "100.64.0.1", "fd00::1", "fe80::1", "::ffff:192.168.1.1"] {
        assert_eq!(k(t), Kind::Private, "{t}");
    }
    for t in ["127.0.0.1", "::1", "0.0.0.0", "::"] {
        assert_eq!(k(t), Kind::Local, "{t}");
    }
    for t in ["203.0.113.24", "198.51.100.7", "224.0.0.1", "255.255.255.255", "198.18.0.1", "2001:db8::1", "ff02::1"] {
        assert_eq!(k(t), Kind::Reserved, "{t}");
    }
    for t in ["8.8.8.8", "172.32.0.1", "100.128.0.1", "198.20.0.1", "2a01::1", "2001:4860:4860::8888"] {
        assert_eq!(k(t), Kind::Public, "{t}");
    }
}

#[test]
fn reads_an_address_as_it_is_written() {
    assert_eq!(parse(" 8.8.8.8 ").unwrap().to_string(), "8.8.8.8");
    assert_eq!(parse("[2A01::1]").unwrap().to_string(), "2a01::1");
    for t in ["", "8.8.8", "8.8.8.256", "8.8.8.8:80", "Paris", "8.8.8.8/24", "1.2.3.4.5", "12:30"] {
        assert_eq!(parse(t), None, "{t}");
    }
}

#[test]
fn a_private_address_is_nowhere() {
    let mut m = made();
    m.ranges[0] = vec![(0, 301)];
    let p = written("private", &m.pack());
    let mut b = Book::open(&p).unwrap();
    assert_eq!(b.look(parse("192.168.1.10").unwrap()), Ok(Found::default()));
    assert!(b.look(parse("8.8.8.8").unwrap()).unwrap().place.is_some());
    std::fs::remove_file(p).unwrap();
}

#[test]
fn a_damaged_file_is_refused_without_a_crash() {
    let good = made().pack();
    assert!(matches!(Book::open(Path::new("/nowhere/ip")), Err(Fault::Missing)));
    for n in [0, 5, 11, 12, 40] {
        let p = written("short", &good[..n]);
        assert!(matches!(Book::open(&p), Err(Fault::Unreadable)), "{n}");
    }
    // each byte in its turn: an answer or a refusal, never a panic
    for i in (0..good.len()).step_by(good.len() / 400) {
        let mut b = good.clone();
        b[i] ^= 0x55;
        let p = written("damaged", &b);
        if let Ok(mut b) = Book::open(&p) {
            for t in ["5.0.0.1", "5.19.0.1", "8.8.8.8", "2a01::1"] {
                let _ = b.look(parse(t).unwrap());
            }
        }
    }
    for n in ["short", "damaged"] {
        std::fs::remove_file(std::env::temp_dir().join(format!("hush-ip-{}-{n}", std::process::id()))).unwrap();
    }
}
