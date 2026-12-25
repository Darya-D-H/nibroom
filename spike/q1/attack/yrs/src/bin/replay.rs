//! Replays the sessions in build/dart.json, written by test 8 with CRDT=yrs, in shuffled order.
use yrs::{
    types::ToJson, updates::decoder::Decode, Any, Array, Doc, Map, ReadTxn, Transact, Update,
};
fn canon(a: &Any) -> serde_json::Value {
    serde_json::from_str(&{
        let mut s = String::new();
        a.to_json(&mut s);
        s
    })
    .unwrap()
}
fn main() {
    let v: serde_json::Value =
        serde_json::from_slice(&std::fs::read(std::env::args().nth(1).unwrap()).unwrap()).unwrap();
    let (mut bad, mut healed) = (0, 0);
    for s in v.as_array().unwrap() {
        let d = Doc::new();
        let e = d.get_or_insert_map("elements");
        let o = d.get_or_insert_array("order");
        let us: Vec<Vec<u8>> = s["updates"]
            .as_array()
            .unwrap()
            .iter()
            .map(|u| b64(u.as_str().unwrap()))
            .collect();
        for u in &us {
            d.transact_mut()
                .apply_update(Update::decode_v1(u).unwrap())
                .unwrap();
        }
        let get = || {
            let t = d.transact();
            serde_json::json!({"elements":canon(&e.to_json(&t)),"order":canon(&o.to_json(&t))})
        };
        let want: serde_json::Value = serde_json::from_str(s["json"].as_str().unwrap()).unwrap();
        let eq = |a: &serde_json::Value| norm(a) == norm(&want);
        if !eq(&get()) {
            bad += 1;
            for u in &us {
                d.transact_mut()
                    .apply_update(Update::decode_v1(u).unwrap())
                    .unwrap();
            }
            if eq(&get()) {
                healed += 1
            }
        }
    }
    println!(
        "{} of 200 differ, {} correct after receiving everything again",
        bad, healed
    );
}
fn norm(v: &serde_json::Value) -> serde_json::Value {
    use serde_json::Value::*;
    match v {
        Number(n) => serde_json::json!(n.as_f64()),
        Array(a) => Array(a.iter().map(norm).collect()),
        Object(m) => Object(m.iter().map(|(k, v)| (k.clone(), norm(v))).collect()),
        x => x.clone(),
    }
}
fn b64(s: &str) -> Vec<u8> {
    let mut o = vec![];
    let mut b = 0u32;
    let mut n = 0;
    for c in s.bytes() {
        let v = match c {
            b'A'..=b'Z' => c - 65,
            b'a'..=b'z' => c - 71,
            b'0'..=b'9' => c + 4,
            b'+' => 62,
            b'/' => 63,
            _ => break,
        };
        b = b << 6 | v as u32;
        n += 6;
        if n >= 8 {
            n -= 8;
            o.push((b >> n) as u8);
            b &= (1 << n) - 1
        }
    }
    o
}
