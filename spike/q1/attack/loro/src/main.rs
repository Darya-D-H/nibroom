//! Sends Loro 20,000 damaged updates with valid checksums. Change the version in Cargo.toml.
use loro::*;
use std::panic::{catch_unwind, AssertUnwindSafe};
fn xx(b: &[u8]) -> u32 {
    xxhash_rust::xxh32::xxh32(b, u32::from_le_bytes(*b"LORO"))
}
fn main() {
    std::panic::set_hook(Box::new(|_| {}));
    let e = LoroDoc::new();
    e.set_peer_id(666).unwrap();
    let m = e.get_map("elements");
    let s = m.insert_container("e1", LoroMap::new()).unwrap();
    s.insert("type", "stroke").unwrap();
    s.insert("points", vec![1, 2, 3, 4]).unwrap();
    e.commit();
    let s = m.insert_container("e2", LoroMap::new()).unwrap();
    s.insert("type", "sticky").unwrap();
    s.insert_container("text", LoroText::new())
        .unwrap()
        .insert(0, "abc")
        .unwrap();
    e.commit();
    let good = e.export(ExportMode::all_updates()).unwrap();
    let h = LoroDoc::new();
    h.set_peer_id(3).unwrap();
    let hm = h.get_map("elements");
    let s = hm.insert_container("s1", LoroMap::new()).unwrap();
    s.insert("type", "stroke").unwrap();
    h.get_movable_list("order").insert(0, "s1").unwrap();
    h.commit();
    let honest = h.export(ExportMode::all_updates()).unwrap();
    let mut x: u64 = 88172645463325252;
    let mut r = || {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        x as usize
    };
    let n = 20000;
    let (mut rej, mut imp_panic, mut later, mut accepted_later, mut reload_ok) = (0, 0, 0, 0, 0);
    let usable = |b: &LoroDoc| {
        catch_unwind(AssertUnwindSafe(|| {
            b.import(&honest).unwrap();
            let m = b.get_map("elements");
            let s = m.insert_container("n1", LoroMap::new()).unwrap();
            s.insert_container("text", LoroText::new())
                .unwrap()
                .insert(0, "hi")
                .unwrap();
            b.commit();
            let _ = b.get_deep_value();
            let c = LoroDoc::new();
            c.import(&b.export(ExportMode::all_updates()).unwrap())
                .unwrap();
            assert!(c.get_deep_value() == b.get_deep_value());
        }))
        .is_ok()
    };
    for _ in 0..n {
        let mut b = good.clone();
        for _ in 0..1 + r() % 3 {
            let i = 20 + r() % (b.len() - 20);
            b[i] = r() as u8;
        }
        let c = xx(&b[20..]);
        b[16..20].copy_from_slice(&c.to_le_bytes());
        let d = LoroDoc::new();
        d.set_peer_id(2).unwrap();
        d.get_map("elements").insert("mine", 1).unwrap();
        d.commit();
        let saved = d.export(ExportMode::Snapshot).unwrap();
        let res = catch_unwind(AssertUnwindSafe(|| d.import(&b).is_ok()));
        match res {
            Ok(false) => rej += 1,
            Err(_) => imp_panic += 1,
            _ => {}
        }
        if !usable(&d) {
            later += 1;
            if matches!(res, Ok(true)) {
                accepted_later += 1
            }
            let f = LoroDoc::new();
            f.import(&saved).unwrap();
            if usable(&f) {
                reload_ok += 1
            }
        }
        std::mem::forget(d);
    }
    println!("loro {}: {} damaged with valid checksum: {} rejected, {} panic during import, {} boards unusable after ({} of those had accepted the update), {} fine again after reloading the last good copy",loro::LORO_VERSION,n,rej,imp_panic,later,accepted_later,reload_ok);
}
