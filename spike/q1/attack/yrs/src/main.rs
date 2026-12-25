//! Sends yrs 20,000 damaged updates. Change the version in Cargo.toml.
use std::panic::{catch_unwind, AssertUnwindSafe};
use yrs::{
    types::ToJson, updates::decoder::Decode, Doc, Map, MapPrelim, ReadTxn, StateVector, TextPrelim,
    Transact, Update,
};
fn main() {
    std::panic::set_hook(Box::new(|_| {}));
    let e = Doc::new();
    let m = e.get_or_insert_map("elements");
    {
        let mut t = e.transact_mut();
        let s = m.insert(&mut t, "e1", MapPrelim::default());
        s.insert(&mut t, "type", "stroke");
        let s = m.insert(&mut t, "e2", MapPrelim::default());
        s.insert(&mut t, "type", "sticky");
        s.insert(&mut t, "text", TextPrelim::new("abc"));
    }
    let good = e
        .transact()
        .encode_state_as_update_v1(&StateVector::default());
    let mut x: u64 = 88172645463325252;
    let mut r = || {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        x as usize
    };
    let (mut rej, mut p, mut utf, mut later) = (0, 0, 0, 0);
    for _ in 0..20000 {
        let mut b = good.clone();
        for _ in 0..1 + r() % 3 {
            let i = r() % b.len();
            b[i] = r() as u8;
        }
        let d = Doc::new();
        let m = d.get_or_insert_map("elements");
        match catch_unwind(AssertUnwindSafe(|| match Update::decode_v1(&b) {
            Ok(u) => d.transact_mut().apply_update(u).is_ok(),
            _ => false,
        })) {
            Ok(false) => rej += 1,
            Err(_) => p += 1,
            _ => {}
        }
        match catch_unwind(AssertUnwindSafe(|| {
            let mut t = d.transact_mut();
            m.insert(&mut t, "mine", "hi");
            drop(t);
            let t = d.transact();
            let mut s = String::new();
            m.to_json(&t).to_json(&mut s);
            let _ = t.encode_state_as_update_v1(&StateVector::default());
            s
        })) {
            Ok(s) => {
                if std::str::from_utf8(s.as_bytes()).is_err() {
                    utf += 1
                }
            }
            Err(_) => later += 1,
        }
        std::mem::forget(d);
    }
    println!("20000 damaged: {} rejected, {} panic while applying, then {} boards unusable (panic) and {} return invalid text",rej,p,later,utf);
}
