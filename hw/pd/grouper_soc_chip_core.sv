// SPDX-FileCopyrightText: © 2025 XXX Authors
// SPDX-License-Identifier: Apache-2.0
//
// grouper_soc_chip_core - the hardened macro, and the top level of the
// LibreLane classic flow (librelane/classic/config.yaml).
//
// It wraps grouper_soc_top in a flat pad-facing port list: every pad-facing
// port is a single signal, so the macro's boundary is one net per pad line
// rather than a bus. The GPIO pad map is the concatenations in the instance
// below - pad index N is gpio[N] - and there is nothing else to it.
//
// Only GPIO is configurable at run time, but every pad the integration DEF
// names (hw/pd/integration/A12) needs its full control set on this boundary:
// uart_tx_*, the PU/PD pulls on clk/rst_n/uart_rx, and PDRV0/1 on every bidir
// pad. The fixed ones are tied to constants here. chip_top still owns every
// spare pad in the slot. That keeps this port
// list independent of which slot the padring is built for, and it is why the
// pad budget is fixed here rather than parameterised (a flat port list cannot
// be).
//
// Pad-control port names are <pad name>_<SIGNAL>, with the signal in upper
// case (gpio_1_PD, gpio_1_PU, ...). Case matters: the chipathon automatic
// integration matches these names exactly.
//
//   gpio_0_{IN,OUT,OE,CS,SL,IE,PU,PD} .. gpio_19_*  bidir pads 0-19

