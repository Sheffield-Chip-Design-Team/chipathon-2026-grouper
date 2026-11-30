`ifndef DUMP_FILE
`define DUMP_FILE "dump.fst"
`endif

`ifndef TB_TIMEOUT_CYCLES
`define TB_TIMEOUT_CYCLES 20_000_000
`endif

module grouper_soc_hello_tb;
  timeunit 1ns/1ps;

  // The ROM bootloader and the RAM image are built for the same baud (FW_BAUD
  // in grouper_soc_tb.core), and both build scripts publish it as
  // uart_baud.txt in the work root. Read it at time zero rather than baking it
  // in, for the same reason rom_ss.sv reads boot.hex at run time.
  localparam int DEFAULT_BAUD = 19200;   // UART_BAUD_RATE's default in uart.h
  int  baud    = DEFAULT_BAUD;
  real bit_ns  = 1.0e9 / DEFAULT_BAUD;   // One UART bit, in timeunits (ns)

  // The firmware computes its baud divisor from a hardcoded core clock
  localparam int CLK_FREQ = 10_000_000;  // Frequency of the clock in Hz

  localparam int NUM_GPIO = 16;          // Must match grouper_soc_top

  // Bootloader (sw/boot/bootloader.c, mirrored by hw/tb/tb_utils/bootloader.py)
  localparam string       BOOT_GREETING    = "hi";
  localparam logic [31:0] RAM_BASE         = 32'h4000_0000; // where RAM answers before 'B'
  localparam int          RAM_WORDS        = 1024;          // cpu_ss RAM_ADDR_WIDTH = 10
  localparam int          BOOT_STACK_BYTES = 16;            // _boot_frame_bytes in sw/boot/boot.ld
  localparam int          RAM_USABLE_WORDS = RAM_WORDS - BOOT_STACK_BYTES/4;
  localparam int          PROBE_WORDS      = 8;             // read back through the CPU after preload

  // Clock and reset
  logic clk;
  logic rst_n;

  // UART signals
  logic uart_tx;
  logic uart_rx;

  // UART events for monitoring the DUT's uart_tx output
  event  uart_tx_sample;
  event  uart_tx_invalid_start_bit;
  event  uart_tx_invalid_stop_bit;
  event  uart_tx_newline;
  byte   last_tx_byte;
  string rx_line   = "";   // the line being received from the DUT
  string last_line = "";   // the last complete line, without its newline

  // While set, received bytes go to uart_tx_mb instead of the console - for the
  // bootloader's binary 'R' response.
  bit binary_mode = 1'b0;
  mailbox #(byte) uart_tx_mb = new();

  // The RAM image (code.hex, published by build_fw.sh --link ram)
  logic [31:0] image [RAM_WORDS];
  int          image_words = 0;

  // Test Tasks ---------------------------------------------------------------------------------

  // Report which firmware is in the ROM.
  task report_firmware();
    int    fd;
    string id;

    fd = $fopen("fw_id.txt", "r");
    if (fd == 0) begin
      $display("TB_FIRMWARE: unknown (fw_id.txt not found - was build_fw.sh run?)");
      return;
    end
    void'($fgets(id, fd));
    $fclose(fd);
    if (id.len() > 1 && id[id.len()-1] == "\n") id = id.substr(0, id.len()-2);
    $display("TB_FIRMWARE: %s", id);
  endtask

  // Pick up the baud the images were built for.
  task read_baud();
    int fd;
    int value;

    fd = $fopen("uart_baud.txt", "r");
    if (fd == 0) begin
      $display("TB_WARNING: uart_baud.txt not found - assuming %0d baud", DEFAULT_BAUD);
      return;
    end
    if ($fscanf(fd, "%d", value) == 1 && value > 0) baud = value;
    $fclose(fd);
    bit_ns = 1.0e9 / baud;
    $display("TB_BAUD: %0d", baud);
  endtask

  // Wait for the next complete line from the DUT and check it.
  task automatic expect_line(input string expected);
    @(uart_tx_newline);
    if (last_line != expected)
      $fatal(1, "TB_ERROR: expected the line \"%s\" from the DUT, got \"%s\"", expected, last_line);
  endtask

  // UART Tasks ------------------------------------------------------------------------------

  // UART Driver (DUT.uart_rx)
  task uart_rx_send(input byte c);
    uart_rx = 0;
    #(bit_ns);
    repeat (8) begin
      {c, uart_rx} = {1'b0, c};
      #(bit_ns);
    end
    uart_rx = 1;
    #(bit_ns);
  endtask

  task uart_rx_send_str(input string text);
    foreach (text[i]) uart_rx_send(text[i]);
  endtask

  // One 32-bit value as the bootloader's rx_uint() expects it: big-endian.
  task uart_rx_send_word(input logic [31:0] value);
    for (int i = 3; i >= 0; i--) uart_rx_send(value[i*8 +: 8]);
  endtask

  // UART Monitor (DUT.uart_tx)
  task automatic uart_tx_recv(output byte value, output bit ok);
    value = 0;

    // Wait for start bit
    @(negedge uart_tx);
    #(bit_ns/2); // Wait half a bit period
    ->uart_tx_sample;
    if (uart_tx) ->uart_tx_invalid_start_bit;

    repeat (8) begin
      #(bit_ns);
      ->uart_tx_sample;
      value = { uart_tx, value[7:1] };
    end

    #(bit_ns);
    ->uart_tx_sample;
    ok = uart_tx;
    if (~uart_tx) ->uart_tx_invalid_stop_bit;
  endtask

  // Backdoor RAM preload -------------------------------------------------------------------
  //
  // Same idea as preload_ram() in hw/tb/top/test_soc.py: sending ~600 words
  // over the UART costs far more simulated time than the rest of the test, so
  // write the image straight into the four byte-lane SRAM macros and still
  // boot it through the bootloader's 'B', which keeps the bank switch, the CPU
  // reset and the refetch from RAM under test.

  task load_image();
    int          fd;
    logic [31:0] word;

    fd = $fopen("code.hex", "r");
    if (fd == 0) $fatal(1, "TB_ERROR: code.hex not found - was build_fw.sh --link ram run?");
    while (!$feof(fd) && $fscanf(fd, "%h", word) == 1) begin
      if (image_words >= RAM_USABLE_WORDS)
        $fatal(1, "TB_ERROR: code.hex is larger than the %0d bytes of RAM an image may use",
               RAM_USABLE_WORDS * 4);
      image[image_words] = word;
      image_words++;
    end
    $fclose(fd);
    if (image_words == 0) $fatal(1, "TB_ERROR: code.hex is empty");
  endtask

  task preload_ram();
    for (int i = 0; i < image_words; i++) begin
      DUT.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram.gen_sram[0].u_wrapper.u_sram_macro.mem[i] = image[i][ 7: 0];
      DUT.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram.gen_sram[1].u_wrapper.u_sram_macro.mem[i] = image[i][15: 8];
      DUT.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram.gen_sram[2].u_wrapper.u_sram_macro.mem[i] = image[i][23:16];
      DUT.u_grouper_soc_dig_ss.u_ram_ss.gen_macro_ram.gen_sram[3].u_wrapper.u_sram_macro.mem[i] = image[i][31:24];
    end
    $display("TB_PRELOAD: %0d bytes of code.hex written to RAM at 0x%08h", image_words * 4, RAM_BASE);
  endtask

  // Ask the bootloader to read the start of RAM back over the UART. The
  // preload writes the macro arrays by hierarchical reference, so this is the
  // independent check that it landed where the CPU actually reads.
  task automatic verify_through_cpu();
    int          probe = (image_words < PROBE_WORDS) ? image_words : PROBE_WORDS;
    byte         b;
    logic [31:0] got;

    binary_mode = 1'b1;
    uart_rx_send("R");
    uart_rx_send_word(RAM_BASE);
    uart_rx_send_word(probe);

    for (int w = 0; w < probe; w++) begin
      got = '0;
      for (int i = 0; i < 4; i++) begin
        uart_tx_mb.get(b);
        got = {got[23:0], b};
      end
      if (got !== image[w])
        $fatal(1, "TB_ERROR: preload not seen by the CPU: word %0d at 0x%08h reads 0x%08h, expected 0x%08h",
               w, RAM_BASE + 4*w, got, image[w]);
    end
    binary_mode = 1'b0;
    $display("TB_PRELOAD: %0d words confirmed through the CPU read path", probe);
  endtask

  // GPIO pad model ---------------------------------------------------------------------------

  logic [NUM_GPIO-1:0] gpio_in;
  logic [NUM_GPIO-1:0] gpio_out;
  logic [NUM_GPIO-1:0] gpio_oe;
  logic [NUM_GPIO-1:0] gpio_cs;
  logic [NUM_GPIO-1:0] gpio_sl;
  logic [NUM_GPIO-1:0] gpio_ie;
  logic [NUM_GPIO-1:0] gpio_pu;
  logic [NUM_GPIO-1:0] gpio_pd;

  // What the testbench drives onto a pad the DUT is not driving.
  logic [NUM_GPIO-1:0] gpio_drive = '0;

  // A minimal pad cell, enough to make the firmware self-checking: an output
  // loops back to its own input, so firmware can verify what it drove by
  // reading GPIO_IN, and a pad with its input buffer disabled reads 0 - the
  // behaviour ahb_gpio_ctrl relies on when it declines to mask GPIO_IN with
  // GPIO_IE. Pull-ups and pull-downs are not modelled.
  for (genvar i = 0; i < NUM_GPIO; i++) begin : gen_pad
    assign gpio_in[i] = !gpio_ie[i] ? 1'b0
                      :  gpio_oe[i] ? gpio_out[i]
                                    : gpio_drive[i];
  end

  // Drive one pad from the testbench side.
  task automatic gpio_drive_pin(input int pin, input bit value);
    gpio_drive[pin] = value;
  endtask

  // DUT instantiation ------------------------------------------------------------------------

  grouper_soc_top #(
    .NUM_GPIO                    (NUM_GPIO)
  ) DUT (
    .clk                       (clk),
    .async_rst_n               (rst_n),

    .uart_tx                   (uart_tx),
    .uart_rx                   (uart_rx),

    .gpio_in                   (gpio_in),
    .gpio_out                  (gpio_out),
    .gpio_oe                   (gpio_oe),
    .gpio_cs                   (gpio_cs),
    .gpio_sl                   (gpio_sl),
    .gpio_ie                   (gpio_ie),
    .gpio_pu                   (gpio_pu),
    .gpio_pd                   (gpio_pd)
  );

  // grouper_soc_top does not expose the external AHB master - it ties those
  // signals off internally, and this testbench never drove them.

  // Clock and Reset ------------------------------------------------------------------------

  initial begin
    clk = 1'b0;
    forever begin
      #(0.5s/(CLK_FREQ));
      clk = ~clk;
    end
  end

  task reset();
    rst_n   = 1'b0;
    #123ns;
    fork
      begin @(posedge clk) rst_n = 1'b1; end
    join
    @(posedge clk);
  endtask

  // Test ------------------------------------------------------------------------
  
  initial begin
    rst_n   = 1'b1; // Generate an initial falling edge
    #1ns;
    reset();
  end

  initial begin
    byte value;
    bit  ok;
    forever begin
      uart_tx_recv(value, ok);
      if (ok) begin
        last_tx_byte = value;
        if (binary_mode) begin
          uart_tx_mb.put(value);
        end else begin
          $write("%c", value);
          if (value == 8'h0a) begin
            last_line = rx_line;
            rx_line   = "";
            ->uart_tx_newline;
          end else begin
            rx_line = {rx_line, string'(value)};
          end
        end
      end
    end
  end

  initial begin
    uart_rx = 1'b1;
    read_baud();
    load_image();

    // The ROM bootloader announces itself once its UART is up.
    expect_line(BOOT_GREETING);

    preload_ram();
    verify_through_cpu();

    // Bank switch: RAM moves to zero and the CPU reboots into the image.
    $display("TB_BOOT: sending 'B' - rebooting into RAM");
    uart_rx_send("B");

    // sw/src/main.c's dialogue.
    expect_line("What is your name?");
    uart_rx_send_str("World\n");
    expect_line("Hello World!");

    uart_rx_send_str("exit\n");
    expect_line("Bye!");

    $display("TB_PASS: main.c booted from RAM through the bootloader and completed its dialogue");
    $finish;
  end

  // Checks -----------------------------------------------------------------------
  
  // Report Framing errors to detect BAUD RATE mismatch between the DUT and the testbench.
  initial begin
    fork
      @(uart_tx_invalid_start_bit);
      @(uart_tx_invalid_stop_bit);
    join_any
    $display("TB_ERROR: uart_tx framing error - DUT baud rate does not match the testbench (%0d, from uart_baud.txt). Check CLK_FREQ here against SYS_CLK_HZ in sw/src/drivers/uart/uart.h", baud);
  end

  // Timeout and Dump ------------------------------------------------------------------------

  initial begin
    $dumpfile(`DUMP_FILE);
    $dumpvars();
    report_firmware();
    
    // Do the test ...

    repeat(`TB_TIMEOUT_CYCLES) @(posedge clk);
    $fatal(1, "TB_TIMEOUT: gave up waiting for firmware to reach the exit sequence after %0d cycles", `TB_TIMEOUT_CYCLES);
  end

endmodule