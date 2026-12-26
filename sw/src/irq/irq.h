#ifndef __IRQ_H__
#define __IRQ_H__

#include <stdint.h>

// Interrupt mask bits for set_irq_mask(): a set bit masks that source.
// Bit 3 + n is irq[n] in hw/rtl/periph_ss.sv; the lowest is served first, and a
// handler is never interrupted by another source.
#define IRQ_UART_RX     0x8   // 0 UART RX FIFO not empty
#define IRQ_UART_RX_ERR 0x10  // 1 UART frame error or overrun
#define IRQ_SPI_S       0x20  // 2 SPI slave:  also needs SPI_S_IRQ_EN
#define IRQ_SPI_M       0x40  // 3 SPI master: also needs CTRL.ie_* and IRQ_EN
#define IRQ_QSPI        0x80  // 4 QSPI:       also needs CTRL.ie_*
#define IRQ_GPIO        0x100 // 5 GPIO edges: also needs GPIO_IRQ_EN
#define IRQ_UART_TX     0x200 // 6 UART TX FIFO empty (true whenever idle)
#define IRQ_NUM         7

// Everything masked. Exceptions always trap, whatever the mask says.
#define INIT_IRQS_MASK 0xfffffff8

#ifdef IRQ_IMPL
extern uint32_t irq_mask;
#else
extern const uint32_t irq_mask;
#endif

uint32_t set_irq_mask(uint32_t new_mask);
// Mask or unmask some sources and leave the rest. Use these, not
// set_irq_mask(irq_mask | x), outside a handler: a default handler masks its
// own source, and a read of irq_mask taken before that would undo it.
// All three return the previous mask.
uint32_t irq_mask_bits(uint32_t mask);
uint32_t irq_unmask_bits(uint32_t mask);
void uart_rx_handler(uint8_t c);

// One per source, all weak. These are levels, so a handler must clear its event
// (or, for UART TX, fill the FIFO or mask the source) before it returns. The
// defaults mask the source, so an interrupt nobody handles fires once.
void uart_error_handler(uint32_t status);   // the UART STATUS that was read
void spi_s_irq_handler(void);
void spi_m_irq_handler(void);
void qspi_irq_handler(void);
void gpio_irq_handler(void);
void uart_tx_irq_handler(void);

uint32_t trap_exception(uint32_t mcause, uint32_t mepc);
void irq(uint32_t mcause, uint32_t mepc);

#endif // __IRQ_H__
