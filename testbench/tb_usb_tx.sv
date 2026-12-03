`timescale 1ns / 10ps
/* verilator coverage_off */

// tb_usb_tx - TX testbench, one test per TX row of the verification plan plus
// error requests, request while busy, 0x00/0xFF payloads and reset mid packet.
// Buffer model: a queue driving tx_packet_data / buffer_occupancy.
// Host model: samples the middle of each bit, NRZI decodes, checks SYNC,
// bytes, CRC16, EOP (SE0 SE0 J) and that every edge is on the 12 Mb/s grid.

module tb_usb_tx ();

    localparam CLK_PERIOD = 10ns;
    localparam real BIT_NS = 1000.0 / 12.0;    // 83.33 ns per bit at 12 Mb/s

    // must match the DUT parameter default in usb_tx.sv
    localparam logic [15:0] DUMMY_CRC16 = 16'hBEEF;

    localparam logic [3:0] PID_OUT   = 4'b0001;
    localparam logic [3:0] PID_IN    = 4'b1001;
    localparam logic [3:0] PID_DATA0 = 4'b0011;
    localparam logic [3:0] PID_DATA1 = 4'b1011;
    localparam logic [3:0] PID_ACK   = 4'b0010;
    localparam logic [3:0] PID_NAK   = 4'b1010;
    localparam logic [3:0] PID_STALL = 4'b1110;

    // line symbols {dp, dm}
    localparam logic [1:0] J   = 2'b10;
    localparam logic [1:0] SE0 = 2'b00;

    typedef logic [7:0] byteq_t[$];

    initial begin
        $dumpfile("waveform.vcd");
        $dumpvars;
    end

    logic clk, n_rst;

    // clockgen
    /* verilator lint_off BLKSEQ */
    always begin
        clk = 0;
        #(CLK_PERIOD / 2.0);
        clk = 1;
        #(CLK_PERIOD / 2.0);
    end
    /* verilator lint_on BLKSEQ */

    string testname;

    // DUT ports
    logic [3:0] tx_packet;
    logic       tx_transfer_active;
    logic       tx_error;
    logic [7:0] tx_packet_data;
    logic [6:0] buffer_occupancy;
    logic       get_tx_packet_data;
    logic       dp_out, dm_out;

    usb_tx DUT (
        .clk(clk),
        .n_rst(n_rst),
        .tx_packet(tx_packet),
        .tx_transfer_active(tx_transfer_active),
        .tx_error(tx_error),
        .tx_packet_data(tx_packet_data),
        .buffer_occupancy(buffer_occupancy),
        .get_tx_packet_data(get_tx_packet_data),
        .dp_out(dp_out),
        .dm_out(dm_out)
    );

    wire [1:0] line = {dp_out, dm_out};

    // ========================================================================
    // Data buffer model (first-word fall-through)
    // ========================================================================
    logic [7:0] fifo[$];
    int         n_get;                         // get_tx_packet_data pulses
    int         n_get_empty;                   // gets while the model was empty

    task automatic load_buffer(input byteq_t bytes);
        foreach (bytes[i]) fifo.push_back(bytes[i]);
        @(negedge clk);                        // outputs follow at the next edge
        @(negedge clk);
    endtask

    /* verilator lint_off BLKSEQ */
    always @(posedge clk) begin : buffer_model
        if (get_tx_packet_data) begin
            n_get++;
            if (fifo.size() > 0) void'(fifo.pop_front());
            else                 n_get_empty++;
        end
        buffer_occupancy <= 7'(fifo.size());
        tx_packet_data   <= (fifo.size() > 0) ? fifo[0] : 8'h00;
    end
    /* verilator lint_on BLKSEQ */

    // ========================================================================
    // Monitor
    // ========================================================================
    int   n_err_pulse, n_width_err, n_idle_line_err, n_reset_err;
    logic prev_get, prev_err, rst_low_prev;

    initial begin
        n_get = 0; n_get_empty = 0;
        n_err_pulse = 0; n_width_err = 0; n_idle_line_err = 0; n_reset_err = 0;
        prev_get = 0; prev_err = 0; rst_low_prev = 0;
    end

    /* verilator lint_off BLKSEQ */
    /* verilator lint_off SYNCASYNCNET */
    always @(negedge clk) begin : monitor
        if (!n_rst) begin
            // skip the clock reset fell on
            if (rst_low_prev && (tx_transfer_active || tx_error || get_tx_packet_data || (line != J)))
                n_reset_err++;
            rst_low_prev = 1'b1;
            prev_get = 0; prev_err = 0;
        end else begin
            rst_low_prev = 1'b0;
            if (tx_error) begin
                n_err_pulse++;
                if (prev_err) n_width_err++;
            end
            if (get_tx_packet_data && prev_get) n_width_err++;
            if (!tx_transfer_active && (line != J)) n_idle_line_err++;
            prev_get = get_tx_packet_data;
            prev_err = tx_error;
        end
    end
    /* verilator lint_on SYNCASYNCNET */
    /* verilator lint_on BLKSEQ */

    // line transition log for bit-grid checks
    realtime edge_t[$];
    always @(dp_out or dm_out) edge_t.push_back($realtime);

    // ========================================================================
    // Host model: receive one packet from dp_out / dm_out
    // ========================================================================
    typedef struct {
        bit      seen;                         // a packet started before the timeout
        bit      sync_ok;                      // SYNC = KJKJKJKK
        bit      whole_bytes;                  // bit count is a multiple of 8
        int      n_se0;                        // SE0 bit times in the EOP
        bit      eop_j;                        // EOP ends in J
        bit      grid_ok;                      // every edge on the 12 Mb/s grid
        bit      active_ok;                    // tx_transfer_active high for the whole packet
        int      n_bits;                       // bits after SYNC
        realtime t_start, t_end;               // first K, end of EOP J
        logic [7:0] bytes[$];                  // PID and everything after it
    } pkt_t;

    task automatic host_receive(output pkt_t p, input realtime timeout = 20us);
        realtime     t0, t_edge;
        logic [1:0]  prev, sym;
        logic        bits[$];
        logic [7:0]  b;
        int          first_edge;

        p.seen = 0; p.sync_ok = 0; p.whole_bytes = 0; p.n_se0 = 0; p.eop_j = 0;
        p.grid_ok = 1; p.active_ok = 1; p.n_bits = 0; p.t_start = 0; p.t_end = 0;
        p.bytes.delete();

        // wait for the line to leave J (checked every falling edge; the DUT
        // changes the line on rising edges, so the edge was 5 ns ago)
        t0 = $realtime;
        while (line == J) begin
            @(negedge clk);
            if ($realtime - t0 > timeout) return;
        end
        p.seen     = 1'b1;
        t_edge     = $realtime - CLK_PERIOD / 2.0;
        p.t_start  = t_edge;
        first_edge = edge_t.size() - 1;

        // sample the middle of every bit time
        #(t_edge + BIT_NS / 2.0 - $realtime);
        prev = J;
        bits.delete();
        forever begin
            sym = line;
            if (!tx_transfer_active) p.active_ok = 1'b0;
            if (sym == SE0) break;
            bits.push_back(sym == prev);       // NRZI: same level = 1
            prev = sym;
            if (bits.size() > 2000) return;    // runaway
            #(BIT_NS);
        end
        while (line == SE0) begin
            p.n_se0++;
            if (!tx_transfer_active) p.active_ok = 1'b0;
            if (p.n_se0 > 10) return;
            #(BIT_NS);
        end
        p.eop_j = (line == J);
        if (!tx_transfer_active) p.active_ok = 1'b0;
        p.t_end = $realtime + BIT_NS / 2.0;

        // SYNC then whole bytes, LSB first
        if (bits.size() >= 8) begin
            p.sync_ok = 1'b1;
            for (int i = 0; i < 8; i++)
                if (bits[i] != ((i == 7) ? 1'b1 : 1'b0)) p.sync_ok = 1'b0;
        end
        p.n_bits      = bits.size() - 8;
        p.whole_bytes = (p.n_bits >= 0) && (p.n_bits % 8 == 0);
        for (int i = 8; i + 7 < bits.size(); i += 8) begin
            for (int k = 0; k < 8; k++) b[k] = bits[i + k];
            p.bytes.push_back(b);
        end

        // every transition in the packet lies on the bit grid
        for (int i = first_edge; i < edge_t.size(); i++) begin
            real nb, err;
            nb  = (edge_t[i] - t_edge) / BIT_NS;
            err = nb - $floor(nb + 0.5);
            if (err > 0.15 || err < -0.15) p.grid_ok = 1'b0;
        end
    endtask

    // ========================================================================
    // Checking
    // ========================================================================
    int test_num = 0, tests_passed = 0, n_checks = 0, n_fails = 0, fails_at_start = 0;
    int b_get, b_get_empty, b_err, v_width, v_idle, v_rst;

    task automatic check(input bit ok, input string what);
        n_checks++;
        if (!ok) begin
            n_fails++;
            $display("  FAIL [%s] %s (t = %0t)", testname, what, $time);
        end
    endtask

    task automatic mark();
        b_get       = n_get;
        b_get_empty = n_get_empty;
        b_err       = n_err_pulse;
    endtask

    function automatic int d_get();       return n_get       - b_get;       endfunction
    function automatic int d_get_empty(); return n_get_empty - b_get_empty; endfunction
    function automatic int d_err();       return n_err_pulse - b_err;       endfunction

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

    task automatic begin_test(input string name);
        test_num++;
        testname = name;
        $display("[%0t] Test %0d: %s", $time, test_num, name);
        fails_at_start = n_fails;
        tx_packet = 4'd0;
        fifo.delete();
        reset_dut;
        @(negedge clk);
        v_width = n_width_err;
        v_idle  = n_idle_line_err;
        v_rst   = n_reset_err;
        mark();
    endtask

    task automatic end_test();
        check(n_width_err     == v_width, "get_tx_packet_data and tx_error pulses are one clock wide");
        check(n_idle_line_err == v_idle,  "line is J whenever tx_transfer_active is low");
        check(n_reset_err     == v_rst,   "outputs at reset values while n_rst is low");
        if (n_fails == fails_at_start) begin
            tests_passed++;
            $display("  PASS  %s", testname);
        end else begin
            $display("  FAIL  %s (%0d failed checks)", testname, n_fails - fails_at_start);
        end
    endtask

    // one-clock PID request, like the AHB subordinate's 0xC write
    task automatic request(input logic [3:0] pid);
        @(negedge clk);
        tx_packet = pid;
        @(negedge clk);
        tx_packet = 4'd0;
    endtask

    // wait for tx_transfer_active to drop (packet finished)
    task automatic wait_idle(input realtime timeout = 100us);
        realtime t0;
        t0 = $realtime;
        while (tx_transfer_active && ($realtime - t0 < timeout)) @(negedge clk);
        check(!tx_transfer_active, "tx_transfer_active drops after the packet");
        repeat (2) @(negedge clk);
    endtask

    // checks common to every well-formed packet
    task automatic check_frame(input pkt_t p, input logic [3:0] pid);
        check(p.seen,        "packet seen on dp_out / dm_out");
        check(p.sync_ok,     "SYNC is KJKJKJKK");
        check(p.whole_bytes, $sformatf("whole bytes after SYNC (%0d bits), no bit stuffing", p.n_bits));
        check(p.n_se0 == 2,  $sformatf("EOP has 2 SE0 bit times (got %0d)", p.n_se0));
        check(p.eop_j,       "EOP ends in J");
        check(p.grid_ok,     "every line edge is on the 12 Mb/s bit grid");
        check(p.active_ok,   "tx_transfer_active high for the whole packet");
        check(p.bytes.size() >= 1, "PID byte present");
        if (p.bytes.size() >= 1)
            check(p.bytes[0] == {~pid, pid}, $sformatf("PID byte %h, expected %h", p.bytes[0], {~pid, pid}));
    endtask

    task automatic check_handshake(input logic [3:0] pid);
        pkt_t p;
        mark();
        fork request(pid); join_none
        host_receive(p);
        check_frame(p, pid);
        check(p.bytes.size() == 1, $sformatf("handshake is PID only (%0d bytes)", p.bytes.size()));
        check(d_get() == 0, "no bytes taken from the buffer");
        check(d_err() == 0, "no tx_error");
        wait_idle();
    endtask

    task automatic check_data(input logic [3:0] pid, input byteq_t payload);
        pkt_t p;
        load_buffer(payload);
        check(buffer_occupancy == 7'(payload.size()), "buffer loaded");
        mark();
        fork request(pid); join_none
        host_receive(p);
        check_frame(p, pid);
        check(p.bytes.size() == payload.size() + 3,
              $sformatf("PID + %0d bytes + CRC16 (got %0d bytes)", payload.size(), p.bytes.size()));
        if (p.bytes.size() == payload.size() + 3) begin
            int bad = 0;
            foreach (payload[i]) if (p.bytes[i + 1] !== payload[i]) bad++;
            check(bad == 0, $sformatf("payload matches, in order (%0d bytes wrong)", bad));
            check({p.bytes[payload.size() + 2], p.bytes[payload.size() + 1]} == DUMMY_CRC16,
                  "CRC16 sent LSB first (EF, BE)");
        end
        check(d_get() == payload.size(), $sformatf("%0d get pulses (got %0d)", payload.size(), d_get()));
        check(d_get_empty() == 0, "never reads an empty buffer");
        check(fifo.size() == 0, "buffer empty after the packet");
        check(d_err() == 0, "no tx_error");
        wait_idle();
        // bit count: SYNC + PID + payload + CRC16 + EOP, start to end
        check(((p.t_end - p.t_start) / BIT_NS > real'(8 * (payload.size() + 4) + 3) - 0.6) &&
              ((p.t_end - p.t_start) / BIT_NS < real'(8 * (payload.size() + 4) + 3) + 0.6),
              "packet length in bit times matches the byte count");
    endtask

    function automatic byteq_t count_bytes(input int n, input logic [7:0] first);
        byteq_t q;
        q.delete();
        for (int i = 0; i < n; i++) q.push_back(first + 8'(i));
        return q;
    endfunction

    function automatic byteq_t fill_bytes(input int n, input logic [7:0] value);
        byteq_t q;
        q.delete();
        for (int i = 0; i < n; i++) q.push_back(value);
        return q;
    endfunction

    function automatic byteq_t rand_bytes(input int n);
        byteq_t      q;
        /* verilator lint_off UNUSEDSIGNAL */
        int unsigned r;
        /* verilator lint_on UNUSEDSIGNAL */
        q.delete();
        for (int i = 0; i < n; i++) begin
            r = $urandom_range(255);
            q.push_back(8'(r));
        end
        return q;
    endfunction

    // ========================================================================
    // Tests
    // ========================================================================
    pkt_t p;

    initial begin
        n_rst     = 1'b1;
        tx_packet = 4'd0;

        // --------------------------------------------------------------------
        begin_test("Reset values");
        @(negedge clk);
        n_rst = 1'b0;
        repeat (3) @(negedge clk);
        check(!tx_transfer_active && !tx_error && !get_tx_packet_data, "outputs 0 during reset");
        check(line == J, "line J during reset");
        n_rst = 1'b1;
        repeat (20) @(negedge clk);
        check(!tx_transfer_active && (line == J), "idle J with no request");
        check(d_err() == 0, "no tx_error with tx_packet = 0");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Data0");
        check_data(PID_DATA0, count_bytes(8, 8'h01));
        end_test();

        // --------------------------------------------------------------------
        begin_test("Data1");
        check_data(PID_DATA1, rand_bytes(8));
        end_test();

        // --------------------------------------------------------------------
        begin_test("ACK");
        check_handshake(PID_ACK);
        end_test();

        // --------------------------------------------------------------------
        begin_test("NAK");
        check_handshake(PID_NAK);
        end_test();

        // --------------------------------------------------------------------
        begin_test("STALL");
        check_handshake(PID_STALL);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Full transfer 64B");
        check_data(PID_DATA0, rand_bytes(64));
        end_test();

        // --------------------------------------------------------------------
        begin_test("Payload sizes 1, 2, 63");
        check_data(PID_DATA1, count_bytes(1, 8'h5A));
        check_data(PID_DATA0, count_bytes(2, 8'hA0));
        check_data(PID_DATA1, rand_bytes(63));
        end_test();

        // --------------------------------------------------------------------
        begin_test("All-zero and all-one payloads");
        check_data(PID_DATA0, fill_bytes(64, 8'h00));      // a line edge every bit
        check_data(PID_DATA1, fill_bytes(64, 8'hFF));      // 512 bits with no edge
        end_test();

        // --------------------------------------------------------------------
        begin_test("Sequential Bulk Transfer");
        // every packet type an endpoint sends, back to back, in a fixed order
        check_data(PID_DATA0, count_bytes(16, 8'h10));
        check_handshake(PID_ACK);
        check_data(PID_DATA1, count_bytes(16, 8'h20));
        check_handshake(PID_NAK);
        check_data(PID_DATA0, count_bytes(4, 8'h30));
        check_handshake(PID_STALL);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Invalid PID request");
        // OUT, IN and an undefined value are not things an endpoint sends
        mark();
        request(PID_OUT);
        repeat (20) @(negedge clk);
        request(PID_IN);
        repeat (20) @(negedge clk);
        request(4'b0110);
        repeat (20) @(negedge clk);
        check(d_err() == 3, $sformatf("one tx_error per invalid request (got %0d)", d_err()));
        check(!tx_transfer_active && (line == J), "nothing sent");
        // the TX still works afterwards
        check_handshake(PID_ACK);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Data request with empty buffer");
        mark();
        request(PID_DATA0);
        repeat (20) @(negedge clk);
        request(PID_DATA1);
        repeat (20) @(negedge clk);
        check(d_err() == 2, $sformatf("one tx_error per request (got %0d)", d_err()));
        check(!tx_transfer_active && (line == J), "nothing sent");
        check(d_get() == 0, "no get pulses");
        check_data(PID_DATA0, count_bytes(3, 8'h70));
        end_test();

        // --------------------------------------------------------------------
        begin_test("Request while busy is ignored");
        load_buffer(count_bytes(8, 8'h40));
        mark();
        fork
            begin
                request(PID_DATA0);
                repeat (100) @(negedge clk);           // in the middle of the packet
                request(PID_STALL);
            end
        join_none
        host_receive(p);
        check_frame(p, PID_DATA0);
        check(p.bytes.size() == 11, "the first packet is sent whole");
        check(d_err() == 0, "no tx_error");
        wait_idle();
        repeat (30) @(negedge clk);
        check(!tx_transfer_active && (line == J), "the second request did not start a packet");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Reset in the middle of a packet");
        load_buffer(count_bytes(32, 8'h00));
        request(PID_DATA1);
        repeat (300) @(negedge clk);
        check(tx_transfer_active, "packet in progress");
        n_rst = 1'b0;
        @(negedge clk);
        check(!tx_transfer_active && (line == J), "reset returns the line to J at once");
        @(negedge clk);
        n_rst = 1'b1;
        fifo.delete();
        repeat (50) @(negedge clk);
        check(!tx_transfer_active && (line == J), "stays idle after reset");
        check_handshake(PID_NAK);
        end_test();

        // --------------------------------------------------------------------
        $display("");
        $display("==== tb_usb_tx: %0d of %0d tests passed, %0d checks, %0d failed ====",
                 tests_passed, test_num, n_checks, n_fails);
        if (n_fails == 0) $display("ALL TESTS PASSED");
        else              $error("%0d CHECKS FAILED", n_fails);
        $finish;
    end

    // watchdog
    initial begin
        #(5ms);
        $error("TIMEOUT");
        $finish;
    end

endmodule

/* verilator coverage_on */
