// Made by tools/sync_slots.sh from the Android app's slots-jni/src/lib.rs: change it there.
// The Slot Editor on Android: SLOOP's sample slots opened, changed, heard and saved, by the desktop app's own code
// (src/core), for Slots.java. One editor at a time: Java's worker thread calls everything but `nPull` (the sound's
// thread) and `nPush` (the recording's).
#![allow(dead_code, unused_imports)]
#[path = "core/slotfx.rs"] mod slotfx;
#[path = "core/fit.rs"] mod fit;
#[path = "core/rack.rs"] mod rack;
#[path = "core/taj.rs"] mod taj;
#[path = "core/double.rs"] mod double;
#[path = "core/guitar.rs"] mod guitar;
#[path = "core/juno.rs"] mod juno;
#[path = "core/leslie.rs"] mod leslie;
#[path = "core/melancholy.rs"] mod melancholy;
#[path = "core/shimmer.rs"] mod shimmer;
#[path = "core/sieve.rs"] mod sieve;
#[path = "core/studio.rs"] mod studio;
#[path = "core/tapeecho.rs"] mod tapeecho;
#[path = "core/tube.rs"] mod tube;
include!("core/guitar_sliders.in");

// ---- what the core expects of the rest of the desktop app: Java does these (the sounds come in by nTake) ------------
mod unleash { use std::f32::consts::PI; include!("core/fft.in"); }
mod mellotron {
    use cpal::traits::HostTrait;
    pub fn output() -> Option<cpal::Device> { cpal::default_host().default_output_device() }
    pub fn takes(_: &str) -> Option<(Vec<(u8, Vec<f32>, f32)>, usize)> { None }
    #[cfg(test)] pub fn installed() -> Vec<String> { vec![] }
    pub fn label_of(id: &str) -> String { id.into() }
}
mod rich { pub const GM: [&str; 0] = []; }
mod sampler { pub fn pads() -> Vec<(usize, Vec<f32>, f32)> { vec![] } }
mod birds {
    pub fn dir() -> Option<std::path::PathBuf> { None }
    pub fn read_wav(_: &std::path::Path) -> Option<(Vec<f32>, u32)> { None }
}
mod analyze { pub fn mono(_: &std::path::Path) -> Result<(Vec<f32>, u32), String> { Err("This file can't be read.".into()) } }
mod scope {
    #[derive(Default)] pub struct Ring;
    impl Ring { pub fn take(&mut self, _: &[f32], _: f32, _: bool) {} }
    pub fn is_fm1(n: &str) -> bool { n == "FM-1" }
}
const SETTINGS_DIR: &str = "";

// ---- the editor ------------------------------------------------------------------------------------------------------
use serde_json::json;
use slotfx::{Bench, Done, Shelf, KNOBS, READY};
use std::path::PathBuf;
use std::sync::atomic::Ordering::Relaxed;
use std::sync::Mutex;
use std::time::Instant;

#[derive(Default)]
pub struct Editor { bench: Bench, dir: PathBuf, takes: Vec<fit::Take>, done: u32 }
static ED: Mutex<Option<Editor>> = Mutex::new(None);
fn with<R>(f: impl FnOnce(&mut Editor) -> R) -> R { f(ED.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_with(Default::default)) }

const BIRDS: [&str; 8] = ["Loon", "Kokako", "Cuckoo", "Bellbird", "Wood Thrush", "Musician Wren", "Nightingale", "Cardinal"];

impl Editor {
    /// One step of a slot's transfer: the message to send, if one is due.
    pub fn tick(&mut self, now: Instant) -> Option<Vec<u8>> {
        self.bench.arrive();
        let mut j = self.bench.job.take()?;
        let mut out = None;
        let d = j.tick(now, |m| out = Some(m.to_vec()));
        self.bench.job = Some(j);
        if let Some(d) = d { self.over(d) }
        out
    }
    fn over(&mut self, d: Done) {
        self.done += 1;
        let s = Shelf(self.dir.clone());
        self.bench.over(d, Some(s));
    }

