//! For scripts/sign_update.sh: the secret key comes on the standard input, in hexadecimal.
//!     sign public                        its public half, for `KEY`
//!     sign release VERSION OUT FILE…     OUT/update.json and OUT/update.json.sig
use std::io::Read;

fn main() {
    let mut s = String::new();
    std::io::stdin().read_to_string(&mut s).expect("no key");
    let s = s.trim();
    assert!(s.len() == 64 && s.is_ascii(), "the key is 64 hexadecimal digits");
    let secret: [u8; 32] = std::array::from_fn(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).expect("not hexadecimal"));
    let a: Vec<String> = std::env::args().skip(1).collect();
    match a.first().map(String::as_str) {
        Some("public") => println!("{}", hush_update::public(&secret)),
        Some("release") if a.len() > 3 => {
            let files: Vec<_> = a[3..].iter().map(Into::into).collect();
            let (json, sig) = hush_update::sign(&secret, &a[1], &files).expect("cannot read the files");
            let out = std::path::Path::new(&a[2]);
            std::fs::write(out.join("update.json"), json).expect("cannot write");
            std::fs::write(out.join("update.json.sig"), sig).expect("cannot write");
        }
        _ => panic!("public | release VERSION OUT FILE…"),
    }
}
