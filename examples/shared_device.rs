//! One `Device` shared by several threads (`Arc<Device>`): runs on any machine.
//!
//! ```sh
//! cargo run --example shared_device
//! ```
//!
//! Every access takes the device lock, and `dev.lock()` holds it across a sequence, so the
//! read-modify-writes and the two-register sequence below never interleave. On hardware, open the
//! device with `Device::open_uio("<uio name>")`: the same lock then also excludes other processes
//! (C, Python or Rust) using the device.

#[path = "common/mock.rs"]
mod mock;

use mmreg::{Device, MmregError};
use std::sync::Arc;
use std::thread;

const COUNTERS: u32 = 0x00; // four 8-bit counters, one per thread, in one 32-bit register
const SEQ_LO: u32 = 0x10; // a value written as two words that must stay consistent
const SEQ_HI: u32 = 0x14;

const THREADS: u32 = 4;
const ROUNDS: u32 = 200;

fn main() -> Result<(), MmregError> {
    let dev = Arc::new(
        Device::addr(0x4000_0000, 0x100)
            .with_custom_mapper(mock::PlainMemory::boxed())
            .with_force(true)
            .open()?,
    );

    let workers: Vec<_> = (0..THREADS)
        .map(|t| {
            let dev = Arc::clone(&dev);
            thread::spawn(move || -> Result<(), MmregError> {
                let shift = 8 * t;
                for round in 1..=ROUNDS {
                    // Increment this thread's byte: the read and the masked write happen under one
                    // guard, so no other thread's increment is lost in between.
                    let _guard = dev.lock()?;
                    let next = ((dev.read_u32(COUNTERS)? >> shift) + 1) & 0xFF;
                    dev.update_u32(COUNTERS, 0xFF << shift, next << shift)?;

                    // A two-word sequence under the same guard: readers never see half of it.
                    let stamp = (t << 16) | round;
                    dev.write_u32(SEQ_LO, stamp)?;
                    dev.write_u32(SEQ_HI, !stamp)?;
                }
                Ok(())
            })
        })
        .collect();

    // Meanwhile, check the sequence from this thread: LO and HI always belong together.
    let mut checks = 0;
    while !workers.iter().all(|w| w.is_finished()) {
        let _guard = dev.lock()?;
        let (lo, hi) = (dev.read_u32(SEQ_LO)?, dev.read_u32(SEQ_HI)?);
        assert!(
            lo == 0 && hi == 0 || hi == !lo,
            "torn sequence: {lo:#x} / {hi:#x}"
        );
        checks += 1;
    }
    for worker in workers {
        worker.join().expect("worker panicked")?;
    }

    let counters = dev.read_u32(COUNTERS)?;
    println!("{THREADS} threads x {ROUNDS} rounds: COUNTERS = {counters:#010x}, {checks} consistent sequence reads");
    let expected = (0..THREADS).fold(0, |acc, t| acc | ((ROUNDS & 0xFF) << (8 * t)));
    assert_eq!(counters, expected);
    Ok(())
}
