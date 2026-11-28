`timescale 1ns / 10ps
/* verilator coverage_off */

module tb_usb_ahb_subordinate ();

    localparam CLK_PERIOD = 10ns;

    initial begin
        $dumpfile("waveform.vcd");
        $dumpvars;
    end

    logic clk, n_rst;

    // clockgen
    always begin
        clk = 0;
        #(CLK_PERIOD / 2.0);
        clk = 1;
        #(CLK_PERIOD / 2.0);
    end

    task reset_dut;
    begin
        n_rst = 0;
        @(posedge clk);
        @(posedge clk);
        @(negedge clk);
        n_rst = 1;
        @(posedge clk);
        @(posedge clk);
    end
    endtask

    //ahb sub + SOC side
    logic hsel;
    logic [3:0] haddr;      // The subordinate's address bus.
    logic [2:0] hsize;      // size of the transfer (0 for 1-byte, 1 for 2-byte, 2 for 4-byte, 3 for 8-byte).
    logic [1:0] htrans;     // type of the current transfer (0 for Idle, 1 for Busy, 2 for Nonsequential, 3 for Sequential).
    //logic [2:0] hburst;     // bonus 
    logic hwrite;           // 0: read, 1: write
    logic [31:0] hwdata;    // write data bus
    logic [31:0] hrdata;    // read data bus
    logic hresp;
    logic hready;

    //ahb sub only
    logic dp_in;    // D+ for RX
    logic dm_in;    // D- for RX
    logic dp_out;   // D+ for TX
    logic dm_out;   // D- for TX
    logic d_mode;   // 1: output/drive mode, 0: receiving/passive mode 


    ahb_model_updated #(.DATA_WIDTH(4)) SOC (
        .clk(clk),
        .hsel(hsel),
        .haddr(haddr),
        .hsize(hszie),
        .htrans(htrans),
        .hburst(hburst),
        .hwrite(hwrite),
        .hwdata(hwdata),
        .hrdata(hrdata),
        .hresp(hresp),
        .hready(hready)
    );

    usb_ahb_subordinate #() DUT (
        .clk(clk),
        .n_rst(n_rst),
        .hsel(hsel),
        .haddr(haddr),
        .hsize(hszie),
        .htrans(htrans),
        .hburst(hburst),
        .hwrite(hwrite),
        .hwdata(hwdata),
        .hrdata(hrdata),
        .hresp(hresp),
        .hready(hready)
        .dp_in(dp_in),


    );

    initial begin
        n_rst = 1;

        reset_dut;

        $finish;
    end
endmodule

/* verilator coverage_on */