`default_nettype none

module grouper_soc_chip_core (
    input  wire clk,               // clock
    input  wire rst_n,             // reset (active low)

    // --- UART ---------------------------------------------------------------
    input  wire jtag_tck,
    output wire jtag_tck_PU,
    output wire jtag_tck_PD,
    input  wire jtag_tms,
    output wire jtag_tms_PU,
    output wire jtag_tms_PD,
    input  wire jtag_tdi,
    output wire jtag_tdi_PU,
    output wire jtag_tdi_PD,
    output wire jtag_tdo_OUT,
    output wire jtag_tdo_OE,
    output wire jtag_tdo_CS,
    output wire jtag_tdo_SL,
    output wire jtag_tdo_IE,
    output wire jtag_tdo_PU,
    output wire jtag_tdo_PD,
    output wire jtag_tdo_PDRV0,
    output wire jtag_tdo_PDRV1,
    input  wire jtag_tdo_IN,

    input  wire uart_rx,           // from an input-only pad
    output wire uart_tx_OUT,       // uart_tx pad: a bidir pad held as an output
    output wire uart_tx_OE,
    output wire uart_tx_CS,
    output wire uart_tx_SL,
    output wire uart_tx_IE,
    output wire uart_tx_PU,
    output wire uart_tx_PD,
    output wire uart_tx_PDRV0,
    output wire uart_tx_PDRV1,
    input  wire uart_tx_IN,        // unused: input buffer is off (IE=0)

    // --- Pull controls on the input-only pads (all tied off) -----------------
    output wire clk_PU,
    output wire clk_PD,
    output wire rst_n_PU,
    output wire rst_n_PD,
    output wire uart_rx_PU,
    output wire uart_rx_PD,

    // --- Bidirectional pads -------------------------------------------------
    //   *_in  Input value                
    //   *_ie  Input enable
    //   *_out Output value               
    //  *_pu Pull-up
    //   *_oe  Output enable              
    //   *_pd Pull-down
    //   *_cs  Input type (0=CMOS Buffer, 1=Schmitt Trigger)
    //   *_sl  Slew rate  (0=fast, 1=slow)

    input  wire gpio_0_IN,    // gpio_0 PAD
    output wire gpio_0_OUT,
    output wire gpio_0_OE,
    output wire gpio_0_CS,
    output wire gpio_0_SL,
    output wire gpio_0_IE,
    output wire gpio_0_PU,
    output wire gpio_0_PD,
    output wire gpio_0_PDRV0,
    output wire gpio_0_PDRV1,

    input  wire gpio_1_IN,    // gpio_1 PAD
    output wire gpio_1_OUT,
    output wire gpio_1_OE,
    output wire gpio_1_CS,
    output wire gpio_1_SL,
    output wire gpio_1_IE,
    output wire gpio_1_PU,
    output wire gpio_1_PD,
    output wire gpio_1_PDRV0,
    output wire gpio_1_PDRV1,

    input  wire gpio_2_IN,    // gpio_2 PAD
    output wire gpio_2_OUT,
    output wire gpio_2_OE,
    output wire gpio_2_CS,
    output wire gpio_2_SL,
    output wire gpio_2_IE,
    output wire gpio_2_PU,
    output wire gpio_2_PD,
    output wire gpio_2_PDRV0,
    output wire gpio_2_PDRV1,

    input  wire gpio_3_IN,    // gpio_3 PAD
    output wire gpio_3_OUT,
    output wire gpio_3_OE,
    output wire gpio_3_CS,
    output wire gpio_3_SL,
    output wire gpio_3_IE,
    output wire gpio_3_PU,
    output wire gpio_3_PD,
    output wire gpio_3_PDRV0,
    output wire gpio_3_PDRV1,

    input  wire gpio_4_IN,    // gpio_4 PAD
    output wire gpio_4_OUT,
    output wire gpio_4_OE,
    output wire gpio_4_CS,
    output wire gpio_4_SL,
    output wire gpio_4_IE,
    output wire gpio_4_PU,
    output wire gpio_4_PD,
    output wire gpio_4_PDRV0,
    output wire gpio_4_PDRV1,

    input  wire gpio_5_IN,    // gpio_5 PAD
    output wire gpio_5_OUT,
    output wire gpio_5_OE,
    output wire gpio_5_CS,
    output wire gpio_5_SL,
    output wire gpio_5_IE,
    output wire gpio_5_PU,
    output wire gpio_5_PD,
    output wire gpio_5_PDRV0,
    output wire gpio_5_PDRV1,

    input  wire gpio_6_IN,    // gpio_6 PAD
    output wire gpio_6_OUT,
    output wire gpio_6_OE,
    output wire gpio_6_CS,
    output wire gpio_6_SL,
    output wire gpio_6_IE,
    output wire gpio_6_PU,
    output wire gpio_6_PD,
    output wire gpio_6_PDRV0,
    output wire gpio_6_PDRV1,

    input  wire gpio_7_IN,    // gpio_7 PAD
    output wire gpio_7_OUT,
    output wire gpio_7_OE,
    output wire gpio_7_CS,
    output wire gpio_7_SL,
    output wire gpio_7_IE,
    output wire gpio_7_PU,
    output wire gpio_7_PD,
    output wire gpio_7_PDRV0,
    output wire gpio_7_PDRV1,

    input  wire gpio_8_IN,    // gpio_8 PAD
    output wire gpio_8_OUT,
    output wire gpio_8_OE,
    output wire gpio_8_CS,
    output wire gpio_8_SL,
    output wire gpio_8_IE,
    output wire gpio_8_PU,
    output wire gpio_8_PD,
    output wire gpio_8_PDRV0,
    output wire gpio_8_PDRV1,

    input  wire gpio_9_IN,    // gpio_9 PAD
    output wire gpio_9_OUT,
    output wire gpio_9_OE,
    output wire gpio_9_CS,
    output wire gpio_9_SL,
    output wire gpio_9_IE,
    output wire gpio_9_PU,
    output wire gpio_9_PD,
    output wire gpio_9_PDRV0,
    output wire gpio_9_PDRV1,

    input  wire gpio_10_IN,   // gpio_10 PAD
    output wire gpio_10_OUT,
    output wire gpio_10_OE,
    output wire gpio_10_CS,
    output wire gpio_10_SL,
    output wire gpio_10_IE,
    output wire gpio_10_PU,
    output wire gpio_10_PD,
    output wire gpio_10_PDRV0,
    output wire gpio_10_PDRV1,

    input  wire gpio_11_IN,   // gpio_11 PAD
    output wire gpio_11_OUT,
    output wire gpio_11_OE,
    output wire gpio_11_CS,
    output wire gpio_11_SL,
    output wire gpio_11_IE,
    output wire gpio_11_PU,
    output wire gpio_11_PD,
    output wire gpio_11_PDRV0,
    output wire gpio_11_PDRV1,

    input  wire gpio_12_IN,   // gpio_12 PAD
    output wire gpio_12_OUT,
    output wire gpio_12_OE,
    output wire gpio_12_CS,
    output wire gpio_12_SL,
    output wire gpio_12_IE,
    output wire gpio_12_PU,
    output wire gpio_12_PD,
    output wire gpio_12_PDRV0,
    output wire gpio_12_PDRV1,

    input  wire gpio_13_IN,   // gpio_13 PAD
    output wire gpio_13_OUT,
    output wire gpio_13_OE,
    output wire gpio_13_CS,
    output wire gpio_13_SL,
    output wire gpio_13_IE,
    output wire gpio_13_PU,
    output wire gpio_13_PD,
    output wire gpio_13_PDRV0,
    output wire gpio_13_PDRV1,

    input  wire gpio_14_IN,   // gpio_14 PAD
    output wire gpio_14_OUT,
    output wire gpio_14_OE,
    output wire gpio_14_CS,
    output wire gpio_14_SL,
    output wire gpio_14_IE,
    output wire gpio_14_PU,
    output wire gpio_14_PD,
    output wire gpio_14_PDRV0,
    output wire gpio_14_PDRV1,

    input  wire gpio_15_IN,   // gpio_15 PAD
    output wire gpio_15_OUT,
    output wire gpio_15_OE,
    output wire gpio_15_CS,
    output wire gpio_15_SL,
    output wire gpio_15_IE,
    output wire gpio_15_PU,
    output wire gpio_15_PD,
    output wire gpio_15_PDRV0,
    output wire gpio_15_PDRV1,

    input  wire gpio_16_IN,   // gpio_16 PAD
    output wire gpio_16_OUT,
    output wire gpio_16_OE,
    output wire gpio_16_CS,
    output wire gpio_16_SL,
    output wire gpio_16_IE,
    output wire gpio_16_PU,
    output wire gpio_16_PD,
    output wire gpio_16_PDRV0,
    output wire gpio_16_PDRV1,

    input  wire gpio_17_IN,   // gpio_17 PAD
    output wire gpio_17_OUT,
    output wire gpio_17_OE,
    output wire gpio_17_CS,
    output wire gpio_17_SL,
    output wire gpio_17_IE,
    output wire gpio_17_PU,
    output wire gpio_17_PD,
    output wire gpio_17_PDRV0,
    output wire gpio_17_PDRV1,

    input  wire gpio_18_IN,   // gpio_18 PAD
    output wire gpio_18_OUT,
    output wire gpio_18_OE,
    output wire gpio_18_CS,
    output wire gpio_18_SL,
    output wire gpio_18_IE,
    output wire gpio_18_PU,
    output wire gpio_18_PD,
    output wire gpio_18_PDRV0,
    output wire gpio_18_PDRV1,

    input  wire gpio_19_IN,   // gpio_19 PAD
    output wire gpio_19_OUT,
    output wire gpio_19_OE,
    output wire gpio_19_CS,
    output wire gpio_19_SL,
    output wire gpio_19_IE,
    output wire gpio_19_PU,
    output wire gpio_19_PD,
    output wire gpio_19_PDRV0,
    output wire gpio_19_PDRV1

);

`ifdef GROUPER_LITE
    // Slim variant: the CS/SL/PU/PD pad controls are constants (CMOS input, fast
    // slew, no pulls) so their registers and routing are dropped, but every port
    // is kept for the integration DEF. soc_top's outputs go to unused nets.
    wire [19:0] lite_nc_cs, lite_nc_sl, lite_nc_pu, lite_nc_pd;
