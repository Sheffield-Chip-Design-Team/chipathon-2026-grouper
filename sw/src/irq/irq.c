#define IRQ_IMPL // Don't mark as const for this file
#include "irq.h"
#undef IRQ_IMPL

#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "debug.h"

// Hazard3 external interrupt enable array: [31:16] is the 16-source window
// selected by [4:0]. All sources share mcause 11; meinext says which to serve.
#define CSR_MEIEA   0xbe0
#define CSR_MEINEXT 0xbe4   // [31] none, else the source number << 2

#define MCAUSE_INTERRUPT 0x80000000u

uint32_t irq_mask = INIT_IRQS_MASK;

// Called from the trap handler for every byte received. Weak, so a program can
// take the bytes itself.
__attribute__((weak)) void uart_rx_handler(uint8_t c) {
	(void) c;   // unused without -DDEBUG
	debug_char(c);
}

static void mask_source(uint32_t mask) { irq_mask_bits(mask); }

__attribute__((weak)) void spi_s_irq_handler(void)   { mask_source(IRQ_SPI_S); }
__attribute__((weak)) void spi_m_irq_handler(void)   { mask_source(IRQ_SPI_M); }
__attribute__((weak)) void qspi_irq_handler(void)    { mask_source(IRQ_QSPI); }
__attribute__((weak)) void gpio_irq_handler(void)    { mask_source(IRQ_GPIO); }
__attribute__((weak)) void uart_tx_irq_handler(void) { mask_source(IRQ_UART_TX); }

__attribute__((weak)) void uart_error_handler(uint32_t raw) {
	uart_status_t status = { .raw = raw };

	if (status.s.status_rx_frame_error != 0) {
		debug_str("[UART-RX-ERR-IRQ]");
		if (status.s.status_rx_break != 0) {
			// Stop the simulation
			debug(0xff, 0xDEAD600D);
		}
	}
	if (status.s.status_rx_overrun != 0) {
		// A received byte was dropped: the RX FIFO was full.
		debug_str("[UART-RX-OVERRUN]");
	}
}

// Called for every exception before the fatal report. Return the address to
// resume at, or 0 for the report. Weak, so a test can expect a fault.
__attribute__((weak)) uint32_t trap_exception(uint32_t mcause, uint32_t mepc) {
	(void) mcause;
	(void) mepc;
	return 0;
}

// keep, then set: new mask = (irq_mask & keep) | set, read and written with
// interrupts off, so a handler that masks its own source in between is kept.
static uint32_t update_irq_mask(uint32_t keep, uint32_t set) {
	uint32_t mstatus;

	// Interrupts off while irq_mask and meiea disagree: the trap handler reads
	// irq_mask, and a default handler changes both. With a byte already waiting,
	// enabling UART RX used to trap in between, see it as masked, leave the byte
	// and so trap for ever. Called from a handler, they are off already.
	__asm__ volatile ("csrrci %0, mstatus, 8" : "=r" (mstatus) :: "memory");
	uint32_t old_mask = irq_mask;
	uint32_t new_mask = (old_mask & keep) | set;
	uint32_t enable = (~new_mask / IRQ_UART_RX) & ((1u << IRQ_NUM) - 1);
	irq_mask = new_mask;
	__asm__ volatile ("csrw %0, %1" :: "i" (CSR_MEIEA), "r" (enable << 16) : "memory");
	__asm__ volatile ("csrs mstatus, %0" :: "r" (mstatus & 8) : "memory");
	return old_mask;
}

uint32_t set_irq_mask(uint32_t new_mask) { return update_irq_mask(0, new_mask); }
uint32_t irq_mask_bits(uint32_t mask)    { return update_irq_mask(~0u, mask); }
uint32_t irq_unmask_bits(uint32_t mask)  { return update_irq_mask(~mask, 0); }

static void uart_irq(void) {
	// Reading STATUS clears its error bits, so every read is checked for
	// them: an error that arrives while the FIFO drains is reported too.
	for (;;) {
		uart_status_t status = uart_status();

		if (status.s.status_rx_frame_error != 0 || status.s.status_rx_overrun != 0)
			uart_error_handler(status.raw);

		if ((irq_mask & IRQ_UART_RX) != 0 || status.s.status_rx_empty != 0)
			return;
		uart_rx_handler(uart_rx());
	}
}

void irq(uint32_t mcause, uint32_t mepc) {
	debug(0xfe, mcause);

	if ((mcause & MCAUSE_INTERRUPT) != 0) {
		uint32_t next;
		__asm__ volatile ("csrr %0, %1" : "=r" (next) : "i" (CSR_MEINEXT));
		// Bit 31: the event went away between the trap and here.
		if ((next >> 31) != 0) return;

		switch (next >> 2) {
		case 0:
		case 1:  uart_irq();            break;
		case 2:  spi_s_irq_handler();   break;
		case 3:  spi_m_irq_handler();   break;
		case 4:  qspi_irq_handler();    break;
		case 5:  gpio_irq_handler();    break;
		default: uart_tx_irq_handler(); break;
		}
		return;
	}

	// An exception. mepc is the faulting instruction itself. A program that
	// expects one (sw/tests/test_bus_fault.c) resumes where its hook says.
	uint32_t resume = trap_exception(mcause, mepc);
	if (resume != 0) {
		__asm__ volatile ("csrw mepc, %0" :: "r" (resume));
		return;
	}

	// Re-entry guard: a fault inside the report must not recurse.
	static bool faulting = false;
	if (faulting) g_sim_exit();
	faulting = true;

	debug(0xff, mepc);
	printf("\nFATAL: exception %u at pc 0x%08x\n",
	       (unsigned) mcause, (unsigned) mepc);
	g_sim_exit();
}
