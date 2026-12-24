fn main() {
    println!("cargo:rerun-if-changed=../ui");
    assert!(std::path::Path::new("../ui/gen/data.js").exists(), "run python3 apps/windows/prepare.py first");
    tauri_build::build()
}