    /// A press or a turn on the page.
    pub fn act(&mut self, what: &str, a: i32, b: i32) {
        let e = &mut self.bench;
        let busy = e.job.is_some();
        let was = e.fx;
        match what {
            "open" if !busy => e.open(a as u8),
            "close" if !busy => *e = Default::default(),
            "gone" if busy => self.over(Done::Failed("The FM-1 isn't plugged in.".into())),
            "play" => e.play(),
            "stop" => e.player = None,
            "song" if e.base().is_some_and(|o| (a as usize) < o.pcm.len()) => { (e.song, e.tune) = (a as usize, false); if e.player.is_some() { e.play() } }
            "tune" => { e.tune = !e.tune; if e.player.is_some() { e.play() } }
            "plain" => e.plain = a == 1,
            "try" if (a as usize) < READY.len() => e.try_one(a as usize),
            "pick" if a > 0 && a <= rack::LAST as i32 => e.pick(a as u8),
            "look" if a > 0 && a <= rack::LAST as i32 => e.look = a as u8,
            "clear" => e.clear(),
            "knob" => if let Some(k) = KNOBS.get(a as usize) { e.fx.v[a as usize] = b.clamp(k.1, k.2) },
            "back" => e.fx.back = !e.fx.back,
            "taj" => { e.fx.taj = !e.fx.taj; if e.fx.taj && e.fx.v[slotfx::ROOM] == 0 { e.fx.v[slotfx::ROOM] = 70 } }
            // (a slider's place, in its own small steps)
            "param" if e.look > 0 => if let Some(p) = rack::params(e.look).get(a as usize) { p.at.store((b as f32).clamp(p.min * p.scale, p.max * p.scale) as u32, Relaxed) },
            "switch" if e.look > 0 => if let Some(s) = rack::switches(e.look).get(a as usize) { s.1.store(!s.1.load(Relaxed), Relaxed) },
            "juno" => juno::MODE.store(a as _, Relaxed),
            "reset" if e.look > 0 => rack::reset(e.look),
            "keys" => { e.want.keys = a as usize; e.fit() }
            "rate" => { e.want.rate = a as u32; e.fit() }
            "holds" => { e.want.holds = Some(a == 1); e.fit() }
            "away" => e.put_away(),
            "rec" => e.rec_start(),
            "recstop" => e.rec_stop(),
            "save" if !busy => { e.player = None; let fx = e.fx; let s = Shelf(self.dir.clone()); self.bench.save(fx, Some(s)) }
            "undo" if !busy => { e.player = None; let s = Shelf(self.dir.clone()); self.bench.undo(Some(s)) }
            _ => {}
        }
        let e = &mut self.bench;
        e.fx.set = rack::stand_all(e.fx.rack);
        if e.fx != was { e.plain = false }
        e.sound();                                   // (what plays follows at once)
    }

    /// The takes sent in one by one: made to fit the slot.
    pub fn bring(&mut self, name: String, kit: bool, keys: usize) {
        let takes: Vec<_> = std::mem::take(&mut self.takes).into_iter().map(|t| fit::Take { x: fit::trim(t.x, t.rate), ..t }).filter(|t| t.x.len() > 64).collect();
        let e = &mut self.bench;
        if takes.is_empty() { (e.says, e.bad) = ("There's only silence in this sound.".into(), true); return }
        (e.whole, e.want) = (Some(fit::Whole { name, takes, kit, keys }), Default::default());
        e.fit();
        e.sound();
    }

