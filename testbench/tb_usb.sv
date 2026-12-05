`timescale 1ns / 10ps
/* verilator coverage_off */

module tb_usb ();

    localparam CLK_PERIOD = 10ns;

    initial begin
        $dumpfile("waveform.vcd");
        $dumpvars;
    end

    logic clk, n_rst;

    // DUT ports (connected by .* below)
    logic        hsel;
    logic [3:0]  haddr;
    logic [1:0]  htrans;
    logic [1:0]  hsize;
    logic        hwrite;
    logic [31:0] hwdata;
    logic [31:0] hrdata;
    logic        hresp;
    logic        hready;
    logic        dp_in;
    logic        dm_in;
    logic        dp_out;
    logic        dm_out;
    logic        d_mode;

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

    usb #() DUT (.*);

    initial begin
        n_rst  = 1;
        hsel   = 1'b0;
        haddr  = 4'h0;
        htrans = 2'b00;
        hsize  = 2'b00;
        hwrite = 1'b0;
        hwdata = 32'h0;
        dp_in  = 1'b1;      // idle J
        dm_in  = 1'b0;

        reset_dut;

        $finish;
    end
endmodule

/* verilator coverage_on */