`endif

    // --- Grouper SoC --------------------------------------------------------
    //
    // Instance name is load-bearing: librelane/classic/config.yaml places the
    // SRAM macros by their full flattened path from this module, which starts
    // u_grouper_soc_top...
    //
    // The concatenations are the GPIO pad map: bit N of each vector is the pad
    // named gpio_N_*.

    grouper_soc_top #(
        .NUM_GPIO       (20)
    ) u_grouper_soc_top (
        .clk            (clk),
        .async_rst_n    (rst_n),

        .jtag_tck       (jtag_tck),
        .jtag_tms       (jtag_tms),
        .jtag_tdi       (jtag_tdi),
        .jtag_tdo       (jtag_tdo_OUT),
        .uart_tx        (uart_tx_OUT),
        .uart_rx        (uart_rx),

        .gpio_in        ({gpio_19_IN, gpio_18_IN, gpio_17_IN, gpio_16_IN, gpio_15_IN,
                             gpio_14_IN, gpio_13_IN, gpio_12_IN, gpio_11_IN, gpio_10_IN,
                             gpio_9_IN, gpio_8_IN, gpio_7_IN, gpio_6_IN, gpio_5_IN,
                             gpio_4_IN, gpio_3_IN, gpio_2_IN, gpio_1_IN, gpio_0_IN}),

        .gpio_out       ({gpio_19_OUT, gpio_18_OUT, gpio_17_OUT, gpio_16_OUT, gpio_15_OUT,
                             gpio_14_OUT, gpio_13_OUT, gpio_12_OUT, gpio_11_OUT, gpio_10_OUT,
                             gpio_9_OUT, gpio_8_OUT, gpio_7_OUT, gpio_6_OUT, gpio_5_OUT,
                             gpio_4_OUT, gpio_3_OUT, gpio_2_OUT, gpio_1_OUT, gpio_0_OUT}),

        .gpio_oe        ({gpio_19_OE, gpio_18_OE, gpio_17_OE, gpio_16_OE, gpio_15_OE,
                             gpio_14_OE, gpio_13_OE, gpio_12_OE, gpio_11_OE, gpio_10_OE,
                             gpio_9_OE, gpio_8_OE, gpio_7_OE, gpio_6_OE, gpio_5_OE,
                             gpio_4_OE, gpio_3_OE, gpio_2_OE, gpio_1_OE, gpio_0_OE}),

`ifdef GROUPER_LITE
        .gpio_cs        (lite_nc_cs),
