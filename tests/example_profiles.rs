//! Every safety profile in `examples/profiles/` parses, so the files the documentation points to
//! stay valid.

#![cfg(feature = "profile")]

use mmreg::SafetyProfile;
use std::path::Path;

#[test]
fn example_profiles_parse() {
    let dir = Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/profiles");
    let mut parsed = 0;
    for entry in std::fs::read_dir(&dir).expect("examples/profiles exists") {
        let path = entry.expect("readable directory entry").path();
        if path.extension().and_then(|e| e.to_str()) != Some("json") {
            continue;
        }
        let profile = SafetyProfile::from_file(&path)
            .unwrap_or_else(|e| panic!("{} does not parse: {e}", path.display()));
        assert!(
            !profile.checks.is_empty(),
            "{} has no checks",
            path.display()
        );
        parsed += 1;
    }
    assert!(parsed > 0, "no profiles in {}", dir.display());
}
