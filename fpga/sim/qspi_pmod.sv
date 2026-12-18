// Behavioural Tiny Tapeout QSPI Pmod for simulation: a W25Q128 (the commands
// the demo uses) and one APS6404L. Both sample on SCK rising and drive on SCK
// falling. +flash=FILE.hex preloads the flash; +nopsram leaves the PSRAM off.
// Flash programming clears bits only and needs write enable; erase and program
// report busy for a few microseconds.
`timescale 1ns/1ps
module qspi_pmod (
  input wire cs_rom, input wire cs_ram, input wire sck,
  inout wire [3:0] sio
);
  // ---------------------------------------------------------------- flash
  reg [7:0] flash [0:(1 << 20) - 1];
  string    fname;
  integer   k;
  initial begin
    for (k = 0; k < (1 << 20); k = k + 1) flash[k] = 8'hA5;   // not erased
    if ($value$plusargs("flash=%s", fname)) $readmemh(fname, flash);
  end

  reg  [31:0] fin;
  reg  [7:0]  fop, fout;
  reg  [23:0] faddr;
  integer     fbits;
  reg         fdrive = 0, wel = 0, fso = 1;
  realtime    busy_until = 0;
  reg  [7:0]  status;

  always @(posedge cs_rom) begin
    fdrive = 0;
    if (fbits == 8 && fop == 8'h06) wel = 1;
    if (fop == 8'hD8 && fbits == 32 && wel) begin
      for (k = 0; k < 65536; k = k + 1) flash[{faddr[19:16], k[15:0]}] = 8'hFF;
      wel = 0; busy_until = $realtime + 5000;
    end
    if (fop == 8'h02 && fbits > 32) begin wel = 0; busy_until = $realtime + 2000; end
  end
  always @(negedge cs_rom) begin fbits = 0; fop = 0; end

  always @(posedge sck) if (!cs_rom) begin
    fin = {fin[30:0], sio[0]};
    fbits = fbits + 1;
    if (fbits == 8)  fop = fin[7:0];
    if (fbits == 32) faddr = fin[23:0];
    if (fop == 8'h02 && fbits > 32 && fbits % 8 == 0 && wel) begin
      flash[faddr[19:0]] = flash[faddr[19:0]] & fin[7:0];
      faddr[7:0] = faddr[7:0] + 8'd1;
    end
  end
  always @(negedge sck) if (!cs_rom) begin
    status = {6'b0, wel, $realtime < busy_until};
    if (fop == 8'h03 && fbits >= 32) begin
      fdrive = 1;
      fout = flash[faddr[19:0] + 20'((fbits - 32) / 8)];
      fso = fout[7 - (fbits % 8)];
    end else if (fop == 8'h9F && fbits >= 8) begin
      fdrive = 1;
      fout = fbits < 16 ? 8'hEF : fbits < 24 ? 8'h40 : fbits < 32 ? 8'h18 : 8'h00;
      fso = fout[7 - (fbits % 8)];
    end else if (fop == 8'h05 && fbits >= 8) begin
      fdrive = 1;
      fso = status[7 - (fbits % 8)];
    end
  end
  assign sio[1] = (fdrive && !cs_rom) ? fso : 1'bz;

  // ---------------------------------------------------------------- PSRAM
  reg  [7:0]  ram [0:(1 << 23) - 1];
  reg         off;
  initial off = $test$plusargs("nopsram");
  reg         qpi = 0, pdrive = 0;
  reg  [3:0]  po;
  reg  [7:0]  pop;
  reg  [31:0] pin;
  reg  [22:0] paddr;
  integer     n;                       // nibbles (QPI) or bits (SPI) so far
  wire [7:0]  pbyte = ram[paddr + 23'((n - 14) / 2)];

  always @(negedge cs_ram) begin n = 0; pop = 0; end
  always @(posedge cs_ram) begin
    pdrive = 0;
    if (!qpi && n == 8 && pop == 8'h35) qpi = 1;
    else if (qpi && n == 2 && pop == 8'hF5) qpi = 0;
  end
  always @(posedge sck) if (!cs_ram && !off) begin
    pin = qpi ? {pin[27:0], sio} : {pin[30:0], sio[0]};
    n = n + 1;
    if (n == (qpi ? 2 : 8)) pop = pin[7:0];
    if (qpi && n == 8) paddr = pin[22:0];
    if (qpi && pop == 8'h02 && n > 8 && n % 2 == 0) ram[paddr + 23'((n - 10) / 2)] = pin[7:0];
  end
  always @(negedge sck) if (!cs_ram && !off && qpi && pop == 8'hEB && n >= 14) begin
    pdrive = 1;
    po = n[0] ? pbyte[3:0] : pbyte[7:4];
  end
  assign sio = (pdrive && !cs_ram) ? po : 4'bz;
endmodule
