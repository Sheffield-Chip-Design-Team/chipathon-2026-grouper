#ifndef __IRQ_H__
#define __IRQ_H__

#include <stdint.h>

// Interrupt mask bits for set_irq_mask(): a set bit masks that source.
#define IRQ_UART_RX     0x8  // UART RX FIFO not empty
#define IRQ_UART_RX_ERR 0x10 // UART frame error

// Everything masked. Exceptions always trap, whatever the mask says.
#define INIT_IRQS_MASK 0xfffffff8

#ifdef IRQ_IMPL
extern uint32_t irq_mask;
#else
extern const uint32_t irq_mask;
#endif

uint32_t set_irq_mask(uint32_t new_mask);
void uart_rx_handler(uint8_t c);
uint32_t trap_exception(uint32_t mcause, uint32_t mepc);
void irq(uint32_t mcause, uint32_t mepc);

#endif // __IRQ_H__
