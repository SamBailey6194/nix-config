#![no_main]

use libfuzzer_sys::fuzz_target;
use wireguard_helper::mullvad_api::{validate_relay, Relay};
use wireguard_helper::validation::validate_wg_key;
use wireguard_helper::wg_config::{generate_config, generate_multihop_config};

/// Build a relay from '|'-separated fields:
/// hostname|ipv4|ipv6|pubkey|multihop_port|country|city
fn relay_from(fields: &[&str]) -> Relay {
    let field = |i: usize| fields.get(i).copied().unwrap_or("");
    Relay {
        hostname: field(0).to_string(),
        ipv4_addr_in: field(1).to_string(),
        ipv6_addr_in: Some(field(2).to_string()).filter(|s| !s.is_empty()),
        pubkey: field(3).to_string(),
        multihop_port: field(4).parse().unwrap_or(51820),
        country_code: field(5).to_string(),
        city_name: Some(field(6).to_string()).filter(|s| !s.is_empty()),
        active: true,
    }
}

// Input: private_key|ipv4_address|ipv6_address|<entry relay, 7 fields>|<exit relay, 7 fields>
fuzz_target!(|data: &[u8]| {
    let Ok(s) = std::str::from_utf8(data) else {
        return;
    };
    let parts: Vec<&str> = s.split('|').collect();
    if parts.len() < 3 {
        return;
    }
    let (private_key, ipv4, ipv6) = (parts[0], parts[1], parts[2]);
    let rest = &parts[3..];
    let entry = relay_from(rest.get(..7).unwrap_or(rest));
    let exit = relay_from(rest.get(7..).unwrap_or(&[]));

    let single = generate_config(private_key, &exit, ipv4, ipv6).expect("single-hop config");
    let multi =
        generate_multihop_config(private_key, &entry, &exit, ipv4, ipv6).expect("multi-hop config");

    // With validated inputs (no newlines or '=' smuggling possible) the
    // generated configs must carry exactly the expected peer settings.
    if validate_wg_key(private_key).is_ok()
        && validate_relay(&entry).is_ok()
        && validate_relay(&exit).is_ok()
        && !ipv4.contains('\n')
        && !ipv6.contains('\n')
    {
        let line = |cfg: &str, key: &str| -> Vec<String> {
            cfg.lines()
                .filter_map(|l| l.strip_prefix(key).map(str::to_string))
                .collect()
        };

        assert_eq!(line(&single, "PublicKey = "), [exit.pubkey.as_str()]);
        assert_eq!(
            line(&single, "Endpoint = "),
            [format!("{}:51820", exit.ipv4_addr_in)]
        );

        assert_eq!(line(&multi, "PublicKey = "), [exit.pubkey.as_str()]);
        assert_eq!(
            line(&multi, "Endpoint = "),
            [format!("{}:{}", entry.ipv4_addr_in, exit.multihop_port)]
        );
        assert_eq!(line(&multi, "PrivateKey = "), [private_key]);
    }
});
