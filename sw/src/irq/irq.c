#define IRQ_IMPL // Don't mark as const for this file
#include "irq.h"
#undef IRQ_IMPL

#include <stdbool.h>

#include "grouper_std_lib.h"
#include "uart.h"
#include "debug.h"

// Hazard3 external interrupt enable array: [31:16] is the 16-source window
// selected by [4:0]. Source 0 is UART RX, source 1 UART error (cpu_ss irq[]).
#define CSR_MEIEA 0xbe0

#define MCAUSE_INTERRUPT 0x80000000u

uint32_t irq_mask = INIT_IRQS_MASK;

// Called from the trap handler for every byte received. Weak, so a program can
// take the bytes itself.
__attribute__((weak)) void uart_rx_handler(uint8_t c) {
	(void) c;   // unused without -DDEBUG
	debug_char(c);
}

// Called for every exception before the fatal report. Return the address to
// resume at, or 0 for the report. Weak, so a test can expect a fault.
__attribute__((weak)) uint32_t trap_exception(uint32_t mcause, uint32_t mepc) {
	(void) mcause;
	(void) mepc;
	return 0;
}

uint32_t set_irq_mask(uint32_t new_mask) {
	uint32_t old_mask = irq_mask;
	uint32_t enable = (~new_mask / IRQ_UART_RX) & 0x3;

	__asm__ volatile ("csrw %0, %1" :: "i" (CSR_MEIEA), "r" (enable << 16));
	irq_mask = new_mask;
	return old_mask;
}

void irq(uint32_t mcause, uint32_t mepc) {
	debug(0xfe, mcause);

	if ((mcause & MCAUSE_INTERRUPT) != 0) {
		// Both sources share mcause 11, so look at the status. Reading it
		// also clears the error bits, so read it once per pass.
		uart_status_t status = uart_status();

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

		if ((irq_mask & IRQ_UART_RX) == 0) {
			while (uart_status().s.status_rx_empty == 0) {
				uart_rx_handler(uart_rx());
			}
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
