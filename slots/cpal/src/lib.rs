//! The few calls of cpal (the desktop's sound library) that the Slot Editor's core makes, with Java behind them:
//! Slots.java pulls what plays with `pull` (into an AudioTrack) and pushes what the FM-1 sends with `push`.
use std::sync::atomic::{AtomicU32, AtomicUsize, Ordering::Relaxed};
use std::sync::Mutex;

type Out = Box<dyn FnMut(&mut [f32]) + Send>;
type In = Box<dyn FnMut(&[f32]) + Send>;
static OUT: Mutex<Option<(usize, Out)>> = Mutex::new(None);
static IN: Mutex<Option<(usize, In)>> = Mutex::new(None);
static NEXT: AtomicUsize = AtomicUsize::new(1);
/// The device's own output rate; the FM-1's USB sound: its rate (0: there's none).
pub static OUT_RATE: AtomicU32 = AtomicU32::new(48_000);
pub static IN_RATE: AtomicU32 = AtomicU32::new(0);

/// Mono sound for the AudioTrack; false: nothing plays.
pub fn pull(d: &mut [f32]) -> bool {
    d.fill(0.0);
    match OUT.lock().unwrap().as_mut() { Some((_, f)) => { f(d); true } None => false }
}
/// Mono sound from the FM-1.
pub fn push(d: &[f32]) { if let Some((_, f)) = IN.lock().unwrap().as_mut() { f(d) } }

pub trait Sample: Copy + Default + Send + 'static { fn of(v: f32) -> Self; fn f(self) -> f32; }
impl Sample for f32 { fn of(v: f32) -> f32 { v } fn f(self) -> f32 { self } }
impl Sample for i16 { fn of(v: f32) -> i16 { (v * 32767.0) as i16 } fn f(self) -> f32 { self as f32 / 32768.0 } }
impl Sample for i32 { fn of(v: f32) -> i32 { (v * 2147483647.0) as i32 } fn f(self) -> f32 { self as f32 / 2147483648.0 } }

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum SampleFormat { F32, I16, I32 }
#[derive(Clone, Copy)]
pub struct SampleRate(pub u32);
#[derive(Clone, Copy)]
pub struct StreamConfig { pub sample_rate: SampleRate, pub channels: u16 }
#[derive(Clone, Copy)]
pub struct SupportedStreamConfig(u32);
impl SupportedStreamConfig {
    pub fn sample_rate(&self) -> SampleRate { SampleRate(self.0) }
    pub fn channels(&self) -> u16 { 1 }
    pub fn sample_format(&self) -> SampleFormat { SampleFormat::F32 }
    pub fn config(&self) -> StreamConfig { StreamConfig { sample_rate: SampleRate(self.0), channels: 1 } }
}
#[derive(Debug)]
pub struct Error;
impl std::fmt::Display for Error { fn fmt(&self, f: &mut std::fmt::Formatter) -> std::fmt::Result { f.write_str("no sound here") } }
impl std::error::Error for Error {}
pub struct Info;

pub struct Stream(usize);
impl Drop for Stream {
    fn drop(&mut self) {
        let mut o = OUT.lock().unwrap();
        if o.as_ref().is_some_and(|s| s.0 == self.0) { *o = None }
        drop(o);
        let mut i = IN.lock().unwrap();
        if i.as_ref().is_some_and(|s| s.0 == self.0) { *i = None }
    }
}

pub struct Device(bool);
pub struct Host;
pub fn default_host() -> Host { Host }

pub mod traits {
    use super::*;
    pub trait StreamTrait { fn play(&self) -> Result<(), Error> { Ok(()) } fn pause(&self) -> Result<(), Error> { Ok(()) } }
    impl StreamTrait for Stream {}
    pub trait HostTrait {
        fn input_devices(&self) -> Result<std::vec::IntoIter<Device>, Error> {
            Ok(if IN_RATE.load(Relaxed) > 0 { vec![Device(true)] } else { vec![] }.into_iter())
        }
        fn default_output_device(&self) -> Option<Device> { Some(Device(false)) }
    }
    impl HostTrait for Host {}
    pub trait DeviceTrait {
        fn mic(&self) -> bool;
        fn name(&self) -> Result<String, Error> { Ok(if self.mic() { "FM-1" } else { "This device" }.into()) }
        fn default_input_config(&self) -> Result<SupportedStreamConfig, Error> { Ok(SupportedStreamConfig(IN_RATE.load(Relaxed))) }
        fn default_output_config(&self) -> Result<SupportedStreamConfig, Error> { Ok(SupportedStreamConfig(OUT_RATE.load(Relaxed))) }
        fn build_output_stream<T: Sample, D: FnMut(&mut [T], &Info) + Send + 'static, E: FnMut(Error) + Send + 'static>(&self, _: &StreamConfig, mut f: D, _: E, _: Option<std::time::Duration>) -> Result<Stream, Error> {
            let id = NEXT.fetch_add(1, Relaxed);
            let mut b: Vec<T> = vec![];
            *OUT.lock().unwrap() = Some((id, Box::new(move |d| {
                b.clear();
                b.resize(d.len(), T::default());
                f(&mut b, &Info);
                for (o, v) in d.iter_mut().zip(&b) { *o = v.f() }
            })));
            Ok(Stream(id))
        }
        fn build_input_stream<T: Sample, D: FnMut(&[T], &Info) + Send + 'static, E: FnMut(Error) + Send + 'static>(&self, _: &StreamConfig, mut f: D, _: E, _: Option<std::time::Duration>) -> Result<Stream, Error> {
            let id = NEXT.fetch_add(1, Relaxed);
            *IN.lock().unwrap() = Some((id, Box::new(move |d| { let b: Vec<T> = d.iter().map(|v| T::of(*v)).collect(); f(&b, &Info) })));
            Ok(Stream(id))
        }
    }
    impl DeviceTrait for Device { fn mic(&self) -> bool { self.0 } }
}
