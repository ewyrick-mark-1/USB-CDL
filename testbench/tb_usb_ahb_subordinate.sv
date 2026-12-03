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
    logic [2:0] hburst;     // driven by the model; not connected to the DUT (burst bonus)
    logic hwrite;           // 0: read, 1: write
    logic [31:0] hwdata;    // write data bus
    logic [31:0] hrdata;    // read data bus
    logic hresp;
    logic hready;

    //ahb sub only
    logic d_mode;   // 1: output/drive mode, 0: receiving/passive mode

    // internal signals (RX / TX / data buffer side)
    // RX -> AHB
    logic [3:0] RX_Packet;
    logic       RX_Data_Ready;
    logic       RX_Transfer_Active;
    logic       RX_Error;
    // buffer <-> AHB
    logic [6:0] Buffer_Occupancy;
    logic [7:0] RX_Data;
    logic       Get_RX_Data;
    logic       Store_TX_Data;
    logic [7:0] TX_Data;
    logic       Clear;
    // AHB <-> TX
    logic [3:0] TX_Packet;
    logic       TX_Transfer_Active;
    logic       TX_Error;


    ahb_model_updated #(.DATA_WIDTH(4)) SOC (
        .clk(clk),
        .hsel(hsel),
        .haddr(haddr),
        .hsize(hsize),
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
        .hsize(hsize[1:0]),
        .htrans(htrans),
        .hwrite(hwrite),
        .hwdata(hwdata),
        .hrdata(hrdata),
        .hresp(hresp),
        .hready(hready),
        .d_mode(d_mode),
        .rx_packet(RX_Packet),
        .rx_data_ready(RX_Data_Ready),
        .rx_transfer_active(RX_Transfer_Active),
        .rx_error(RX_Error),
        .buffer_occupancy(Buffer_Occupancy),
        .rx_data(RX_Data),
        .get_rx_data(Get_RX_Data),
        .store_tx_data(Store_TX_Data),
        .tx_data(TX_Data),
        .clear(Clear),
        .tx_packet(TX_Packet),
        .tx_transfer_active(TX_Transfer_Active),
        .tx_error(TX_Error)
    );

    // fake data buffer (stands in for the 64B FIFO)
    logic [7:0] fifo[$];

    always @(posedge clk) begin
        if (!n_rst || Clear) fifo.delete();
        else begin
            if (Store_TX_Data)                  fifo.push_back(TX_Data);
            if (Get_RX_Data && fifo.size() > 0) void'(fifo.pop_front());
        end
    end

    // Questa won't allow a continuous assign from a queue, so refresh the
    // buffer outputs 1 ns after every clock edge. That's after the posedge
    // push/pop and before the bus model checks hrdata on the negedge.
    always @(clk) begin
        #1;
        RX_Data          = (fifo.size() > 0) ? fifo[0] : 8'h00;
        Buffer_Occupancy = fifo.size();
    end

    // fake TX (latches PID, stays busy, then finishes)
    logic [3:0] last_tx_pid;

    always begin
        @(posedge clk iff TX_Packet != 4'b0000);
        last_tx_pid        = TX_Packet;
        @(negedge clk);                            // inputs change away from the rising edge
        TX_Transfer_Active = 1'b1;
        repeat (10) @(posedge clk);
        @(negedge clk);
        TX_Transfer_Active = 1'b0;
    end

    // fake RX: payload lands in the buffer first, then a 1-cycle RX_Data_Ready pulse
    task automatic rx_send(input logic [3:0] pid, input int nbytes = 0);
        for (int i = 0; i < nbytes; i++) fifo.push_back(8'h10 + i);
        @(negedge clk);
        RX_Packet     = pid;
        RX_Data_Ready = 1'b1;
        @(negedge clk);
        RX_Data_Ready = 1'b0;
    endtask

    task rx_error;
        @(negedge clk); RX_Error = 1'b1;
        @(negedge clk); RX_Error = 1'b0;
    endtask

    task tx_error;
        @(negedge clk); TX_Error = 1'b1;
        @(negedge clk); TX_Error = 1'b0;
    endtask

    // start every RX/TX input at a known value
    initial begin
        RX_Packet          = '0;
        RX_Data_Ready      = 1'b0;
        RX_Transfer_Active = 1'b0;
        RX_Error           = 1'b0;
        TX_Transfer_Active = 1'b0;
        TX_Error           = 1'b0;
        last_tx_pid        = '0;
    end

    // Supporting Tasks from the course example tb_ahb_subordinate_cdl.sv
    //============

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
                finish_transactions();      // added: wait for the read before checking it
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
    
    //Supporting Tasks added 
    //====================


    // transfers that should get an AHB error response
    task enqueue_error_write (input logic [3:0] addr, input logic [1:0] size, input logic [31:0] wdata);
        logic [31:0] data [];
        begin data = new[1]; data[0] = wdata;
            SOC.enqueue_transaction(1'b1, 1'b1, addr, data, 1'b1, {1'b0, size}, 3'b0, 1'b0); end
    endtask

    task enqueue_error_read (input logic [3:0] addr, input logic [1:0] size);
        logic [31:0] data [];
        begin data = new[1]; data[0] = 32'h0;
            SOC.enqueue_transaction(1'b1, 1'b0, addr, data, 1'b1, {1'b0, size}, 3'b0, 1'b0); end
    endtask

    // USB PIDs
    localparam PID_OUT = 4'b0001, PID_IN = 4'b1001, PID_ACK = 4'b0010, PID_NAK = 4'b1010, PID_STALL = 4'b1110, PID_DATA0 = 4'b0011, PID_DATA1 = 4'b1011;
    
    // run n queued transactions and wait for them
    task run (input int n);
        execute_transactions(n);
        finish_transactions();
    endtask

  
    // enqueue_transaction( sel, write, addr, data, exp_error, size (0 = 1byte, 1 = 2byte, 2 = 4byte), burst, verify (check hrdata agianst data on a read));

    initial begin
        n_rst = 1;

        testname = "Register reset values";
        reset_dut;

        reset_model();  //test reset
        enqueue_read(4'h4, 2'd1, 32'd0);  //test reads
        enqueue_read(4'h6, 2'd1, 32'd0);
        enqueue_read(4'h8, 2'd0, 32'd0);
        enqueue_read(4'hC, 2'd0, 32'd0);
        enqueue_read(4'hD, 2'd0, 32'd0);
        run(5);

        testname = "Write 1/2/4 bytes";

        enqueue_write(4'h0, 2'd0, 32'hAA);          //push 1 byte
        enqueue_read (4'h8, 2'd0, 32'd1);           //occupancy = 1
        enqueue_write(4'h0, 2'd1, 32'hBBAA);        //push 2 bytes
        enqueue_read (4'h8, 2'd0, 32'd3);           //occupancy = 3
        enqueue_write(4'h0, 2'd2, 32'hDDCCBBAA);    //push 4 bytes
        enqueue_read (4'h8, 2'd0, 32'd7);           //occupancy = 7
        run(6);

        testname = "Read 1/2/4 bytes";

        testname = "Read 1/2/4 bytes";

        enqueue_read(4'h0, 2'd0, 32'hAA);          // pop 1
        enqueue_read(4'h8, 2'd0, 32'd6);           // occupancy = 6
        enqueue_read(4'h0, 2'd1, 32'hBBAA);        // pop 2
        enqueue_read(4'h8, 2'd0, 32'd4);           // occupancy = 4
        enqueue_read(4'h0, 2'd2, 32'hDDCCBBAA);    // pop 4
        enqueue_read(4'h8, 2'd0, 32'd0);           // occupancy = 0
        run(6);

        testname = "Status bit mapping";

        fifo.delete();

        rx_send(4'b1001);                       // IN : bit 1
        enqueue_read(4'h4, 2'd1, 32'h0002);
        execute_transactions(1); finish_transactions();

        rx_send(4'b0001);                       // OUT : bit 2
        enqueue_read(4'h4, 2'd1, 32'h0004);
        execute_transactions(1); finish_transactions();

        rx_send(4'b0010);                       // ACK : bit 3
        enqueue_read(4'h4, 2'd1, 32'h0008);
        execute_transactions(1); finish_transactions();

        rx_send(4'b0011, 4);                    // DATA0 + 4 bytes : bit 4 + bit 0
        enqueue_read(4'h4, 2'd1, 32'h0011);
        execute_transactions(1); finish_transactions();

        enqueue_read(4'h0, 2'd2, 32'h13121110); // drain the 4 bytes
        enqueue_read(4'h4, 2'd1, 32'h0010);     // bit 0 clears, bit 4 stays
        execute_transactions(2); finish_transactions();

        rx_send(4'b1011, 2);                    // DATA1 + 2 bytes : bit 5 + bit 0
        enqueue_read(4'h4, 2'd1, 32'h0021);
        execute_transactions(1); finish_transactions();

        @(negedge clk); RX_Transfer_Active = 1'b1;              // bit 8
        enqueue_read(4'h4, 2'd1, 32'h0121);
        execute_transactions(1); finish_transactions();
        @(negedge clk); RX_Transfer_Active = 1'b0;

        @(negedge clk); TX_Transfer_Active = 1'b1;              // bit 9
        enqueue_read(4'h4, 2'd1, 32'h0221);
        execute_transactions(1); finish_transactions();
        @(negedge clk); TX_Transfer_Active = 1'b0;

        fifo.delete();

        testname = "Error bit mapping";

        rx_error();
        enqueue_read(4'h6, 2'd1, 32'h0001); run(1);
        rx_send(PID_OUT);
        enqueue_read(4'h6, 2'd1, 32'h0000); run(1);  // good packet clears bit 0
        tx_error();
        enqueue_read(4'h6, 2'd1, 32'h0100); run(1);
        rx_error();
        enqueue_read(4'h6, 2'd1, 32'h0101); run(1);
        rx_send(PID_OUT);                            // clear bit 0
        enqueue_write(4'hC, 2'd0, 32'd3); run(1);    // new send clears bit 8
        poll_until(4'hC, 2'd0, 32'd0);
        enqueue_read(4'h6, 2'd1, 32'h0000); run(1);

        testname = "Occupancy tracking";

        fifo.delete();
        enqueue_write(4'h0, 2'd2, 32'h03020100);
        enqueue_write(4'h0, 2'd2, 32'h07060504);
        enqueue_write(4'h0, 2'd1, 32'h0908);
        enqueue_read (4'h8, 2'd0, 32'd10);                 // N = 10
        enqueue_read (4'h0, 2'd1, 32'h0100);
        enqueue_read (4'h0, 2'd0, 32'h02);
        enqueue_read (4'h8, 2'd0, 32'd7);                  // N - M = 10 - 3
        enqueue_read (4'h0, 2'd2, 32'h06050403);
        enqueue_read (4'h0, 2'd1, 32'h0807);
        enqueue_read (4'h0, 2'd0, 32'h09);
        enqueue_read (4'h8, 2'd0, 32'd0);
        run(11);

        testname = "Send-command decode";

        fifo.delete();
        enqueue_write(4'h0, 2'd2, 32'h44332211); run(1);                                                // DATA0/DATA1 bytes in the buffer

        enqueue_write(4'hC, 2'd0, 32'd1); run(1);                                                       // DATA0
        repeat (2) @(negedge clk);                                                                   // let TX latch the PID
        assert (last_tx_pid == PID_DATA0) else $error("%s: 1 sent %b", testname, last_tx_pid);
        poll_until(4'hC, 2'd0, 32'd0);                                                                  // clears after the send

        enqueue_write(4'hC, 2'd0, 32'd2); run(1);                                                       //DATA1
        repeat (2) @(negedge clk);                                                                   // let TX latch the PID
        assert (last_tx_pid == PID_DATA1) else $error("%s: 2 sent %b", testname, last_tx_pid);
        poll_until(4'hC, 2'd0, 32'd0);

        enqueue_write(4'hC, 2'd0, 32'd3); run(1);                                                       // ACK
        repeat (2) @(negedge clk);                                                                   // let TX latch the PID
        assert (last_tx_pid == PID_ACK) else $error("%s: 3 sent %b", testname, last_tx_pid);
        poll_until(4'hC, 2'd0, 32'd0);

        enqueue_write(4'hC, 2'd0, 32'd4); run(1);                                                       // NAK
        repeat (2) @(negedge clk);                                                                   // let TX latch the PID
        assert (last_tx_pid == PID_NAK) else $error("%s: 4 sent %b", testname, last_tx_pid);
        poll_until(4'hC, 2'd0, 32'd0);

        enqueue_write(4'hC, 2'd0, 32'd5); run(1);                                                       // STALL
        repeat (2) @(negedge clk);                                                                   // let TX latch the PID
        assert (last_tx_pid == PID_STALL) else $error("%s: 5 sent %b", testname, last_tx_pid);
        poll_until(4'hC, 2'd0, 32'd0);

        // invalid values: nothing should be sent
        last_tx_pid = '0;
        enqueue_write(4'hC, 2'd0, 32'd0);
        enqueue_write(4'hC, 2'd0, 32'd6);
        enqueue_write(4'hC, 2'd0, 32'd7);
        enqueue_write(4'hC, 2'd0, 32'hFF);
        run(4);
        repeat (5) @(posedge clk);
        assert (last_tx_pid == '0) else $error("%s: invalid value sent %b", testname, last_tx_pid);

        fifo.delete();

        testname = "Flush buffer"; // Buffer clears (occupancy 0) and 0xD returns to 0 

        enqueue_write(4'h0, 2'd2, 32'h11111111);
        enqueue_write(4'h0, 2'd2, 32'h22222222);
        enqueue_read (4'h8, 2'd0, 32'd8);
        run(3);
        enqueue_write(4'hD, 2'd0, 32'd1); run(1);
        enqueue_read (4'h8, 2'd0, 32'd0);
        enqueue_read (4'hD, 2'd0, 32'd0);
        run(2);

        testname = "Invalid transactions";

        enqueue_error_write(4'h4, 2'd1, 32'hFFFF);   // read-only
        enqueue_error_write(4'h6, 2'd1, 32'hFFFF);   // read-only
        enqueue_error_write(4'h8, 2'd0, 32'hFF);     // read-only
        enqueue_error_write(4'hE, 2'd0, 32'hFF);     // unmapped
        enqueue_error_read (4'hE, 2'd0);             // unmapped
        enqueue_error_read (4'hA, 2'd0);             // unmapped
        run(6);
        enqueue_read(4'h4, 2'd1, 32'h0004);          // nothing changed (OUT bit still set from the error test)
        enqueue_read(4'h6, 2'd1, 32'h0);
        enqueue_read(4'h8, 2'd0, 32'h0);
        run(3);

        testname = "Back-to-back transfers";

        enqueue_write(4'h0, 2'd2, 32'hDDCCBBAA);
        enqueue_read (4'h8, 2'd0, 32'd4);            // sees the write right away
        enqueue_write(4'h0, 2'd1, 32'hFFEE);
        enqueue_read (4'h0, 2'd2, 32'hDDCCBBAA);
        enqueue_read (4'h8, 2'd0, 32'd2);
        enqueue_read (4'h0, 2'd1, 32'hFFEE);
        enqueue_read (4'h8, 2'd0, 32'd0);
        run(7);  

        testname = "Deselected bus";

        last_tx_pid = '0;
        enqueue_fakewrite(4'h0, 2'd2, 32'hDEADBEEF);
        enqueue_fakewrite(4'hC, 2'd0, 32'd3);
        enqueue_fakewrite(4'hD, 2'd0, 32'd1);
        run(3);
        enqueue_read(4'h8, 2'd0, 32'd0);
        enqueue_read(4'hC, 2'd0, 32'd0);
        run(2);
        assert (fifo.size() == 0 && last_tx_pid == 0) else $error("%s: deselected write had an effect", testname);

        testname = "Sticky error bits";

        rx_error();
        repeat (20) @(posedge clk);
        enqueue_read(4'h6, 2'd1, 32'h0001);
        enqueue_read(4'h6, 2'd1, 32'h0001);             // reading doesn't clear it
        run(2);
        tx_error();
        repeat (20) @(posedge clk);
        enqueue_read(4'h6, 2'd1, 32'h0101); run(1);
        rx_send(PID_OUT);                               // clean up for the next test
        enqueue_write(4'hC, 2'd0, 32'd3); run(1);
        poll_until(4'hC, 2'd0, 32'd0);

        testname = "Stalled write";

        fifo.delete();
        enqueue_write(4'h0, 2'd2, 32'h44332211); run(1);   // DUT stalls 3 cycles to push 4 bytes
        assert (fifo == '{8'h11, 8'h22, 8'h33, 8'h44}) else $error("%s: FIFO holds %p", testname, fifo);

        testname = "Stalled read";

        fifo.delete();
        for (int i = 0; i < 8; i++) fifo.push_back(8'hA0 + i);   // preload from the "RX side"
        enqueue_read(4'h0, 2'd2, 32'hA3A2A1A0); run(1);
        assert (fifo.size() == 4) else $error("%s: popped %0d bytes, expected 4", testname, 8 - fifo.size());

        testname = "Back to back stall";

        testname = "Back to back stall";
        fifo.delete();
        enqueue_write(4'h0, 2'd2, 32'h04030201);
        enqueue_read (4'h0, 2'd1, 32'h0201);
        enqueue_write(4'h0, 2'd1, 32'h0605);
        enqueue_read (4'h0, 2'd2, 32'h06050403);
        enqueue_read (4'h8, 2'd0, 32'd0);
        run(5);

        $finish;
    end
endmodule

/* verilator coverage_on */