`else
        .gpio_cs        ({gpio_19_CS, gpio_18_CS, gpio_17_CS, gpio_16_CS, gpio_15_CS,
                             gpio_14_CS, gpio_13_CS, gpio_12_CS, gpio_11_CS, gpio_10_CS,
                             gpio_9_CS, gpio_8_CS, gpio_7_CS, gpio_6_CS, gpio_5_CS,
                             gpio_4_CS, gpio_3_CS, gpio_2_CS, gpio_1_CS, gpio_0_CS}),
`endif

`ifdef GROUPER_LITE
        .gpio_sl        (lite_nc_sl),
`else
        .gpio_sl        ({gpio_19_SL, gpio_18_SL, gpio_17_SL, gpio_16_SL, gpio_15_SL,
                             gpio_14_SL, gpio_13_SL, gpio_12_SL, gpio_11_SL, gpio_10_SL,
                             gpio_9_SL, gpio_8_SL, gpio_7_SL, gpio_6_SL, gpio_5_SL,
                             gpio_4_SL, gpio_3_SL, gpio_2_SL, gpio_1_SL, gpio_0_SL}),
`endif

        .gpio_ie        ({gpio_19_IE, gpio_18_IE, gpio_17_IE, gpio_16_IE, gpio_15_IE,
                             gpio_14_IE, gpio_13_IE, gpio_12_IE, gpio_11_IE, gpio_10_IE,
                             gpio_9_IE, gpio_8_IE, gpio_7_IE, gpio_6_IE, gpio_5_IE,
                             gpio_4_IE, gpio_3_IE, gpio_2_IE, gpio_1_IE, gpio_0_IE}),

`ifdef GROUPER_LITE
        .gpio_pu        (lite_nc_pu),
`else
        .gpio_pu        ({gpio_19_PU, gpio_18_PU, gpio_17_PU, gpio_16_PU, gpio_15_PU,
                             gpio_14_PU, gpio_13_PU, gpio_12_PU, gpio_11_PU, gpio_10_PU,
                             gpio_9_PU, gpio_8_PU, gpio_7_PU, gpio_6_PU, gpio_5_PU,
                             gpio_4_PU, gpio_3_PU, gpio_2_PU, gpio_1_PU, gpio_0_PU}),
`endif

