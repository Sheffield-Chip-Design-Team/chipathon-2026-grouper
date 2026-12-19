#ifndef __QSPI_H__
#define __QSPI_H__

#include <stdint.h>
#include <stdbool.h>

#include "config.h"
#include "greg.h"

// ahb_qspi holds the PSRAM's CE# low for at most 68 HCLK cycles (proven exact
// by formal). That meets the APS6404L's tCEM (8 us) at 8.5 MHz or faster
// (docs/blocks/qspi/index.md).
#if SYS_CLK_HZ < 8500000
#warning "SYS_CLK_HZ < 8.5 MHz: PSRAM accesses through the QSPI can exceed tCEM (8 us)"
#endif

// QSPI register addresses.
// Matches hw/rtl/qspi/ahb_qspi.sv.
#define QSPI_CTRL_ADDR    (AHB_QSPI_BASE + 0x00)
#define QSPI_CMD_ADDR     (AHB_QSPI_BASE + 0x04)
#define QSPI_STATUS_ADDR  (AHB_QSPI_BASE + 0x08)
#define QSPI_ADDR_ADDR    (AHB_QSPI_BASE + 0x0C)
#define QSPI_DATA_ADDR    (AHB_QSPI_BASE + 0x10)
#define QSPI_MEMCFG_ADDR  (AHB_QSPI_BASE + 0x14)

// MEMCFG: the memory window's target (bit 0, 0=PSRAM 1=NOR) and the wait
// cycles of a QPI window read (bits 15:8). Resets to PSRAM, 6 wait cycles.
#define QSPI_MEMCFG(target_nor, dummy) (((target_nor) ? 1u : 0u) | ((uint32_t)(dummy) << 8))

// CTRL register.
typedef union {
    uint32_t raw;
    struct {
        uint32_t cpha           : 1;  // bit 0
        uint32_t cpol           : 1;  // bit 1
        uint32_t quad_mode      : 1;  // bit 2
        uint32_t flash_write_en : 1;  // bit 3
        uint32_t ie_done        : 1;  // bit 4
        uint32_t ie_err         : 1;  // bit 5
        uint32_t reserved0      : 2;  // bits 7:6
        uint32_t clkdiv         : 8;  // bits 15:8
        uint32_t reserved1      : 16; // bits 31:16
    } s;
} qspi_ctrl_t;

// CMD register.
// DIR applies only to the DATA phase:
//   0 = transmit data
//   1 = receive data
typedef union {
    uint32_t raw;
    struct {
        uint32_t start     : 1;  // bit 0
        uint32_t dir       : 1;  // bit 1
        uint32_t addr_en   : 1;  // bit 2
        uint32_t data_en   : 1;  // bit 3
        uint32_t target    : 1;  // bit 4: 0=PSRAM, 1=NOR
        uint32_t reserved0 : 3;  // bits 7:5
        uint32_t dummy     : 8;  // bits 15:8
        uint32_t opcode    : 8;  // bits 23:16
        uint32_t reserved1 : 8;  // bits 31:24
    } s;
} qspi_cmd_t;

// STATUS register.
typedef union {
    uint32_t raw;
    struct {
        uint32_t busy          : 1;  // bit 0
        uint32_t init_done     : 1;  // bit 1
        uint32_t done          : 1;  // bit 2
        uint32_t rx_valid      : 1;  // bit 3
        uint32_t cfg_err       : 1;  // bit 4
        uint32_t write_blocked : 1;  // bit 5
        uint32_t addr_err      : 1;  // bit 6
        uint32_t reserved      : 25;
    } s;
} qspi_status_t;

// Configure the static QSPI operating mode.
void qspi_config(uint8_t clkdiv, bool quad_mode, bool mode3);

// Read the current STATUS register.
qspi_status_t qspi_status(void);

// Execute one arbitrary QSPI command.
// data points to the 32-bit word to transmit when read=false.
// For a read, the received 32-bit word is written back through data.
// Returns false if the transaction does not complete before timeout_cycles.
// Put an APS6404L on CE#0 into QPI mode and leave the controller in QPI,
// mode 0, CLKDIV 0. Exits QPI first (0xF5 sent in QPI): a reset that does not
// power the PSRAM down leaves it in QPI, where the single-bit 0x35 would arrive
// as a 4-bit command. A device already in SPI mode sees two SCK of the 0xF5
// and ignores it. False if either command is refused or times out.
bool qspi_psram_enter_qpi(void);

bool qspi_command(
    uint8_t opcode,
    bool read,
    bool addr_en,
    uint32_t address,
    bool data_en,
    uint8_t dummy,
    bool target_nor,
    uint32_t *data,
    uint32_t timeout_cycles
);

#endif // __QSPI_H__
