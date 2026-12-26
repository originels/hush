//! What a file says of addresses: cargo run -p hush-ip --example look -- <file> 8.8.8.8 2a01::1

fn main() {
    let mut a = std::env::args().skip(1);
    let mut book = hush_ip::Book::open(a.next().expect("a file").as_ref()).expect("one of ours");
    for t in a {
        match hush_ip::parse(&t) {
            None => println!("{t}: not an address"),
            Some(ip) => println!("{t}: {:?} {:?}", hush_ip::kind(ip), book.look(ip).unwrap()),
        }
    }
}
