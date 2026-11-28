//! Plain-memory register window shared by the mock examples (not an example itself: Cargo only
//! builds `examples/*.rs` and `examples/*/main.rs`).

use mmreg::{MemoryMapper, MmregError, Width};
use std::sync::{Arc, Mutex};

/// Memory standing in for a peripheral: every register keeps what was last written.
#[derive(Default)]
pub struct PlainMemory {
    regs: Arc<Mutex<Vec<u8>>>,
    mapped: bool,
}

impl PlainMemory {
    pub fn boxed() -> Box<dyn MemoryMapper> {
        Box::new(Self::default())
    }
}

impl MemoryMapper for PlainMemory {
    fn map(&mut self, _address: u64, size: usize) -> Result<(), MmregError> {
        self.regs
            .lock()
            .unwrap_or_else(|e| e.into_inner())
            .resize(size, 0);
        self.mapped = true;
        Ok(())
    }

    fn unmap(&mut self) {
        self.mapped = false;
    }

    fn is_mapped(&self) -> bool {
        self.mapped
    }

    fn read(&self, offset: u32, width: Width) -> u64 {
        let mem = self.regs.lock().unwrap_or_else(|e| e.into_inner());
        let at = offset as usize;
        let mut buf = [0u8; 8];
        buf[..width.bytes()].copy_from_slice(&mem[at..at + width.bytes()]);
        u64::from_le_bytes(buf)
    }

    fn write(&self, offset: u32, width: Width, value: u64) {
        let mut mem = self.regs.lock().unwrap_or_else(|e| e.into_inner());
        let at = offset as usize;
        mem[at..at + width.bytes()].copy_from_slice(&value.to_le_bytes()[..width.bytes()]);
    }
}