    pub fn state(&self) -> serde_json::Value {
        let e = &self.bench;
        let o = e.base();
        let songs: Vec<String> = o.map_or(vec![], |o| {
            let birds = o.raw.get(8..14) == Some(b"BIRDS\0") && o.pcm.len() == 8;
            (0..o.pcm.len()).map(|i| if birds { BIRDS[i].into() } else { o.note(i) }).collect()
        });
        let look = e.look;
        let params: Vec<_> = if look > 0 { rack::params(look).iter().map(|p| json!({"n": p.name, "v": p.at.load(Relaxed), "lo": p.min * p.scale, "hi": p.max * p.scale, "k": p.scale, "u": p.unit})).collect() } else { vec![] };
        let switches: Vec<_> = if look > 0 { rack::switches(look).iter().map(|s| json!({"n": s.0, "on": s.1.load(Relaxed)})).collect() } else { vec![] };
        json!({
            "slot": e.slot, "job": e.job.as_ref().map(|j| j.part()), "writing": e.job.as_ref().is_some_and(|j| j.writing), "done": self.done,
            "says": e.says, "bad": e.bad, "blank": e.blank, "broken": e.broken, "orig": e.orig.is_some(), "earlier": e.saved.is_none(),
            "saved": e.is_saved(), "original": e.is_original(), "other": e.other.is_some(),
            "songs": songs, "song": e.song, "ring": o.is_some_and(|o| !o.once()), "tuneful": o.is_some_and(|o| o.tuneful()), "tune": e.tune,
            "playing": e.player.is_some(), "plain": e.plain, "ready": e.ready, "rack": e.fx.rack, "look": look,
            "v": e.fx.v, "back": e.fx.back, "taj": e.fx.taj, "none": e.fx == slotfx::Fx::default(), "params": params, "switches": switches, "juno": juno::MODE.load(Relaxed),
            "rec": e.rec.as_ref().map(|r| r.secs()), "most": fit::LONGEST,
            "made": e.made.as_ref().zip(e.whole.as_ref()).map(|(m, w)| json!({"name": w.name, "says": m.says, "keys": m.keys, "rate": m.rate, "holds": m.holds, "takes": w.takes.len(), "kit": w.kit})),
        })
    }
    /// The sound now as 240 bars.
    pub fn shape(&mut self) -> Vec<f32> {
        self.bench.sound().map(|(x, _)| x.chunks(x.len() / 240 + 1).map(|c| c.iter().fold(0f32, |m, v| m.max(v.abs()))).collect()).unwrap_or_default()
    }
}

/// What never changes: the knobs, the ready-made effects, the Studio Effects and guitars.
fn fixed() -> serde_json::Value {
    json!({
        "knobs": KNOBS.iter().map(|k| json!({"n": k.0, "lo": k.1, "hi": k.2, "at": k.3, "tip": k.4})).collect::<Vec<_>>(),
        "ready": READY.iter().map(|r| r.0).collect::<Vec<_>>(), "music": slotfx::MUSIC,
        "rack": (1..=rack::LAST).map(rack::name).collect::<Vec<_>>(), "studio": rack::STUDIO.len(),
    })
}

include!("calls.rs");