`ifdef GROUPER_LITE
        .gpio_pd        (lite_nc_pd)
`else
        .gpio_pd        ({gpio_19_PD, gpio_18_PD, gpio_17_PD, gpio_16_PD, gpio_15_PD,
                             gpio_14_PD, gpio_13_PD, gpio_12_PD, gpio_11_PD, gpio_10_PD,
                             gpio_9_PD, gpio_8_PD, gpio_7_PD, gpio_6_PD, gpio_5_PD,
                             gpio_4_PD, gpio_3_PD, gpio_2_PD, gpio_1_PD, gpio_0_PD})
`endif
    );

    // --- Constant pad controls ----------------------------------------------
    // JTAG pads: TCK/TMS/TDI inputs, TDO a permanent output. TCK pulls down,
    // TMS and TDI pull up, so an unconnected port stays in reset/idle.
    assign jtag_tck_PU = 1'b0; assign jtag_tck_PD = 1'b1;
    assign jtag_tms_PU = 1'b1; assign jtag_tms_PD = 1'b0;
    assign jtag_tdi_PU = 1'b1; assign jtag_tdi_PD = 1'b0;
    assign jtag_tdo_OE = 1'b1;    assign jtag_tdo_CS = 1'b0;
    assign jtag_tdo_SL = 1'b0;    assign jtag_tdo_IE = 1'b0;
    assign jtag_tdo_PU = 1'b0;    assign jtag_tdo_PD = 1'b0;
    assign jtag_tdo_PDRV0 = 1'b0; assign jtag_tdo_PDRV1 = 1'b0;
    wire unused_jtag_tdo_in = jtag_tdo_IN;

    // uart_tx: permanent output, input buffer off, CMOS, fast slew, no pulls.
    assign uart_tx_OE = 1'b1;
    assign uart_tx_CS = 1'b0;
    assign uart_tx_SL = 1'b0;
    assign uart_tx_IE = 1'b0;
    assign uart_tx_PU = 1'b0;
    assign uart_tx_PD = 1'b0;
    wire unused_uart_tx_in = uart_tx_IN;

    // Input-only pads: pulls off.
    assign clk_PU = 1'b0;   assign clk_PD = 1'b0;
    assign rst_n_PU = 1'b0; assign rst_n_PD = 1'b0;
    assign uart_rx_PU = 1'b0; assign uart_rx_PD = 1'b0;

    // Pad drive strength. Tied to 2'b00 on every bidir pad: the core has no
    // register for it and chip_top never wired it before.
    assign uart_tx_PDRV0 = 1'b0; assign uart_tx_PDRV1 = 1'b0;
    assign gpio_0_PDRV0 = 1'b0; assign gpio_0_PDRV1 = 1'b0;
    assign gpio_1_PDRV0 = 1'b0; assign gpio_1_PDRV1 = 1'b0;
    assign gpio_2_PDRV0 = 1'b0; assign gpio_2_PDRV1 = 1'b0;
    assign gpio_3_PDRV0 = 1'b0; assign gpio_3_PDRV1 = 1'b0;
    assign gpio_4_PDRV0 = 1'b0; assign gpio_4_PDRV1 = 1'b0;
    assign gpio_5_PDRV0 = 1'b0; assign gpio_5_PDRV1 = 1'b0;
    assign gpio_6_PDRV0 = 1'b0; assign gpio_6_PDRV1 = 1'b0;
    assign gpio_7_PDRV0 = 1'b0; assign gpio_7_PDRV1 = 1'b0;
    assign gpio_8_PDRV0 = 1'b0; assign gpio_8_PDRV1 = 1'b0;
    assign gpio_9_PDRV0 = 1'b0; assign gpio_9_PDRV1 = 1'b0;
    assign gpio_10_PDRV0 = 1'b0; assign gpio_10_PDRV1 = 1'b0;
    assign gpio_11_PDRV0 = 1'b0; assign gpio_11_PDRV1 = 1'b0;
    assign gpio_12_PDRV0 = 1'b0; assign gpio_12_PDRV1 = 1'b0;
    assign gpio_13_PDRV0 = 1'b0; assign gpio_13_PDRV1 = 1'b0;
    assign gpio_14_PDRV0 = 1'b0; assign gpio_14_PDRV1 = 1'b0;
    assign gpio_15_PDRV0 = 1'b0; assign gpio_15_PDRV1 = 1'b0;
    assign gpio_16_PDRV0 = 1'b0; assign gpio_16_PDRV1 = 1'b0;
    assign gpio_17_PDRV0 = 1'b0; assign gpio_17_PDRV1 = 1'b0;
    assign gpio_18_PDRV0 = 1'b0; assign gpio_18_PDRV1 = 1'b0;
    assign gpio_19_PDRV0 = 1'b0; assign gpio_19_PDRV1 = 1'b0;

`ifdef GROUPER_LITE
    assign gpio_0_CS = 1'b0; assign gpio_0_SL = 1'b0; assign gpio_0_PU = 1'b0; assign gpio_0_PD = 1'b0;
    assign gpio_1_CS = 1'b0; assign gpio_1_SL = 1'b0; assign gpio_1_PU = 1'b0; assign gpio_1_PD = 1'b0;
    assign gpio_2_CS = 1'b0; assign gpio_2_SL = 1'b0; assign gpio_2_PU = 1'b0; assign gpio_2_PD = 1'b0;
    assign gpio_3_CS = 1'b0; assign gpio_3_SL = 1'b0; assign gpio_3_PU = 1'b0; assign gpio_3_PD = 1'b0;
    assign gpio_4_CS = 1'b0; assign gpio_4_SL = 1'b0; assign gpio_4_PU = 1'b0; assign gpio_4_PD = 1'b0;
    assign gpio_5_CS = 1'b0; assign gpio_5_SL = 1'b0; assign gpio_5_PU = 1'b0; assign gpio_5_PD = 1'b0;
    assign gpio_6_CS = 1'b0; assign gpio_6_SL = 1'b0; assign gpio_6_PU = 1'b0; assign gpio_6_PD = 1'b0;
    assign gpio_7_CS = 1'b0; assign gpio_7_SL = 1'b0; assign gpio_7_PU = 1'b0; assign gpio_7_PD = 1'b0;
    assign gpio_8_CS = 1'b0; assign gpio_8_SL = 1'b0; assign gpio_8_PU = 1'b0; assign gpio_8_PD = 1'b0;
    assign gpio_9_CS = 1'b0; assign gpio_9_SL = 1'b0; assign gpio_9_PU = 1'b0; assign gpio_9_PD = 1'b0;
    assign gpio_10_CS = 1'b0; assign gpio_10_SL = 1'b0; assign gpio_10_PU = 1'b0; assign gpio_10_PD = 1'b0;
    assign gpio_11_CS = 1'b0; assign gpio_11_SL = 1'b0; assign gpio_11_PU = 1'b0; assign gpio_11_PD = 1'b0;
    assign gpio_12_CS = 1'b0; assign gpio_12_SL = 1'b0; assign gpio_12_PU = 1'b0; assign gpio_12_PD = 1'b0;
    assign gpio_13_CS = 1'b0; assign gpio_13_SL = 1'b0; assign gpio_13_PU = 1'b0; assign gpio_13_PD = 1'b0;
    assign gpio_14_CS = 1'b0; assign gpio_14_SL = 1'b0; assign gpio_14_PU = 1'b0; assign gpio_14_PD = 1'b0;
    assign gpio_15_CS = 1'b0; assign gpio_15_SL = 1'b0; assign gpio_15_PU = 1'b0; assign gpio_15_PD = 1'b0;
    assign gpio_16_CS = 1'b0; assign gpio_16_SL = 1'b0; assign gpio_16_PU = 1'b0; assign gpio_16_PD = 1'b0;
    assign gpio_17_CS = 1'b0; assign gpio_17_SL = 1'b0; assign gpio_17_PU = 1'b0; assign gpio_17_PD = 1'b0;
    assign gpio_18_CS = 1'b0; assign gpio_18_SL = 1'b0; assign gpio_18_PU = 1'b0; assign gpio_18_PD = 1'b0;
    assign gpio_19_CS = 1'b0; assign gpio_19_SL = 1'b0; assign gpio_19_PU = 1'b0; assign gpio_19_PD = 1'b0;
`endif

endmodule

`default_nettype wire
