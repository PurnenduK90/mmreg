//! Named registers and bitfields with `Interface`, without generated code: runs on any machine.
//!
//! ```sh
//! cargo run --example named_registers
//! ```
//!
//! On hardware, drop `with_custom_mapper` and `with_force`: `Interface::new` then maps the window
//! at the physical address given (through the UIO device covering it, or `/dev/mem` in `debug`
//! builds) after the blueprint and pre-flight checks.

#[path = "common/mock.rs"]
mod mock;

use mmreg::{Interface, MmregError, Register, SubRegister};

fn main() -> Result<(), MmregError> {
    let registers = vec![
        Register::new(
            "ctrl",
            0x00,
            vec![
                SubRegister::new("enable", 0, 0), // bit 0
                SubRegister::new("reset", 1, 1),  // bit 1
                SubRegister::new("mode", 7, 4),   // bits [7:4]
            ],
        ),
        Register::new(
            "status",
            0x04,
            vec![
                SubRegister::new("ready", 0, 0),
                SubRegister::new("error", 3, 1),
            ],
        ),
    ];

    // A 0x100-byte window at 0xA000_0000, backed by memory here.
    let mut dev = Interface::new("axi_controller", 0xA000_0000, 0x100, registers)
        .with_custom_mapper(mock::PlainMemory::boxed())
        .with_force(true);

    // Validate and map once for a batch of accesses (otherwise the first access maps).
    dev.map()?;

    // Each bitfield write is a locked read-modify-write of only that field.
    dev.write_subregister("ctrl", "mode", 0x5)?;
    dev.write_subregister("ctrl", "enable", 1)?;
    let ctrl = dev.read_register("ctrl")?;
    println!("ctrl = {ctrl:#010x} (enable = 1, mode = 5)");
    assert_eq!(ctrl, 0x51);

    // Whole-register write, then decode fields from the value just read without another access.
    dev.write_register("status", 0b1011)?;
    let status = dev.read_register("status")?;
    let ready = dev.parse_subregister("status", "ready")?;
    let error = dev.parse_subregister("status", "error")?;
    println!("status = {status:#06b}: ready = {ready}, error = {error}");
    assert_eq!((ready, error), (1, 0b101));

    // A value wider than the field is masked to the field, so it never spills into neighbours:
    // bit 4 of 0x1F is dropped and `enable` (bit 0) and `reset` (bit 1) keep their values.
    dev.write_subregister("ctrl", "mode", 0x1F)?;
    let ctrl = dev.read_register("ctrl")?;
    println!(
        "ctrl = {ctrl:#010x} after write_subregister(ctrl.mode, 0x1F): mode = 0xF, enable kept"
    );
    assert_eq!(ctrl, 0xF1);

    // Unknown names list the ones that exist.
    let err = dev.read_register("irq").unwrap_err();
    println!("read_register(\"irq\") -> [{}]", err.code());

    // Also happens when `dev` is dropped.
    dev.unmap();
    Ok(())
}
