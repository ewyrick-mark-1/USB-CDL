`timescale 1ns / 10ps
/* verilator coverage_off */

module tb_usb_ahb_subordinate ();

    localparam CLK_PERIOD = 10ns;
    localparam TIMEOUT = 1000;

    localparam BURST_SINGLE = 3'd0;
    localparam BURST_INCR   = 3'd1;
    localparam BURST_WRAP4  = 3'd2;
    localparam BURST_INCR4  = 3'd3;
    localparam BURST_WRAP8  = 3'd4;
    localparam BURST_INCR8  = 3'd5;
    localparam BURST_WRAP16 = 3'd6;
    localparam BURST_INCR16 = 3'd7;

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

    string testname;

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

    // Supporting Tasks from the course example tb_ahb_subordinate_cdl.sv
    task reset_model;
        SOC.reset_model();
    endtask

    // Read from a register without checking the value
    task enqueue_poll ( input logic [3:0] addr, input logic [1:0] size );
    logic [31:0] data [];
        begin
            data = new [1];
            data[0] = {32'hXXXX};
            //              Fields: hsel,  R/W, addr, data, exp err,         size, burst, chk prdata or not
            SOC.enqueue_transaction(1'b1, 1'b0, addr, data,    1'b0, {1'b0, size},  3'b0,            1'b0);
        end
    endtask

    // Read from a register until a requested value is observed
    task poll_until ( input logic [3:0] addr, input logic [1:0] size, input logic [31:0] data);
        int iters;
        begin
            for (iters = 0; iters < TIMEOUT; iters++) begin
                enqueue_poll(addr, size);
                execute_transactions(1);
                if(SOC.get_last_read() == data) break;
            end
            if(iters >= TIMEOUT) begin
                $error("Bus polling timeout hit.");
            end
        end
    endtask

    // Read Transaction, verifying a specific value is read
    task enqueue_read ( input logic [3:0] addr, input logic [1:0] size, input logic [31:0] exp_read );
        logic [31:0] data [];
        begin
            data = new [1];
            data[0] = exp_read;
            SOC.enqueue_transaction(1'b1, 1'b0, addr, data, 1'b0, {1'b0, size}, 3'b0, 1'b1);
        end
    endtask

    // Write Transaction
    task enqueue_write ( input logic [3:0] addr, input logic [1:0] size, input logic [31:0] wdata );
        logic [31:0] data [];
        begin
            data = new [1];
            data[0] = wdata;
            SOC.enqueue_transaction(1'b1, 1'b1, addr, data, 1'b0, {2'b0, size}, 3'b0, 1'b0);
        end
    endtask

    // Write Transaction Intended for a different subordinate from yours
    task enqueue_fakewrite ( input logic [3:0] addr, input logic [1:0] size, input logic [31:0] wdata );
        logic [31:0] data [];
        begin
            data = new [1];
            data[0] = wdata;
            SOC.enqueue_transaction(1'b0, 1'b1, addr, data, 1'b0, {1'b0, size}, 3'b0, 1'b0);
        end
    endtask

    // Create a burst read of size based on the burst type.
    // If INCR, burst size dependent on dynamic array size
    task enqueue_burst_read ( input logic [3:0] base_addr, input logic [1:0] size, input logic [2:0] burst, input logic [31:0] data [] );
        SOC.enqueue_transaction(1'b1, 1'b0, base_addr, data, 1'b0, {1'b0, size}, burst, 1'b1);
    endtask

    // Create a burst write of size based on the burst type.
    task enqueue_burst_write ( input logic [3:0] base_addr, input logic [1:0] size, input logic [2:0] burst, input logic [31:0] data [] );
        SOC.enqueue_transaction(1'b1, 1'b1, base_addr, data, 1'b0, {1'b0, size}, burst, 1'b1);
    endtask

    // Run n transactions, where a k-beat burst counts as k transactions.
    task execute_transactions (input int num_transactions);
        SOC.run_transactions(num_transactions);
    endtask

    // Finish the current transaction
    task finish_transactions();
        SOC.wait_done();
    endtask
    
  
    // enqueue_transaction( sel, write, addr, data, exp_error, size (0 = 1byte, 1 = 2byte, 2 = 4byte), burst, verify (check hrdata agianst data on a read));

    initial begin
        n_rst = 1;

        testname = "Register reset values";
        reset_dut;

        SOC.reset_model();  //test reset
        SOC.enqueue_transaction(1, 0, 4'h4, '{32'd0}, 0, 1, 0, 1);  //test reads
        SOC.enqueue_transaction(1, 0, 4'h6, '{32'd0}, 0, 1, 0, 1);
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd0}, 0, 0, 0, 1);
        SOC.enqueue_transaction(1, 0, 4'hC, '{32'd0}, 0, 0, 0, 1);
        SOC.enqueue_transaction(1, 0, 4'hD, '{32'd0}, 0, 0, 0, 1);

        SOC.run_transactions(5);
        SOC.wait_done();

        testname = "Write 1/2/4 bytes";

        SOC.enqueue_transaction(1, 1, 4'h0, '{32'hAA}, 0, 0, 0, 0);         //push 1 byte
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd1}, 0, 0, 0, 1);          //occupancy = 1
        SOC.enqueue_transaction(1, 1, 4'h0, '{32'hBBAA}, 0, 1, 0, 0);       //push 2 bytes
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd3}, 0, 0, 0, 1);          //occupancy = 3
        SOC.enqueue_transaction(1, 1, 4'h0, '{32'hDDCCBBAA}, 0, 2, 0, 0);   //push 3 bytes
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd7}, 0, 0, 0, 1);          //occupancy = 7

        SOC.run_transactions(6);
        SOC.wait_done();

        testname = "Read 1/2/4 bytes";

        testname = "Read 1/2/4 bytes";

        SOC.enqueue_transaction(1, 0, 4'h0, '{32'hAA},       0, 0, 0, 1);  // pop 1
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd6},        0, 0, 0, 1);  // occupancy = 6
        SOC.enqueue_transaction(1, 0, 4'h0, '{32'hBBAA},     0, 1, 0, 1);  // pop 2
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd4},        0, 0, 0, 1);  // occupancy = 4
        SOC.enqueue_transaction(1, 0, 4'h0, '{32'hDDCCBBAA}, 0, 2, 0, 1);  // pop 4
        SOC.enqueue_transaction(1, 0, 4'h8, '{32'd0},        0, 0, 0, 1);  // occupancy = 0

        SOC.run_transactions(6);
        SOC.wait_done();

        testname = "Status bit mapping";
        testname = "Error bit mapping";
        testname = "Occupancy tracking";
        testname = "Send-command decode";
        testname = "Flush buffer";
        testname = "Invalid transactions";
        testname = "Back-to-back transfers";
        testname = "Deselected bus";
        testname = "Sticky error bits";
        testname = "Stalled write";
        testname = "Stalled read";
        testname = "Back to back stall";

        $finish;
    end
endmodule

/* verilator coverage_on */

