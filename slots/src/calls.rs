// The calls Swift makes (slots.h). One editor at a time. `slots_pull` and `slots_push` come from the sound's threads,
// `slots_heard` from CoreMIDI's; everything else from SlotsEngine's own.
use std::ffi::{c_char, CStr, CString};
unsafe fn text(p: *const c_char) -> String { if p.is_null() { String::new() } else { CStr::from_ptr(p).to_string_lossy().into_owned() } }
fn given(s: String) -> *mut c_char { CString::new(s.replace('\0', "")).unwrap_or_default().into_raw() }
unsafe fn many<'a, T>(p: *const T, n: usize) -> &'a [T] { if p.is_null() || n == 0 { &[] } else { std::slice::from_raw_parts(p, n) } }

#[no_mangle] pub unsafe extern "C" fn slots_start(dir: *const c_char) { let d = text(dir); with(|e| e.dir = d.into()) }
#[no_mangle] pub extern "C" fn slots_rate(rate: u32) { cpal::OUT_RATE.store(rate.max(8000), Relaxed) }
#[no_mangle] pub extern "C" fn slots_fixed() -> *mut c_char { given(fixed().to_string()) }
#[no_mangle] pub extern "C" fn slots_state() -> *mut c_char { given(with(|e| e.state()).to_string()) }
#[no_mangle] pub unsafe extern "C" fn slots_free(s: *mut c_char) { if !s.is_null() { drop(CString::from_raw(s)) } }
#[no_mangle] pub unsafe extern "C" fn slots_heard(m: *const u8, n: usize) { slotfx::heard(many(m, n)) }
/// The next message for the FM-1 into `out`: its length (0: none is due).
#[no_mangle] pub unsafe extern "C" fn slots_tick(out: *mut u8, room: usize) -> usize {
    match with(|e| e.tick(Instant::now())) {
        Some(m) if m.len() <= room => { std::ptr::copy_nonoverlapping(m.as_ptr(), out, m.len()); m.len() }
        _ => 0,
    }
}
#[no_mangle] pub unsafe extern "C" fn slots_act(what: *const c_char, a: i32, b: i32) { let w = text(what); with(|e| e.act(&w, a, b)) }
#[no_mangle] pub unsafe extern "C" fn slots_take(key: i32, x: *const f32, n: usize, rate: f32) {
    let x = many(x, n).to_vec();
    with(|e| e.takes.push(fit::Take { x, rate, key: key.clamp(0, 127) as u8 }))
}
#[no_mangle] pub unsafe extern "C" fn slots_bring(name: *const c_char, kit: bool, keys: i32) { let n = text(name); with(|e| e.bring(n, kit, keys.max(1) as usize)) }
/// The sound now as at most `room` bars: how many.
#[no_mangle] pub unsafe extern "C" fn slots_shape(out: *mut f32, room: usize) -> usize {
    let v = with(|e| e.shape());
    let n = v.len().min(room);
    std::ptr::copy_nonoverlapping(v.as_ptr(), out, n);
    n
}
/// Where it plays, 0..1 (-1: it doesn't; -2: the editor is busy, and the screen never waits for it).
#[no_mangle] pub extern "C" fn slots_at() -> f32 { ED.try_lock().map_or(-2.0, |e| e.as_ref().and_then(|e| e.bench.player.as_ref()).map_or(-1.0, |p| p.at())) }
/// `n` mono samples; false: nothing plays.
#[no_mangle] pub unsafe extern "C" fn slots_pull(out: *mut f32, n: usize) -> bool { cpal::pull(std::slice::from_raw_parts_mut(out, n)) }
/// The FM-1's USB sound: its rate before a recording (0: it sends none), then mono samples.
#[no_mangle] pub extern "C" fn slots_input(rate: u32) { cpal::IN_RATE.store(rate, Relaxed) }
#[no_mangle] pub unsafe extern "C" fn slots_push(x: *const f32, n: usize) { cpal::push(many(x, n)) }