#[cfg(test)]
mod tests {
    use super::*;
    /// An FM-1 with one slot: answers the editor's messages as SLOOP does.
    struct Fake { slot: Vec<u8>, coming: Vec<u8> }
    fn five(v: usize) -> [u8; 5] { [0, 7, 14, 21, 28].map(|s| (v >> s & 127) as u8) }
    fn pack(b: &[u8]) -> Vec<u8> { b.chunks(7).flat_map(|g| std::iter::once(g.iter().enumerate().fold(0, |t, (j, x)| t | (x >> 7) << j)).chain(g.iter().map(|x| x & 127))).collect() }
    fn unpack(b: &[u8]) -> Vec<u8> { b.chunks(8).flat_map(|g| g[1..].iter().enumerate().map(|(j, x)| x | (g[0] >> j & 1) << 7).collect::<Vec<_>>()).collect() }
    impl Fake {
        fn answer(&mut self, m: &[u8]) {
            let b = &m[5..m.len() - 1];
            let a: Vec<u8> = match m[4] {
                34 => [&[34, 0, 1, 32 + 2][..], &five(self.slot.len()), &five(slotfx::crc32(&self.slot) as usize)].concat(),
                35 => {
                    let off = (0..5).fold(0usize, |t, i| t | (b[1 + i] as usize) << (7 * i));
                    let n = b[6] as usize | (b[7] as usize) << 7;
                    [&[35, b[0], 0][..], &five(off), &[(n & 127) as u8, (n >> 7) as u8], &pack(&self.slot[off..off + n])].concat()
                }
                11 => { self.slot.clear(); self.coming = vec![0xFF; slotfx::DATA]; vec![11, b[0], 0] }
                12 => { self.coming.extend(unpack(&b[4..])); vec![12, b[0], b[1], b[2], b[3], 0] }
                13 => { let h = unpack(&b[1..]); self.coming[..h.len()].copy_from_slice(&h); self.slot = std::mem::take(&mut self.coming); vec![13, b[0], 0] }
                14 => { self.slot.clear(); vec![14, b[0], 0] }
                c => panic!("asked {c}"),
            };
            slotfx::heard(&[&[0xF0, 0x7D, b'F', b'L'][..], &a, &[0xF7]].concat());
        }
    }
    fn run(e: &mut Editor, f: &mut Fake) {
        for _ in 0..4000 {
            if e.bench.job.is_none() { return }
            if let Some(m) = e.tick(Instant::now()) { f.answer(&m) }
        }
        panic!("never finished: {}", e.state());
    }

    #[test]
    fn a_slot_is_filled_changed_saved_and_put_back() {
        let dir = std::env::temp_dir().join(format!("slots-test-{}", std::process::id()));
        let mut e = Editor { dir: dir.clone(), ..Default::default() };
        let mut f = Fake { slot: vec![], coming: vec![] };
        // empty: a sound goes in
        e.act("open", 2, 0);
        run(&mut e, &mut f);
        assert_eq!(e.state()["blank"], true);
        for k in [48, 60, 72] { e.takes.push(fit::Take { x: (0..44_100).map(|i| (i as f32 * 0.002 * k as f32).sin() * 0.5).collect(), rate: 44_100.0, key: k }) }
        e.bring("Tone".into(), false, 3);
        assert_eq!(e.state()["songs"].as_array().unwrap().len(), 3);
        e.act("save", 0, 0);
        run(&mut e, &mut f);
        assert_eq!((e.state()["saved"].clone(), e.state()["bad"].clone()), (true.into(), false.into()), "{}", e.state());
        let first = f.slot.clone();
        // opened again: effects on top, heard, saved
        e.act("open", 2, 0);
        run(&mut e, &mut f);
        e.act("knob", 0, 60);
        e.act("pick", 5, 0);
        e.act("param", 0, 1);
        assert!(!e.state()["params"].as_array().unwrap().is_empty());
        e.act("play", 0, 0);
        let mut b = [0f32; 4800];
        assert!(cpal::pull(&mut b) && b.iter().any(|v| v.abs() > 0.01));
        e.act("save", 0, 0);
        assert!(!cpal::pull(&mut b), "it still plays while saving");
        run(&mut e, &mut f);
        assert!(f.slot != first && f.slot.len() <= 81_920);
        // a new visit: the original comes from the shelf, Undo puts every bit back
        e.act("open", 2, 0);
        run(&mut e, &mut f);
        assert_eq!(e.state()["original"], false);
        e.act("undo", 0, 0);
        run(&mut e, &mut f);
        assert_eq!(f.slot, first);
        // the cable pulled in the middle of a save
        e.act("knob", 4, 50);
        e.act("save", 0, 0);
        for _ in 0..9 { if let Some(m) = e.tick(Instant::now()) { f.answer(&m) } }
        e.act("gone", 0, 0);
        assert_eq!((e.state()["bad"].clone(), e.state()["broken"].clone()), (true.into(), true.into()));
        f.slot.clear();
        e.act("open", 2, 0);
        run(&mut e, &mut f);
        e.act("undo", 0, 0);
        run(&mut e, &mut f);
        assert_eq!(f.slot, first);
        let _ = std::fs::remove_dir_all(dir);
    }
}
