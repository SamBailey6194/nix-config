#![no_main]

use libfuzzer_sys::fuzz_target;
use wireguard_helper::mullvad_api::{validate_relay, Relay};

// Fuzzes the Mullvad relay JSON path: the www API (and the relay cache) is a
// bare JSON array of relays, parsed as Vec<Relay> and then validated relay by
// relay before use.
fuzz_target!(|data: &[u8]| {
    let Ok(relays) = serde_json::from_slice::<Vec<Relay>>(data) else {
        // A single relay object must not panic either.
        let _ = serde_json::from_slice::<Relay>(data);
        return;
    };

    for relay in &relays {
        let _ = validate_relay(relay);
    }

    // The cache writes relays back out with serde_json; whatever parsed must
    // serialise and reparse to the same thing.
    let encoded = serde_json::to_string(&relays).expect("relays must serialise");
    let reparsed: Vec<Relay> =
        serde_json::from_str(&encoded).expect("serialised relays must reparse");
    assert_eq!(
        encoded,
        serde_json::to_string(&reparsed).expect("relays must serialise")
    );
});
