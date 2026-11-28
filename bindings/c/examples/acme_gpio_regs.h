/*
 * Register header for the `acme,gpio-1.0` block, as a register generator emits it (the same
 * block as bindings/python/examples/blocks/acme,gpio-1.0.json). Production code compiles this in
 * and uses libmmreg for the access, locking and interrupts; nothing is parsed at run time.
 *
 * The field writers follow mmreg's access-type rules (docs/users/04-library-usage.md, "Access-Type
 * Rules for Code Generators"): every field write is a masked read-modify-write under the device
 * lock, and the mask also holds the register's `<REG>_WRITE0_MASK`: the bits that must be written
 * as 0 whatever they read (write-1-to-clear and single-pulse bits), so writing one field never
 * clears a pending interrupt or re-triggers a pulse.
 */
#ifndef ACME_GPIO_REGS_H
#define ACME_GPIO_REGS_H

#include "mmreg.h"

#include <stdint.h>

#define ACME_GPIO_SIZE 0x100u

/* VERSION (0x00, read-only) */
#define ACME_GPIO_VERSION             0x00u
#define ACME_GPIO_VERSION_MINOR_MASK  0x0000FFFFu
#define ACME_GPIO_VERSION_MINOR_SHIFT 0u
#define ACME_GPIO_VERSION_MAJOR_MASK  0xFFFF0000u
#define ACME_GPIO_VERSION_MAJOR_SHIFT 16u

/* CTRL (0x08): EN and MODE read-write, RESTART write-1 single pulse (reads 0) */
#define ACME_GPIO_CTRL                0x08u
#define ACME_GPIO_CTRL_EN_MASK        0x00000001u
#define ACME_GPIO_CTRL_EN_SHIFT       0u
#define ACME_GPIO_CTRL_MODE_MASK      0x00000006u
#define ACME_GPIO_CTRL_MODE_SHIFT     1u
#define ACME_GPIO_CTRL_MODE_PUSH_PULL  0u
#define ACME_GPIO_CTRL_MODE_OPEN_DRAIN 1u
#define ACME_GPIO_CTRL_RESTART_MASK   0x00000008u
#define ACME_GPIO_CTRL_RESTART_SHIFT  3u
#define ACME_GPIO_CTRL_WRITE0_MASK    ACME_GPIO_CTRL_RESTART_MASK

/* IN (0x14, read-only, changed by hardware) */
#define ACME_GPIO_IN                  0x14u

/* IRQ_STATUS (0x18): CHANGE write-1-to-clear */
#define ACME_GPIO_IRQ_STATUS              0x18u
#define ACME_GPIO_IRQ_STATUS_CHANGE_MASK  0x000000FFu
#define ACME_GPIO_IRQ_STATUS_CHANGE_SHIFT 0u
#define ACME_GPIO_IRQ_STATUS_WRITE0_MASK  ACME_GPIO_IRQ_STATUS_CHANGE_MASK

/* EVENT_FIFO (0x1C): read-to-clear, reading pops one event; never read-modify-written */
#define ACME_GPIO_EVENT_FIFO            0x1Cu
#define ACME_GPIO_EVENT_FIFO_PIN_MASK   0x00000007u
#define ACME_GPIO_EVENT_FIFO_PIN_SHIFT  0u
#define ACME_GPIO_EVENT_FIFO_VALID_MASK 0x80000000u

/* DEBOUNCE[0..7] (0x24 + 4 * i): CYCLES read-write, reset 4 */
#define ACME_GPIO_DEBOUNCE_COUNT          8u
#define ACME_GPIO_DEBOUNCE(i)             (0x24u + 4u * (uint32_t)(i))
#define ACME_GPIO_DEBOUNCE_CYCLES_MASK    0x000000FFu
#define ACME_GPIO_DEBOUNCE_CYCLES_SHIFT   0u

/* Field writers: 0 on success, -1 with mmreg_last_error() set. */

static inline int acme_gpio_ctrl_en_write(mmreg_dev *dev, uint32_t v) {
    return mmreg_update32(dev, ACME_GPIO_CTRL, ACME_GPIO_CTRL_EN_MASK | ACME_GPIO_CTRL_WRITE0_MASK,
                          MMREG_PREP(v, ACME_GPIO_CTRL_EN_MASK, ACME_GPIO_CTRL_EN_SHIFT), NULL);
}

static inline int acme_gpio_ctrl_mode_write(mmreg_dev *dev, uint32_t v) {
    return mmreg_update32(dev, ACME_GPIO_CTRL, ACME_GPIO_CTRL_MODE_MASK | ACME_GPIO_CTRL_WRITE0_MASK,
                          MMREG_PREP(v, ACME_GPIO_CTRL_MODE_MASK, ACME_GPIO_CTRL_MODE_SHIFT), NULL);
}

/* Single pulse: RESTART written 1, the other single-pulse bits 0, EN and MODE kept. */
static inline int acme_gpio_ctrl_restart_pulse(mmreg_dev *dev) {
    return mmreg_update32(dev, ACME_GPIO_CTRL, ACME_GPIO_CTRL_WRITE0_MASK, ACME_GPIO_CTRL_RESTART_MASK,
                          NULL);
}

/* Write-1-to-clear: clears the CHANGE bits in `bits`, leaves the other pending bits pending. */
static inline int acme_gpio_irq_status_change_clear(mmreg_dev *dev, uint32_t bits) {
    return mmreg_update32(dev, ACME_GPIO_IRQ_STATUS, ACME_GPIO_IRQ_STATUS_WRITE0_MASK,
                          bits & ACME_GPIO_IRQ_STATUS_CHANGE_MASK, NULL);
}

static inline int acme_gpio_debounce_cycles_write(mmreg_dev *dev, uint32_t i, uint32_t v) {
    return mmreg_update32(dev, ACME_GPIO_DEBOUNCE(i), ACME_GPIO_DEBOUNCE_CYCLES_MASK,
                          MMREG_PREP(v, ACME_GPIO_DEBOUNCE_CYCLES_MASK, ACME_GPIO_DEBOUNCE_CYCLES_SHIFT), NULL);
}

#endif /* ACME_GPIO_REGS_H */
