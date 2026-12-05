`timescale 1ns / 10ps
/* verilator coverage_off */

module tb_usb_tx ();

    localparam CLK_PERIOD = 10ns;
    localparam TIMEOUT = 2000;

    localparam PID_ACK   = 4'b0010;
    localparam PID_NAK   = 4'b1010;
    localparam PID_STALL = 4'b1110;
    localparam PID_DATA0 = 4'b0011;
    localparam PID_DATA1 = 4'b1011;

    localparam logic [15:0] CRC16_VALUE = 16'hBEEF;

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

    // USB TX inputs
    logic [3:0] tx_packet;
    logic [7:0] tx_packet_data;
    logic [6:0] buffer_occupancy;

    // USB TX outputs
    logic dp_out;
    logic dm_out;
    logic get_tx_packet_data;
    logic tx_transfer_active;
    logic tx_error;

    string testname;

    // DUT
    usb_tx DUT (
        .clk(clk),
        .n_rst(n_rst),
        .tx_packet(tx_packet),
        .tx_packet_data(tx_packet_data),
        .buffer_occupancy(buffer_occupancy),
        .dp_out(dp_out),
        .dm_out(dm_out),
        .get_tx_packet_data(get_tx_packet_data),
        .tx_transfer_active(tx_transfer_active),
        .tx_error(tx_error)
    );

    logic [7:0] fifo[$];

    int fifo_read_count;

    // First-word fall-through FIFO read model (head is visible before the pop)
    always @(posedge clk) begin
        if (!n_rst) begin
            fifo.delete();
            fifo_read_count <= 0;
        end
        else begin
            if (get_tx_packet_data && fifo.size() > 0) begin
                void'(fifo.pop_front());
                fifo_read_count <= fifo_read_count + 1;
            end
        end
    end

    // Update FIFO occupancy and head byte after the clock edge
    always @(clk) begin
        #1;
        buffer_occupancy = fifo.size();
        tx_packet_data = (fifo.size() > 0) ? fifo[0] : 8'h00;
    end

    logic capture_enable;
    logic [1:0] line_capture[$];

    // Capture the USB line state every clock while the transfer is active.
    // Only DUT ports are used, so this also works on the synthesized netlist.
    // The small delay samples outputs after nonblocking updates.
    always @(posedge clk) begin
        if (capture_enable && tx_transfer_active) begin
            #0.01;
            line_capture.push_back({dp_out, dm_out});
        end
    end

    task reset_dut;
        begin
            n_rst = 0;
            tx_packet = 4'b0000;
            capture_enable = 0;
            fifo.delete();
            line_capture.delete();

            @(posedge clk);
            @(posedge clk);
            @(negedge clk);
            n_rst = 1;

            @(posedge clk);
            @(posedge clk);
        end
    endtask

    // Load bytes into the FIFO
    task automatic load_fifo(input int nbytes, input logic [7:0] start_data);
        begin
            @(negedge clk);
            for (int i = 0; i < nbytes; i++) begin
                fifo.push_back(start_data + i);
            end
            @(posedge clk);
            @(negedge clk);
        end
    endtask

    // Clear captured serial output
    task clear_capture;
        begin
            @(negedge clk);
            line_capture.delete();
            fifo_read_count = 0;
        end
    endtask

    // Start a USB packet (tx_packet is a one clock pulse)
    task automatic start_packet(input logic [3:0] pid);
        begin
            @(negedge clk);
            tx_packet = pid;
            capture_enable = 1;
            @(negedge clk);
            tx_packet = 4'b0000;
        end
    endtask

    // Wait for the USB TX module to finish
    task wait_for_tx_done;
        int iters;
        begin
            iters = 0;

            while (tx_transfer_active && iters < TIMEOUT) begin
                @(negedge clk);
                iters++;
            end

            if (iters >= TIMEOUT)
                $error("%s: TX transfer timeout", testname);

            if (tx_error)
                $error("%s: TX reported an unexpected error", testname);
        end
    endtask

    // Release the packet input and allow the DUT to re-arm
    task release_packet;
        begin
            @(negedge clk);
            capture_enable = 0;
            tx_packet = 4'b0000;

            repeat (2) @(posedge clk);
        end
    endtask

    // Check that the transfer produced serial output and EOP
    task check_serial_output;
        int se0_count;
        bit found_eop;
        begin
            se0_count = 0;
            found_eop = 0;

            assert (line_capture.size() > 0)
                else $error("%s: No serial output captured", testname);

            foreach (line_capture[i]) begin
                if (line_capture[i] == 2'b00) begin
                    se0_count++;
                end
                else if (se0_count >= 2 && line_capture[i] == 2'b10) begin
                    found_eop = 1;
                end
            end

            assert (found_eop)
                else $error("%s: Expected USB EOP was not captured", testname);
        end
    endtask

    // Run a successful packet transmission
    task automatic run_success_test(
        input logic [3:0] pid,
        input int nbytes,
        input logic [7:0] start_data
    );
        int expected_reads;
        begin
            clear_capture();

            if (nbytes > 0)
                load_fifo(nbytes, start_data);

            expected_reads = nbytes;

            start_packet(pid);
            wait_for_tx_done();

            // Allow final output capture to complete
            repeat (2) @(posedge clk);
            capture_enable = 0;

            assert (!tx_error)
                else $error("%s: Unexpected TX error", testname);

            assert (fifo_read_count == expected_reads)
                else $error("%s: FIFO read %0d bytes, expected %0d",
                            testname, fifo_read_count, expected_reads);

            if (nbytes > 0)
                assert (fifo.size() == 0)
                    else $error("%s: FIFO was not emptied", testname);

            check_serial_output();

            release_packet();
        end
    endtask

    // Run a packet that should fail because the FIFO is empty
    task automatic run_empty_fifo_test(input logic [3:0] pid);
        int iters;
        begin
            clear_capture();
            fifo.delete();

            start_packet(pid);

            iters = 0;
            while (!tx_error && iters < TIMEOUT) begin
                @(negedge clk);
                iters++;
            end

            assert (tx_error)
                else $error("%s: Expected TX error was not asserted", testname);

            wait_for_tx_done();

            release_packet();
        end
    endtask

    initial begin
        tx_packet          = 4'b0000;
        tx_packet_data     = 8'h00;
        buffer_occupancy   = 0;
        capture_enable     = 0;
        fifo_read_count    = 0;
    end

    initial begin
        n_rst = 1;

        testname = "Reset";
        reset_dut();

        testname = "DATA0 single-byte transfer";
        run_success_test(PID_DATA0, 1, 8'hA0);

        testname = "DATA0 multi-byte transfer";
        run_success_test(PID_DATA0, 4, 8'hA0);

        testname = "DATA1 single-byte transfer";
        run_success_test(PID_DATA1, 1, 8'hB0);

        testname = "DATA1 multi-byte transfer";
        run_success_test(PID_DATA1, 4, 8'hB0);

        testname = "ACK handshake";
        run_success_test(PID_ACK, 0, 8'h00);

        testname = "NAK handshake";
        run_success_test(PID_NAK, 0, 8'h00);

        testname = "STALL handshake";
        run_success_test(PID_STALL, 0, 8'h00);

        testname = "DATA0 with empty FIFO";
        run_empty_fifo_test(PID_DATA0);

        testname = "DATA1 with empty FIFO";
        run_empty_fifo_test(PID_DATA1);

        testname = "Bit stuffing - all ones";
        clear_capture();
        load_fifo(1, 8'hFF);
        start_packet(PID_DATA0);
        wait_for_tx_done();
        repeat (2) @(posedge clk);
        capture_enable = 0;
        check_serial_output();
        release_packet();

        testname = "Bit stuffing - byte boundary";
        clear_capture();
        load_fifo(2, 8'hFC);
        start_packet(PID_DATA1);
        wait_for_tx_done();
        repeat (2) @(posedge clk);
        capture_enable = 0;
        check_serial_output();
        release_packet();

        testname = "Back-to-back DATA0 and DATA1";
        run_success_test(PID_DATA0, 2, 8'h10);
        run_success_test(PID_DATA1, 2, 8'h20);

        testname = "Back-to-back handshake packets";
        run_success_test(PID_ACK, 0, 8'h00);
        run_success_test(PID_NAK, 0, 8'h00);
        run_success_test(PID_STALL, 0, 8'h00);

        $display("USB TX testbench completed.");
        $finish;
    end

endmodule

/* verilator coverage_on */