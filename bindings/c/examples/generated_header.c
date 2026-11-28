/*
 * Production pattern: a generated register header (acme_gpio_regs.h) plus libmmreg, on an
 * in-memory register window: runs without hardware.
 *
 *   cargo build --release -p mmreg-capi
 *   cc -Ibindings/c/include bindings/c/examples/generated_header.c target/release/libmmreg.a \
 *      -lgcc_s -lutil -lrt -lpthread -lm -ldl -lc -o generated_header && ./generated_header
 *
 * MMREG_O_MOCK backs the device with plain memory, which keeps what was written: a single-pulse bit
 * stays 1 instead of reading 0. That makes the access-type rule visible below. On hardware, open
 * the device with mmreg_open_uio("gpio0", 0) instead.
 */
#include "acme_gpio_regs.h"

#include <inttypes.h>
#include <stdio.h>

static int fail(const char *what) {
    fprintf(stderr, "%s failed [%s]: %s\n", what, mmreg_last_error_code(), mmreg_last_error());
    return 1;
}

static int read_ctrl(mmreg_dev *dev, uint32_t *ctrl) {
    return mmreg_rd32(dev, ACME_GPIO_CTRL, ctrl);
}

int main(void) {
    mmreg_dev *dev = mmreg_open_addr(0xA0010000u, ACME_GPIO_SIZE, MMREG_O_FORCE | MMREG_O_MOCK);
    if (!dev) {
        return fail("mmreg_open_addr");
    }
    int rc = 1;
    uint32_t ctrl = 0;

    /* Field writers: each changes only its field. */
    if (acme_gpio_ctrl_mode_write(dev, ACME_GPIO_CTRL_MODE_OPEN_DRAIN) || acme_gpio_ctrl_en_write(dev, 1u) ||
        read_ctrl(dev, &ctrl)) {
        rc = fail("CTRL field writes");
        goto out;
    }
    printf("CTRL = 0x%08" PRIx32 ": EN = %" PRIu32 ", MODE = %" PRIu32 " (OPEN_DRAIN)\n", ctrl,
           MMREG_FIELD(ctrl, ACME_GPIO_CTRL_EN_MASK, ACME_GPIO_CTRL_EN_SHIFT),
           MMREG_FIELD(ctrl, ACME_GPIO_CTRL_MODE_MASK, ACME_GPIO_CTRL_MODE_SHIFT));
    if (ctrl != 0x3u) {
        goto out;
    }

    /* Pulse RESTART: EN and MODE are kept. */
    if (acme_gpio_ctrl_restart_pulse(dev) || read_ctrl(dev, &ctrl)) {
        rc = fail("RESTART pulse");
        goto out;
    }
    printf("CTRL = 0x%08" PRIx32 " after the RESTART pulse (the mock keeps the 1; hardware reads 0)\n", ctrl);

    /* The next field write writes RESTART as 0 (WRITE0_MASK), so it never pulses it again. */
    if (acme_gpio_ctrl_en_write(dev, 1u) || read_ctrl(dev, &ctrl)) {
        rc = fail("CTRL.EN write");
        goto out;
    }
    printf("CTRL = 0x%08" PRIx32 " after writing EN: RESTART written as 0, not re-triggered\n", ctrl);
    if (ctrl != 0x3u) {
        goto out;
    }

    /* Register arrays: DEBOUNCE[i].CYCLES. */
    for (uint32_t i = 0; i < ACME_GPIO_DEBOUNCE_COUNT; i++) {
        if (acme_gpio_debounce_cycles_write(dev, i, 10u + i)) {
            rc = fail("DEBOUNCE write");
            goto out;
        }
    }
    uint32_t last = 0;
    if (mmreg_rd32(dev, ACME_GPIO_DEBOUNCE(ACME_GPIO_DEBOUNCE_COUNT - 1u), &last)) {
        rc = fail("DEBOUNCE read");
        goto out;
    }
    printf("DEBOUNCE[7].CYCLES = %" PRIu32 "\n", MMREG_FIELD(last, ACME_GPIO_DEBOUNCE_CYCLES_MASK, 0u));

    /* Interrupt handling: read the pending CHANGE bits, clear exactly those (write-1-to-clear). */
    uint32_t status = 0;
    if (mmreg_rd32(dev, ACME_GPIO_IRQ_STATUS, &status) ||
        acme_gpio_irq_status_change_clear(dev, MMREG_FIELD(status, ACME_GPIO_IRQ_STATUS_CHANGE_MASK, 0u))) {
        rc = fail("IRQ_STATUS clear");
        goto out;
    }

    rc = (last == 17u) ? 0 : 1;

out:
    mmreg_close(dev);
    return rc;
}
