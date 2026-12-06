// SPDX-FileCopyrightText: © 2025 Project Template Contributors
// SPDX-License-Identifier: Apache-2.0

`default_nettype none

`include "slot_defines.svh"

module chip_top #(
    // Power/ground pads for core and I/O
    parameter NUM_DVDD_PADS = `NUM_DVDD_PADS,
    parameter NUM_DVSS_PADS = `NUM_DVSS_PADS,

    // Signal pads
    parameter NUM_INPUT_PADS = `NUM_INPUT_PADS,
    parameter NUM_BIDIR_PADS = `NUM_BIDIR_PADS,
    parameter NUM_ANALOG_PADS = `NUM_ANALOG_PADS
    )(
    `ifdef USE_POWER_PINS
    inout  wire VDD,
    inout  wire VSS,
    `endif

    inout  wire clk_PAD,
    inout  wire rst_n_PAD,
    
    inout  wire [NUM_INPUT_PADS-1:0] input_PAD,
    inout  wire [NUM_BIDIR_PADS-1:0] bidir_PAD,
    
    inout  wire [NUM_ANALOG_PADS-1:0] analog_PAD
);

    // Pad assignment. CORE_GPIO_PADS is fixed in grouper_soc_chip_core.sv (a
    // flat port list cannot be parameterised) and must be kept in step with the
    // NUM_GPIO the dig top uses; the two UART pads are placed here.
    localparam int unsigned CORE_GPIO_PADS = 16;
    localparam int unsigned UART_RX_PAD    = 0;                // input pad
    localparam int unsigned UART_TX_PAD    = CORE_GPIO_PADS;   // bidir pad

    wire clk_PAD2CORE;
    wire rst_n_PAD2CORE;
    
    wire [NUM_INPUT_PADS-1:0] input_PAD2CORE;
    wire [NUM_INPUT_PADS-1:0] input_CORE2PAD_PU;
    wire [NUM_INPUT_PADS-1:0] input_CORE2PAD_PD;

    wire [NUM_BIDIR_PADS-1:0] bidir_PAD2CORE;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_OE;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_CS;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_SL;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_IE;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_PU;
    wire [NUM_BIDIR_PADS-1:0] bidir_CORE2PAD_PD;

    // Power/ground pad instances
    generate
    for (genvar i=0; i<NUM_DVDD_PADS; i++) begin : dvdd_pads
        (* keep *)
        gf180mcu_ws_io__dvdd pad (
            `ifdef USE_POWER_PINS
            .DVDD   (VDD),
            .DVSS   (VSS),
            .VSS    (VSS)
            `endif
        );
    end
    
    for (genvar i=0; i<NUM_DVSS_PADS; i++) begin : dvss_pads
        (* keep *)
        gf180mcu_ws_io__dvss pad (
            `ifdef USE_POWER_PINS
            .DVDD   (VDD),
            .DVSS   (VSS),
            .VDD    (VDD)
            `endif
        );
    end
    endgenerate

    // Signal IO pad instances

    // Schmitt trigger. Hysteresis costs a constant delay CTS absorbs, and the
    // duty-cycle skew it introduces is harmless here - nothing in the design
    // clocks on a falling edge. In exchange it will not double-clock on a slow
    // or noisy edge, which a bring-up clock over a jumper wire can produce.
    gf180mcu_fd_io__in_s clk_pad (
        `ifdef USE_POWER_PINS
        .DVDD   (VDD),
        .DVSS   (VSS),
        .VDD    (VDD),
        .VSS    (VSS),
        `endif
    
        .Y      (clk_PAD2CORE),
        .PAD    (clk_PAD),
        
        .PU     (1'b0),
        .PD     (1'b0)
    );
    
    // Schmitt trigger. The reset comes off a push button (see async_rst_n in
    // grouper_soc_top), so its edge is slow enough that a plain CMOS buffer
    // could oscillate crossing the threshold and issue a burst of resets.
    gf180mcu_fd_io__in_s rst_n_pad (
        `ifdef USE_POWER_PINS
        .DVDD   (VDD),
        .DVSS   (VSS),
        .VDD    (VDD),
        .VSS    (VSS),
        `endif
    
        .Y      (rst_n_PAD2CORE),
        .PAD    (rst_n_PAD),
        
        .PU     (1'b0),
        .PD     (1'b0)
    );

    generate
    for (genvar i=0; i<NUM_INPUT_PADS; i++) begin : inputs
        (* keep *)
        gf180mcu_fd_io__in_c pad (
            `ifdef USE_POWER_PINS
            .DVDD   (VDD),
            .DVSS   (VSS),
            .VDD    (VDD),
            .VSS    (VSS),
            `endif
        
            .Y      (input_PAD2CORE[i]),
            .PAD    (input_PAD[i]),
            
            .PU     (input_CORE2PAD_PU[i]),
            .PD     (input_CORE2PAD_PD[i])
        );
    end
    endgenerate

    generate
    for (genvar i=0; i<NUM_BIDIR_PADS; i++) begin : bidir
        (* keep *)
        gf180mcu_fd_io__bi_24t pad (
            `ifdef USE_POWER_PINS
            .DVDD   (VDD),
            .DVSS   (VSS),
            .VDD    (VDD),
            .VSS    (VSS),
            `endif
        
            .A      (bidir_CORE2PAD[i]),
            .OE     (bidir_CORE2PAD_OE[i]),
            .Y      (bidir_PAD2CORE[i]),
            .PAD    (bidir_PAD[i]),
            
            .CS     (bidir_CORE2PAD_CS[i]),
            .SL     (bidir_CORE2PAD_SL[i]),
            .IE     (bidir_CORE2PAD_IE[i]),

            .PU     (bidir_CORE2PAD_PU[i]),
            .PD     (bidir_CORE2PAD_PD[i])
        );
    end
    endgenerate

    generate
    for (genvar i=0; i<NUM_ANALOG_PADS; i++) begin : analog
        (* keep *)
        gf180mcu_fd_io__asig_5p0 pad (
            `ifdef USE_POWER_PINS
            .DVDD   (VDD),
            .DVSS   (VSS),
            .VDD    (VDD),
            .VSS    (VSS),
            `endif
            .ASIG5V (analog_PAD[i])
        );
    end
    endgenerate

    // Core design
    //
    // grouper_soc_chip_core exposes a pad-control interface for the GPIO pads
    // only - they are the only pads the SoC configures at run time. uart_rx and
    // uart_tx come out as plain signals, so putting them on pads is this
    // module's job, as is every pad the core does not reach:
    //
    //   bidir_PAD[CORE_GPIO_PADS-1:0]     gpio[15:0], driven by the core
    //   input_PAD[UART_RX_PAD]            uart_rx, pulls off
    //   bidir_PAD[UART_TX_PAD]            uart_tx, permanent output, input buffer off
    //   input_PAD[NUM_INPUT_PADS-1:1]     spare, tied off
    //   bidir_PAD[NUM_BIDIR_PADS-1:17]    spare, tied off
    //
    // The core's budget is the pads it configures and nothing more, so this
    // holds for every slot in slot_defines.svh - only the number of pads tied
    // off below changes.

    grouper_soc_chip_core i_chip_core (
        .clk        (clk_PAD2CORE),
        .rst_n      (rst_n_PAD2CORE),

        .uart_rx    (input_PAD2CORE[UART_RX_PAD]),
        .uart_tx_OUT  (bidir_CORE2PAD[UART_TX_PAD]),
        .uart_tx_OE   (bidir_CORE2PAD_OE[UART_TX_PAD]),
        .uart_tx_CS   (bidir_CORE2PAD_CS[UART_TX_PAD]),
        .uart_tx_SL   (bidir_CORE2PAD_SL[UART_TX_PAD]),
        .uart_tx_IE   (bidir_CORE2PAD_IE[UART_TX_PAD]),
        .uart_tx_PU   (bidir_CORE2PAD_PU[UART_TX_PAD]),
        .uart_tx_PD   (bidir_CORE2PAD_PD[UART_TX_PAD]),
        .uart_tx_PDRV0(),
        .uart_tx_PDRV1(),
        .uart_tx_IN   (bidir_PAD2CORE[UART_TX_PAD]),
        .clk_PU(), .clk_PD(), .rst_n_PU(), .rst_n_PD(),
        .uart_rx_PU(), .uart_rx_PD(),

        .gpio_0_IN   (bidir_PAD2CORE[0]),         // gpio0
        .gpio_0_OUT  (bidir_CORE2PAD[0]),
        .gpio_0_OE   (bidir_CORE2PAD_OE[0]),
        .gpio_0_CS   (bidir_CORE2PAD_CS[0]),
        .gpio_0_SL   (bidir_CORE2PAD_SL[0]),
        .gpio_0_IE   (bidir_CORE2PAD_IE[0]),
        .gpio_0_PU   (bidir_CORE2PAD_PU[0]),
        .gpio_0_PD   (bidir_CORE2PAD_PD[0]),
        .gpio_0_PDRV0(), .gpio_0_PDRV1(),

        .gpio_1_IN   (bidir_PAD2CORE[1]),         // gpio1
        .gpio_1_OUT  (bidir_CORE2PAD[1]),
        .gpio_1_OE   (bidir_CORE2PAD_OE[1]),
        .gpio_1_CS   (bidir_CORE2PAD_CS[1]),
        .gpio_1_SL   (bidir_CORE2PAD_SL[1]),
        .gpio_1_IE   (bidir_CORE2PAD_IE[1]),
        .gpio_1_PU   (bidir_CORE2PAD_PU[1]),
        .gpio_1_PD   (bidir_CORE2PAD_PD[1]),
        .gpio_1_PDRV0(), .gpio_1_PDRV1(),

        .gpio_2_IN   (bidir_PAD2CORE[2]),         // gpio2
        .gpio_2_OUT  (bidir_CORE2PAD[2]),
        .gpio_2_OE   (bidir_CORE2PAD_OE[2]),
        .gpio_2_CS   (bidir_CORE2PAD_CS[2]),
        .gpio_2_SL   (bidir_CORE2PAD_SL[2]),
        .gpio_2_IE   (bidir_CORE2PAD_IE[2]),
        .gpio_2_PU   (bidir_CORE2PAD_PU[2]),
        .gpio_2_PD   (bidir_CORE2PAD_PD[2]),
        .gpio_2_PDRV0(), .gpio_2_PDRV1(),

        .gpio_3_IN   (bidir_PAD2CORE[3]),         // gpio3
        .gpio_3_OUT  (bidir_CORE2PAD[3]),
        .gpio_3_OE   (bidir_CORE2PAD_OE[3]),
        .gpio_3_CS   (bidir_CORE2PAD_CS[3]),
        .gpio_3_SL   (bidir_CORE2PAD_SL[3]),
        .gpio_3_IE   (bidir_CORE2PAD_IE[3]),
        .gpio_3_PU   (bidir_CORE2PAD_PU[3]),
        .gpio_3_PD   (bidir_CORE2PAD_PD[3]),
        .gpio_3_PDRV0(), .gpio_3_PDRV1(),

        .gpio_4_IN   (bidir_PAD2CORE[4]),         // gpio4
        .gpio_4_OUT  (bidir_CORE2PAD[4]),
        .gpio_4_OE   (bidir_CORE2PAD_OE[4]),
        .gpio_4_CS   (bidir_CORE2PAD_CS[4]),
        .gpio_4_SL   (bidir_CORE2PAD_SL[4]),
        .gpio_4_IE   (bidir_CORE2PAD_IE[4]),
        .gpio_4_PU   (bidir_CORE2PAD_PU[4]),
        .gpio_4_PD   (bidir_CORE2PAD_PD[4]),
        .gpio_4_PDRV0(), .gpio_4_PDRV1(),

        .gpio_5_IN   (bidir_PAD2CORE[5]),         // gpio5
        .gpio_5_OUT  (bidir_CORE2PAD[5]),
        .gpio_5_OE   (bidir_CORE2PAD_OE[5]),
        .gpio_5_CS   (bidir_CORE2PAD_CS[5]),
        .gpio_5_SL   (bidir_CORE2PAD_SL[5]),
        .gpio_5_IE   (bidir_CORE2PAD_IE[5]),
        .gpio_5_PU   (bidir_CORE2PAD_PU[5]),
        .gpio_5_PD   (bidir_CORE2PAD_PD[5]),
        .gpio_5_PDRV0(), .gpio_5_PDRV1(),

        .gpio_6_IN   (bidir_PAD2CORE[6]),         // gpio6
        .gpio_6_OUT  (bidir_CORE2PAD[6]),
        .gpio_6_OE   (bidir_CORE2PAD_OE[6]),
        .gpio_6_CS   (bidir_CORE2PAD_CS[6]),
        .gpio_6_SL   (bidir_CORE2PAD_SL[6]),
        .gpio_6_IE   (bidir_CORE2PAD_IE[6]),
        .gpio_6_PU   (bidir_CORE2PAD_PU[6]),
        .gpio_6_PD   (bidir_CORE2PAD_PD[6]),
        .gpio_6_PDRV0(), .gpio_6_PDRV1(),

        .gpio_7_IN   (bidir_PAD2CORE[7]),         // gpio7
        .gpio_7_OUT  (bidir_CORE2PAD[7]),
        .gpio_7_OE   (bidir_CORE2PAD_OE[7]),
        .gpio_7_CS   (bidir_CORE2PAD_CS[7]),
        .gpio_7_SL   (bidir_CORE2PAD_SL[7]),
        .gpio_7_IE   (bidir_CORE2PAD_IE[7]),
        .gpio_7_PU   (bidir_CORE2PAD_PU[7]),
        .gpio_7_PD   (bidir_CORE2PAD_PD[7]),
        .gpio_7_PDRV0(), .gpio_7_PDRV1(),

        .gpio_8_IN   (bidir_PAD2CORE[8]),         // gpio8
        .gpio_8_OUT  (bidir_CORE2PAD[8]),
        .gpio_8_OE   (bidir_CORE2PAD_OE[8]),
        .gpio_8_CS   (bidir_CORE2PAD_CS[8]),
        .gpio_8_SL   (bidir_CORE2PAD_SL[8]),
        .gpio_8_IE   (bidir_CORE2PAD_IE[8]),
        .gpio_8_PU   (bidir_CORE2PAD_PU[8]),
        .gpio_8_PD   (bidir_CORE2PAD_PD[8]),
        .gpio_8_PDRV0(), .gpio_8_PDRV1(),

        .gpio_9_IN   (bidir_PAD2CORE[9]),         // gpio9
        .gpio_9_OUT  (bidir_CORE2PAD[9]),
        .gpio_9_OE   (bidir_CORE2PAD_OE[9]),
        .gpio_9_CS   (bidir_CORE2PAD_CS[9]),
        .gpio_9_SL   (bidir_CORE2PAD_SL[9]),
        .gpio_9_IE   (bidir_CORE2PAD_IE[9]),
        .gpio_9_PU   (bidir_CORE2PAD_PU[9]),
        .gpio_9_PD   (bidir_CORE2PAD_PD[9]),
        .gpio_9_PDRV0(), .gpio_9_PDRV1(),

        .gpio_10_IN  (bidir_PAD2CORE[10]),        // gpio10
        .gpio_10_OUT (bidir_CORE2PAD[10]),
        .gpio_10_OE  (bidir_CORE2PAD_OE[10]),
        .gpio_10_CS  (bidir_CORE2PAD_CS[10]),
        .gpio_10_SL  (bidir_CORE2PAD_SL[10]),
        .gpio_10_IE  (bidir_CORE2PAD_IE[10]),
        .gpio_10_PU  (bidir_CORE2PAD_PU[10]),
        .gpio_10_PD  (bidir_CORE2PAD_PD[10]),
        .gpio_10_PDRV0(), .gpio_10_PDRV1(),

        .gpio_11_IN  (bidir_PAD2CORE[11]),        // gpio11
        .gpio_11_OUT (bidir_CORE2PAD[11]),
        .gpio_11_OE  (bidir_CORE2PAD_OE[11]),
        .gpio_11_CS  (bidir_CORE2PAD_CS[11]),
        .gpio_11_SL  (bidir_CORE2PAD_SL[11]),
        .gpio_11_IE  (bidir_CORE2PAD_IE[11]),
        .gpio_11_PU  (bidir_CORE2PAD_PU[11]),
        .gpio_11_PD  (bidir_CORE2PAD_PD[11]),
        .gpio_11_PDRV0(), .gpio_11_PDRV1(),

        .gpio_12_IN  (bidir_PAD2CORE[12]),        // gpio12
        .gpio_12_OUT (bidir_CORE2PAD[12]),
        .gpio_12_OE  (bidir_CORE2PAD_OE[12]),
        .gpio_12_CS  (bidir_CORE2PAD_CS[12]),
        .gpio_12_SL  (bidir_CORE2PAD_SL[12]),
        .gpio_12_IE  (bidir_CORE2PAD_IE[12]),
        .gpio_12_PU  (bidir_CORE2PAD_PU[12]),
        .gpio_12_PD  (bidir_CORE2PAD_PD[12]),
        .gpio_12_PDRV0(), .gpio_12_PDRV1(),

        .gpio_13_IN  (bidir_PAD2CORE[13]),        // gpio13
        .gpio_13_OUT (bidir_CORE2PAD[13]),
        .gpio_13_OE  (bidir_CORE2PAD_OE[13]),
        .gpio_13_CS  (bidir_CORE2PAD_CS[13]),
        .gpio_13_SL  (bidir_CORE2PAD_SL[13]),
        .gpio_13_IE  (bidir_CORE2PAD_IE[13]),
        .gpio_13_PU  (bidir_CORE2PAD_PU[13]),
        .gpio_13_PD  (bidir_CORE2PAD_PD[13]),
        .gpio_13_PDRV0(), .gpio_13_PDRV1(),

        .gpio_14_IN  (bidir_PAD2CORE[14]),        // gpio14
        .gpio_14_OUT (bidir_CORE2PAD[14]),
        .gpio_14_OE  (bidir_CORE2PAD_OE[14]),
        .gpio_14_CS  (bidir_CORE2PAD_CS[14]),
        .gpio_14_SL  (bidir_CORE2PAD_SL[14]),
        .gpio_14_IE  (bidir_CORE2PAD_IE[14]),
        .gpio_14_PU  (bidir_CORE2PAD_PU[14]),
        .gpio_14_PD  (bidir_CORE2PAD_PD[14]),
        .gpio_14_PDRV0(), .gpio_14_PDRV1(),

        .gpio_15_IN  (bidir_PAD2CORE[15]),        // gpio15
        .gpio_15_OUT (bidir_CORE2PAD[15]),
        .gpio_15_OE  (bidir_CORE2PAD_OE[15]),
        .gpio_15_CS  (bidir_CORE2PAD_CS[15]),
        .gpio_15_SL  (bidir_CORE2PAD_SL[15]),
        .gpio_15_IE  (bidir_CORE2PAD_IE[15]),
        .gpio_15_PU  (bidir_CORE2PAD_PU[15]),
        .gpio_15_PD  (bidir_CORE2PAD_PD[15]),
        .gpio_15_PDRV0(), .gpio_15_PDRV1()
    );

    // --- Pads the core does not configure ------------------------------------

    // uart_rx: input-only pad, pulls off. Every other input pad is spare, and
    // spare input pads want exactly the same thing, so this covers the lot.
    assign input_CORE2PAD_PU = '0;
    assign input_CORE2PAD_PD = '0;

    // uart_tx: its pad controls (OE=1, IE=0, no pulls) now come from the core.

    // Spare bidir pads: driven low so they never float, input buffer off.
    generate
    if (NUM_BIDIR_PADS > UART_TX_PAD + 1) begin : gen_spare_bidir_pads
        assign bidir_CORE2PAD   [NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
        assign bidir_CORE2PAD_OE[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '1;
        assign bidir_CORE2PAD_CS[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
        assign bidir_CORE2PAD_SL[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
        assign bidir_CORE2PAD_IE[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
        assign bidir_CORE2PAD_PU[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
        assign bidir_CORE2PAD_PD[NUM_BIDIR_PADS-1:UART_TX_PAD+1] = '0;
    end
    endgenerate

    // Chip ID - do not remove, necessary for tapeout
    (* keep *)
    gf180mcu_ws_ip__id chip_id ();
    
    // wafer.space logo - can be removed
    (* keep *)
    gf180mcu_ws_ip__logo wafer_space_logo ();
endmodule

`default_nettype wire
