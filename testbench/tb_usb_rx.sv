`timescale 1ns / 10ps
/* verilator coverage_off */

// ============================================================================
// tb_usb_rx: self-checking testbench for usb_rx (ECE 33700 CDL, Team 4)
//
// One test per RX row of docs/CDL_group_4_verification_plan, using the plan's
// test names, plus one d_mode test that the top-level "Own-transmission
// loopback" row relies on.
//
// Host model: drives dp_in / dm_in with real 12 Mb/s bit timing (83.33 ns),
// independent of the clock, NRZI encoded, LSB first. It can stretch or
// shrink the bit period, add random edge jitter, and build any packet bit by
// bit, including broken ones.
//
// Monitor: on every falling clock edge it counts RX_Data_Ready, RX_Error,
// Flush and Store_RX_Packet_Data pulses, checks each is one clock wide,
// checks RX_Transfer_Active against the windows where the host is sending an
// addressed packet, checks RX_Packet only changes with RX_Data_Ready, checks
// every output is 0 during reset, and keeps a model of the data buffer.
//
// The TB never looks inside the DUT, so the same file runs on the
// synthesized netlist (syn_sim). Each test prints PASS or FAIL and the run
// ends with a summary line.
// ============================================================================

module tb_usb_rx ();

    localparam CLK_PERIOD = 10ns;
    localparam real BIT_NS = 1000.0 / 12.0;   // 83.33 ns per bit at 12 Mb/s
    localparam int  GAP    = 6;               // default idle bit times after each EOP

    // must match the DUT parameter defaults in usb_rx.sv
    localparam logic [6:0]  DEV_ADDR    = 7'h2D;
    localparam logic [3:0]  DEV_ENDP    = 4'd0;
    localparam logic [4:0]  DUMMY_CRC5  = 5'b10101;
    localparam logic [15:0] DUMMY_CRC16 = 16'hBEEF;

    // USB PIDs
    localparam logic [3:0] PID_OUT   = 4'b0001;
    localparam logic [3:0] PID_IN    = 4'b1001;
    localparam logic [3:0] PID_SOF   = 4'b0101;
    localparam logic [3:0] PID_SETUP = 4'b1101;
    localparam logic [3:0] PID_DATA0 = 4'b0011;
    localparam logic [3:0] PID_DATA1 = 4'b1011;
    localparam logic [3:0] PID_ACK   = 4'b0010;
    localparam logic [3:0] PID_NAK   = 4'b1010;
    localparam logic [3:0] PID_STALL = 4'b1110;

    // line symbols {dp, dm}
    localparam logic [1:0] J   = 2'b10;
    localparam logic [1:0] K   = 2'b01;
    localparam logic [1:0] SE0 = 2'b00;
    localparam logic [1:0] SE1 = 2'b11;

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
    logic       dp_in, dm_in, d_mode;
    logic [3:0] RX_Packet;
    logic       RX_Data_Ready;
    logic       RX_Transfer_Active;
    logic       RX_Error;
    logic       Flush;
    logic       Store_RX_Packet_Data;
    logic [7:0] RX_Packet_Data;

    // no parameter overrides: the synthesized netlist has none (syn_sim uses the same TB)
    usb_rx DUT (
        .clk(clk),
        .n_rst(n_rst),
        .dp_in(dp_in),
        .dm_in(dm_in),
        .d_mode(d_mode),
        .rx_packet(RX_Packet),
        .rx_data_ready(RX_Data_Ready),
        .rx_transfer_active(RX_Transfer_Active),
        .rx_error(RX_Error),
        .flush(Flush),
        .store_rx_packet_data(Store_RX_Packet_Data),
        .rx_packet_data(RX_Packet_Data)
    );

    // ========================================================================
    // Host model
    // ========================================================================
    logic [1:0] line_drv;                 // what the host drives on {D+, D-}
    assign dp_in = line_drv[1];
    assign dm_in = line_drv[0];

    real        bit_ns        = BIT_NS;   // current bit period
    real        jitter_ns     = 0.0;      // max random offset per edge (0 = none)
    realtime    t_next        = 0;        // start time of the next symbol
    logic [1:0] host_line     = J;        // current NRZI level
    realtime    t_eop_j       = 0;        // when the last EOP's J started
    realtime    sync_gap      = 0;        // last EOP J edge to the next SYNC's first K
    bit         active_window = 1'b0;     // 1 while an addressed packet is on the line
    int         win_id        = 0;

    // one bit time of one line symbol. Bit edges stay on a fixed grid
    // (no drift); the grid restarts if the host was idle.
    // dp/dm are async to clk. An edge landing exactly on a rising clock edge
    // trips the hold check on the input synchronizer in the netlist sim, so
    // move it 0.5 ns past the clock edge. The bit grid itself does not move.
    function automatic realtime off_clock_edge(input realtime t);
        real ph;
        ph = t - 10.0 * $floor(t / 10.0);          // rising edges at 5 ns mod 10
        if (ph > 4.5 && ph < 5.5) return t + (5.5 - ph);
        return t;
    endfunction

    task automatic host_sym(input logic [1:0] sym);
        realtime     t_edge;
        int unsigned r;                   // QuestaSim 2021.4: never cast $urandom_range() directly
        if (t_next < $realtime) t_next = $realtime;
        t_edge = t_next;
        if (jitter_ns > 0.0) begin
            r      = $urandom_range(2000);
            t_edge = t_edge + (real'(r) / 1000.0 - 1.0) * jitter_ns;
        end
        t_edge = off_clock_edge(t_edge);
        if (t_edge > $realtime) #(t_edge - $realtime);
        line_drv = sym;
        t_next   = t_next + bit_ns;
    endtask

    // NRZI: a 0 toggles the line, a 1 holds it
    task automatic host_bit(input logic b);
        if (!b) host_line = (host_line == J) ? K : J;
        host_sym(host_line);
    endtask

    task automatic host_byte(input logic [7:0] b);       // LSB first
        for (int i = 0; i < 8; i++) host_bit(b[i]);
    endtask

    task automatic host_sync(input logic [7:0] sync_byte);
        host_line = J;
        for (int i = 0; i < 8; i++) begin
            host_bit(sync_byte[i]);
            if (i == 0) sync_gap = $realtime - t_eop_j;
        end
    endtask

    task automatic host_eop(input int n_se0, input logic [1:0] end_sym);
        for (int i = 0; i < n_se0; i++) host_sym(SE0);
        host_sym(end_sym);
        t_eop_j   = $realtime;
        host_line = J;
    endtask

    task automatic host_idle(input int nbits);
        host_line = J;
        for (int i = 0; i < nbits; i++) host_sym(J);
    endtask

    // RX_Transfer_Active may only be high inside a window: from the start
    // of an addressed packet to 2 bit times after its EOP's J
    task automatic window_open(input bit addressed);
        win_id++;
        active_window = addressed;
    endtask

    task automatic window_close_later();
        fork
            begin
                automatic int id = win_id;
                #(2.0 * BIT_NS);
                if (win_id == id) active_window = 1'b0;
            end
        join_none
    endtask

    // any packet: SYNC, bytes, optional extra bits, EOP, idle gap
    task automatic send_raw(input byteq_t     bytes,
                            input bit         addressed  = 1'b0,
                            input int         gap        = GAP,
                            input logic [7:0] sync_byte  = 8'h80,
                            input int         extra_bits = 0,
                            input int         n_se0      = 2,
                            input logic [1:0] eop_end    = J,
                            input int         se1_before = -1,     // insert one SE1 bit before this byte
                            input bit         no_eop     = 1'b0);  // stop after the bytes, line left as is
        window_open(addressed);
        host_sync(sync_byte);
        foreach (bytes[i]) begin
            if (i == se1_before) host_sym(SE1);
            host_byte(bytes[i]);
        end
        for (int i = 0; i < extra_bits; i++) host_bit(i[0]);
        if (no_eop) return;
        host_eop(n_se0, eop_end);
        window_close_later();
        host_idle(gap);
    endtask

    function automatic byteq_t token_bytes(input logic [3:0] pid, input logic [6:0] addr,
                                           input logic [3:0] endp, input logic [4:0] crc5);
        byteq_t      q;
        logic [15:0] f;
        q.delete();
        f = {crc5, endp, addr};                          // ADDR, ENDP, CRC5, sent LSB first
        q.push_back({~pid, pid});
        q.push_back(f[7:0]);
        q.push_back(f[15:8]);
        return q;
    endfunction

    function automatic byteq_t data_bytes(input logic [3:0] pid, input byteq_t payload,
                                          input logic [15:0] crc16);
        byteq_t q;
        q.delete();
        q.push_back({~pid, pid});
        foreach (payload[i]) q.push_back(payload[i]);
        q.push_back(crc16[7:0]);                         // CRC16 LSB first
        q.push_back(crc16[15:8]);
        return q;
    endfunction

    task automatic send_token(input logic [3:0] pid,
                              input logic [6:0] addr = DEV_ADDR,
                              input logic [3:0] endp = DEV_ENDP,
                              input logic [4:0] crc5 = DUMMY_CRC5,
                              input int         gap  = GAP);
        send_raw(.bytes(token_bytes(pid, addr, endp, crc5)),
                 .addressed((addr == DEV_ADDR) && (endp == DEV_ENDP) && !d_mode),
                 .gap(gap));
    endtask

    task automatic send_data(input logic [3:0]  pid,
                             input byteq_t      payload,
                             input bit          addressed,
                             input logic [15:0] crc16 = DUMMY_CRC16,
                             input int          gap   = GAP);
        send_raw(.bytes(data_bytes(pid, payload, crc16)), .addressed(addressed), .gap(gap));
    endtask

    task automatic send_hs(input logic [3:0] pid, input bit addressed, input int gap = GAP);
        byteq_t q;
        q.delete();
        q.push_back({~pid, pid});
        send_raw(.bytes(q), .addressed(addressed), .gap(gap));
    endtask

    // let the line sit idle so the RX finishes the last packet
    task automatic settle();
        host_idle(2);
        repeat (5) @(posedge clk);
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
        int unsigned r;                   // QuestaSim 2021.4: never cast $urandom_range() directly
        /* verilator lint_on UNUSEDSIGNAL */
        q.delete();
        for (int i = 0; i < n; i++) begin
            r = $urandom_range(255);
            q.push_back(8'(r));
        end
        return q;
    endfunction

    // ========================================================================
    // Monitor
    // ========================================================================
    int         n_ready, n_error, n_flush, n_store, n_flush_err;
    int         n_active_rise, n_active_cyc, n_active_out;
    int         n_width_err, n_pkt_err, n_reset_err;
    logic [3:0] ready_pids[$];            // RX_Packet at every RX_Data_Ready pulse
    logic [7:0] stored[$];                // every byte stored (flush does not clear it)
    logic [7:0] buffer[$];                // data buffer model: Flush and reset clear it
    realtime    t_store_q[$], t_flush_q[$];
    realtime    t_ready;
    logic       prev_ready, prev_error, prev_flush, prev_store, prev_active, rst_low_prev;
    logic [3:0] prev_packet;

    initial begin
        n_ready = 0; n_error = 0; n_flush = 0; n_store = 0; n_flush_err = 0;
        n_active_rise = 0; n_active_cyc = 0; n_active_out = 0;
        n_width_err = 0; n_pkt_err = 0; n_reset_err = 0;
        t_ready = 0;
        prev_ready = 0; prev_error = 0; prev_flush = 0; prev_store = 0; prev_active = 0;
        rst_low_prev = 0; prev_packet = 4'd0;
    end

    // TB bookkeeping, not hardware: blocking assignments on purpose
    /* verilator lint_off BLKSEQ */
    /* verilator lint_off SYNCASYNCNET */
    always @(negedge clk) begin : monitor
        if (!n_rst) begin
            // async reset: everything must be 0 (skip the clock reset fell on)
            if (rst_low_prev && ((RX_Packet != 4'd0) || RX_Data_Ready || RX_Transfer_Active ||
                                 RX_Error || Flush || Store_RX_Packet_Data))
                n_reset_err++;
            rst_low_prev = 1'b1;
            buffer.delete();
            prev_ready = 0; prev_error = 0; prev_flush = 0; prev_store = 0; prev_active = 0;
            prev_packet = 4'd0;
        end else begin
            rst_low_prev = 1'b0;
            if (RX_Data_Ready) begin
                n_ready++;
                ready_pids.push_back(RX_Packet);
                t_ready = $realtime;
                if (prev_ready) n_width_err++;
            end
            if (RX_Error) begin
                n_error++;
                if (prev_error) n_width_err++;
            end
            if (Flush) begin
                n_flush++;
                t_flush_q.push_back($realtime);
                buffer.delete();
                if (RX_Error) n_flush_err++;
                if (prev_flush) n_width_err++;
            end
            if (Store_RX_Packet_Data) begin
                n_store++;
                stored.push_back(RX_Packet_Data);
                t_store_q.push_back($realtime);
                buffer.push_back(RX_Packet_Data);
                if (prev_store) n_width_err++;
            end
            if (RX_Transfer_Active) begin
                n_active_cyc++;
                if (!prev_active)   n_active_rise++;
                if (!active_window) n_active_out++;
            end
            if ((RX_Packet != prev_packet) && !RX_Data_Ready) n_pkt_err++;

            prev_ready  = RX_Data_Ready;
            prev_error  = RX_Error;
            prev_flush  = Flush;
            prev_store  = Store_RX_Packet_Data;
            prev_active = RX_Transfer_Active;
            prev_packet = RX_Packet;
        end
    end
    /* verilator lint_on SYNCASYNCNET */
    /* verilator lint_on BLKSEQ */

    // ========================================================================
    // Checking
    // ========================================================================
    int test_num = 0, tests_passed = 0, n_checks = 0, n_fails = 0, fails_at_start = 0;
    int v_width, v_pkt, v_out, v_rst;     // monitor violation counts at test start
    int b_ready, b_error, b_flush, b_store, b_flush_err, b_rise, b_cyc, b_pids;

    task automatic check(input bit ok, input string what);
        n_checks++;
        if (!ok) begin
            n_fails++;
            $display("  FAIL [%s] %s (t = %0t)", testname, what, $time);
        end
    endtask

    // snapshot the monitor; d_*() give the counts since the snapshot
    task automatic mark();
        b_ready     = n_ready;
        b_error     = n_error;
        b_flush     = n_flush;
        b_store     = n_store;
        b_flush_err = n_flush_err;
        b_rise      = n_active_rise;
        b_cyc       = n_active_cyc;
        b_pids      = ready_pids.size();
    endtask

    function automatic int d_ready();     return n_ready       - b_ready;     endfunction
    function automatic int d_error();     return n_error       - b_error;     endfunction
    function automatic int d_flush();     return n_flush       - b_flush;     endfunction
    function automatic int d_store();     return n_store       - b_store;     endfunction
    function automatic int d_flush_err(); return n_flush_err   - b_flush_err; endfunction
    function automatic int d_rise();      return n_active_rise - b_rise;      endfunction
    function automatic int d_cyc();       return n_active_cyc  - b_cyc;       endfunction

    // nothing at all since mark()
    function automatic bit quiet();
        return (d_ready() == 0) && (d_error() == 0) && (d_flush() == 0) &&
               (d_store() == 0) && (d_cyc() == 0);
    endfunction

    // the PIDs reported since mark(), in order: pids_are(2, PID_OUT, PID_DATA0)
    function automatic bit pids_are(input int n, input logic [3:0] p0,
                                    input logic [3:0] p1 = 4'd0, input logic [3:0] p2 = 4'd0,
                                    input logic [3:0] p3 = 4'd0);
        logic [15:0] exp;
        exp = {p3, p2, p1, p0};
        if (ready_pids.size() - b_pids != n) return 1'b0;
        for (int i = 0; i < n; i++)
            if (ready_pids[b_pids + i] !== exp[4*i +: 4]) return 1'b0;
        return 1'b1;
    endfunction

    // bytes stored since mark() equal exp, in order
    function automatic bit stores_are(input byteq_t exp);
        if (stored.size() - b_store != exp.size()) return 1'b0;
        foreach (exp[i]) if (stored[b_store + i] !== exp[i]) return 1'b0;
        return 1'b1;
    endfunction

    function automatic bit buffer_is(input byteq_t exp);
        if (buffer.size() != exp.size()) return 1'b0;
        foreach (exp[i]) if (buffer[i] !== exp[i]) return 1'b0;
        return 1'b1;
    endfunction

    function automatic bit outputs_zero();
        return (RX_Packet == 4'd0) && !RX_Data_Ready && !RX_Transfer_Active &&
               !RX_Error && !Flush && !Store_RX_Packet_Data;
    endfunction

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
        bit_ns    = BIT_NS;
        jitter_ns = 0.0;
        d_mode    = 1'b0;
        host_idle(2);
        reset_dut;
        v_width = n_width_err;
        v_pkt   = n_pkt_err;
        v_out   = n_active_out;
        v_rst   = n_reset_err;
        mark();
    endtask

    task automatic end_test();
        // checked by the monitor on every clock of every test
        check(n_width_err  == v_width, "RX_Data_Ready, RX_Error, Flush and Store pulses are one clock wide");
        check(n_pkt_err    == v_pkt,   "RX_Packet changes only together with RX_Data_Ready");
        check(n_active_out == v_out,   "RX_Transfer_Active high only while an addressed packet is received");
        check(n_reset_err  == v_rst,   "all outputs 0 while n_rst is low");
        if (n_fails == fails_at_start) begin
            tests_passed++;
            $display("  PASS  %s", testname);
        end else
            $display("  FAIL  %s (%0d failed checks)", testname, n_fails - fails_at_start);
    endtask

    // ========================================================================
    // Tests
    // ========================================================================
    byteq_t p, p2;
    int     r0, e0, s0;

    initial begin
        n_rst    = 1;
        d_mode   = 0;
        line_drv = J;
        testname = "init";

        // ------------------------------------------------------------------
        begin_test("RX reset values");
        // 1) reset with the line idle
        @(negedge clk); n_rst = 0;
        repeat (4) @(negedge clk);
        check(outputs_zero(), "outputs 0 during reset with the line idle");
        n_rst = 1;
        // 2) reset in the middle of a DATA0 payload
        send_token(PID_OUT);
        settle();
        check(RX_Packet == PID_OUT, "OUT token received before the second reset");
        mark();
        p = rand_bytes(64);
        fork
            send_data(PID_DATA0, p, 1'b1);
            begin
                for (int i = 0; (i < 20000) && (n_store - b_store < 10); i++)
                    @(posedge clk);                       // 10 payload bytes in (200 us limit)
                @(negedge clk); n_rst = 0;
                repeat (4) @(negedge clk);
                check(outputs_zero(), "outputs 0 during reset in the middle of DATA0");
            end
        join                                              // host done: line back at J
        r0 = n_ready; e0 = n_error; s0 = n_store;
        @(negedge clk); n_rst = 1;
        repeat (100) @(posedge clk);
        check(outputs_zero(), "outputs still 0 after releasing reset");
        check((n_ready == r0) && (n_error == e0) && (n_store == s0), "interrupted DATA0 never reported");
        mark();
        send_token(PID_OUT);
        settle();
        check(pids_are(1, PID_OUT) && (RX_Packet == PID_OUT), "OUT token after reset received");
        check((d_error() == 0) && (d_flush() == 0) && (d_store() == 0), "no error, flush or store after reset");
        end_test();

        // ------------------------------------------------------------------
        begin_test("OUT token");
        send_token(PID_OUT);
        settle();
        check(pids_are(1, PID_OUT), "one RX_Data_Ready pulse with RX_Packet = OUT");
        check((t_ready > t_eop_j) && (t_ready - t_eop_j < 2.0 * BIT_NS), "RX_Data_Ready comes right after the EOP");
        check((d_error() == 0) && (d_flush() == 0) && (d_store() == 0), "RX_Error, Flush and Store stay 0");
        check(d_rise() == 1, "RX_Transfer_Active pulses once for the token");
        host_idle(100);
        check(RX_Packet == PID_OUT, "RX_Packet holds OUT while the line is idle");
        end_test();

        // ------------------------------------------------------------------
        begin_test("IN token");
        send_token(PID_IN);
        settle();
        check(pids_are(1, PID_IN) && (RX_Packet == PID_IN), "one RX_Data_Ready pulse with RX_Packet = IN");
        check((d_error() == 0) && (d_flush() == 0) && (d_store() == 0), "no error, flush or store");
        end_test();

        // ------------------------------------------------------------------
        begin_test("DATA0 8 bytes");
        p = count_bytes(8, 8'h01);
        send_token(PID_OUT);
        send_data(PID_DATA0, p, 1'b1);
        settle();
        check(d_flush() == 1, "one Flush pulse");
        check((d_flush() >= 1) && (d_store() >= 1) && (t_flush_q[b_flush] < t_store_q[b_store]),
              "Flush comes before the first byte is stored");
        check(stores_are(p), "8 Store pulses with 0x01..0x08 in order");
        check(buffer_is(p), "buffer holds the payload only (no CRC bytes)");
        check(pids_are(2, PID_OUT, PID_DATA0) && (RX_Packet == PID_DATA0), "RX_Data_Ready for OUT then DATA0");
        check(d_error() == 0, "no RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("DATA1 64 bytes");
        p = rand_bytes(64);
        send_token(PID_OUT);
        send_data(PID_DATA1, p, 1'b1);
        settle();
        check(stores_are(p), "64 Store pulses matching the payload in order");
        check(buffer_is(p), "buffer holds the 64 bytes, no CRC");
        check(pids_are(2, PID_OUT, PID_DATA1) && (RX_Packet == PID_DATA1), "RX_Data_Ready for OUT then DATA1");
        check(d_error() == 0, "no RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Payload sizes");
        for (int k = 0; k < 4; k++) begin
            automatic int n = (k == 0) ? 0 : (k == 1) ? 1 : (k == 2) ? 2 : 63;
            mark();
            p = rand_bytes(n);
            send_token(PID_OUT);
            send_data(PID_DATA0, p, 1'b1);
            settle();
            check(d_store() == n, $sformatf("%0d-byte payload: %0d Store pulses", n, d_store()));
            check(stores_are(p) && buffer_is(p), $sformatf("%0d-byte payload: bytes stored in order", n));
            check(pids_are(2, PID_OUT, PID_DATA0), $sformatf("%0d-byte payload: RX_Data_Ready with DATA0", n));
            check(d_error() == 0, $sformatf("%0d-byte payload: no RX_Error", n));
        end
        end_test();

        // ------------------------------------------------------------------
        begin_test("Bad data length");
        // 1 byte between PID and EOP
        send_token(PID_OUT);
        settle();
        mark();
        p.delete(); p.push_back({~PID_DATA0, PID_DATA0}); p.push_back(8'h5A);
        send_raw(.bytes(p), .addressed(1'b1));
        settle();
        check(d_error() == 1, "1-byte DATA0: one RX_Error pulse");
        check(d_flush_err() == 1, "1-byte DATA0: Flush with the error");
        check((d_ready() == 0) && (d_store() == 0), "1-byte DATA0: no RX_Data_Ready, no Store");
        // 65 payload bytes + CRC
        send_token(PID_OUT);
        settle();
        mark();
        send_data(PID_DATA0, rand_bytes(65), 1'b1);
        settle();
        check(d_error() == 1, "65-byte DATA0: one RX_Error pulse");
        check(d_flush_err() == 1 && (buffer.size() == 0), "65-byte DATA0: Flush with the error, buffer empty");
        check(d_ready() == 0, "65-byte DATA0: no RX_Data_Ready");
        check(d_store() <= 64, $sformatf("65-byte DATA0: %0d Store pulses (at most 64)", d_store()));
        end_test();

        // ------------------------------------------------------------------
        begin_test("ACK after IN");
        send_token(PID_IN);
        send_hs(PID_ACK, 1'b1);
        settle();
        check(pids_are(2, PID_IN, PID_ACK) && (RX_Packet == PID_ACK), "RX_Data_Ready for IN then ACK");
        check((d_store() == 0) && (d_flush() == 0) && (d_error() == 0), "no Store, Flush or RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Wrong address / endpoint");
        send_token(PID_IN);                               // gives RX_Packet a value to keep
        settle();
        mark();
        for (int k = 0; k < 3; k++) begin
            automatic logic [6:0] a = (k == 0) ? (DEV_ADDR ^ 7'h01) : (k == 1) ? 7'h00 : 7'h7F;
            send_token(PID_OUT, a, 4'd0);
            send_token(PID_IN,  a, 4'd0);
        end
        send_token(PID_OUT, DEV_ADDR, 4'd1);
        send_token(PID_IN,  DEV_ADDR, 4'd1);
        send_token(PID_OUT, DEV_ADDR, 4'hF);
        send_token(PID_IN,  DEV_ADDR, 4'hF);
        settle();
        check(quiet(), "no RX_Data_Ready, RX_Error, RX_Transfer_Active, Store or Flush");
        check(RX_Packet == PID_IN, "RX_Packet keeps its previous value");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Data after ignored token");
        send_token(PID_OUT);
        send_data(PID_DATA0, count_bytes(8, 8'h10), 1'b1);
        settle();
        check(pids_are(2, PID_OUT, PID_DATA0), "first OUT + DATA0 pair accepted");
        mark();
        send_token(PID_OUT, DEV_ADDR ^ 7'h01);
        send_data(PID_DATA0, count_bytes(8, 8'h20), 1'b0);
        send_token(PID_IN, DEV_ADDR ^ 7'h01);
        send_hs(PID_ACK, 1'b0);
        settle();
        check(quiet(), "both follow-up packets ignored, RX_Transfer_Active stays 0");
        // same with the right address but the wrong endpoint
        send_token(PID_OUT, DEV_ADDR, 4'd1);
        send_data(PID_DATA0, count_bytes(8, 8'h28), 1'b0);
        send_token(PID_IN, DEV_ADDR, 4'd1);
        send_hs(PID_ACK, 1'b0);
        settle();
        check(quiet(), "wrong endpoint: follow-up DATA0 and ACK ignored too");
        check(RX_Packet == PID_DATA0, "RX_Packet unchanged");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Out-of-order packets");
        // after reset, no token yet
        send_data(PID_DATA0, count_bytes(8, 8'h30), 1'b0);
        send_data(PID_DATA1, count_bytes(8, 8'h40), 1'b0);
        send_hs(PID_ACK, 1'b0);
        settle();
        check(quiet(), "DATA0, DATA1 and ACK with no token are ignored");
        // DATA0 after an IN token
        send_token(PID_IN);
        settle();
        mark();
        send_data(PID_DATA0, count_bytes(8, 8'h50), 1'b0);
        settle();
        check(quiet(), "DATA0 after an IN token is ignored");
        // ACK after an OUT token
        send_token(PID_OUT);
        settle();
        mark();
        send_hs(PID_ACK, 1'b0);
        settle();
        check(quiet(), "ACK after an OUT token is ignored");
        send_data(PID_DATA0, count_bytes(8, 8'h58), 1'b0);
        settle();
        check(quiet(), "DATA0 after that ignored ACK is ignored (it used up the OUT token)");
        // an out-of-order packet is ignored whole: the RX does not parse past its PID
        send_token(PID_OUT);
        settle();
        mark();
        p.delete(); p.push_back({~PID_ACK, PID_ACK}); p.push_back(8'h5A);
        send_raw(.bytes(p));
        settle();
        check(quiet(), "malformed ACK (extra byte) after an OUT token: ignored, no RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Bad SYNC");
        send_raw(.bytes(token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5)), .sync_byte(8'h88));
        settle();
        check(d_error() == 1, "one RX_Error pulse for the bad SYNC");
        check(d_ready() == 0, "no RX_Data_Ready for the bad packet");
        mark();
        send_token(PID_OUT);
        settle();
        check(pids_are(1, PID_OUT) && (d_error() == 0), "following OUT token received normally");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Bad PID");
        send_token(PID_IN);                               // gives RX_Packet a value to keep
        settle();
        // OUT token whose upper nibble is not the inverse
        mark();
        p = token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5);
        p[0] = 8'b0001_0001;
        send_raw(.bytes(p));
        settle();
        check((d_error() == 1) && (d_ready() == 0), "8'b0001_0001: one RX_Error, no RX_Data_Ready");
        // well-formed but unsupported PIDs
        for (int k = 0; k < 4; k++) begin
            automatic logic [3:0] u = (k == 0) ? PID_NAK : (k == 1) ? PID_STALL : (k == 2) ? PID_SETUP : PID_SOF;
            mark();
            if ((u == PID_NAK) || (u == PID_STALL)) begin
                p.delete(); p.push_back({~u, u});
            end else
                p = token_bytes(u, DEV_ADDR, DEV_ENDP, DUMMY_CRC5);
            send_raw(.bytes(p));
            settle();
            check((d_error() == 1) && (d_ready() == 0),
                  $sformatf("PID 4'b%4b: one RX_Error, no RX_Data_Ready", u));
        end
        check(RX_Packet == PID_IN, "RX_Packet unchanged by bad PIDs");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Bad CRC");
        // token CRC5 wrong, then a valid DATA0
        send_token(PID_OUT, DEV_ADDR, DEV_ENDP, ~DUMMY_CRC5);
        send_data(PID_DATA0, count_bytes(8, 8'h60), 1'b0);
        settle();
        check((d_error() == 1) && (d_ready() == 0), "bad CRC5: one RX_Error, no RX_Data_Ready");
        check((d_store() == 0) && (d_flush() == 0), "bad CRC5: the DATA0 after it is ignored");
        // data CRC16 wrong
        send_token(PID_OUT);
        settle();
        mark();
        send_data(PID_DATA0, count_bytes(8, 8'h70), 1'b1, 16'h1234);
        settle();
        check((d_error() == 1) && (d_ready() == 0), "bad CRC16: one RX_Error, no RX_Data_Ready");
        check((d_flush_err() == 1) && (buffer.size() == 0), "bad CRC16: Flush discards the stored bytes");
        mark();
        send_data(PID_DATA0, count_bytes(8, 8'h78), 1'b0);
        settle();
        check(quiet(), "bad CRC16: a DATA0 resent without a new OUT token is ignored");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Partial byte");
        send_token(PID_OUT);
        settle();
        mark();
        send_raw(.bytes(data_bytes(PID_DATA0, count_bytes(8, 8'h80), DUMMY_CRC16)),
                 .addressed(1'b1), .extra_bits(3));      // EOP 8n + 3 bits after the PID
        settle();
        check((d_error() == 1) && (d_ready() == 0), "one RX_Error, no RX_Data_Ready");
        check((d_flush_err() == 1) && (buffer.size() == 0), "Flush discards the stored bytes");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Bad EOP");
        for (int k = 0; k < 6; k++) begin
            string what;
            mark();
            case (k)
                0: begin what = "1 SE0 then J";
                    send_raw(.bytes(token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5)), .addressed(1'b1), .n_se0(1)); end
                1: begin what = "3 SE0 then J";
                    send_raw(.bytes(token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5)), .addressed(1'b1), .n_se0(3)); end
                2: begin what = "2 SE0 then K";
                    send_raw(.bytes(token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5)), .addressed(1'b1), .eop_end(K)); end
                3: begin what = "SE1 mid-packet";
                    send_raw(.bytes(token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5)), .addressed(1'b1), .se1_before(2)); end
                4: begin what = "extra byte after the CRC5";
                    p = token_bytes(PID_OUT, DEV_ADDR, DEV_ENDP, DUMMY_CRC5);
                    p.push_back(8'hA5);
                    send_raw(.bytes(p), .addressed(1'b1)); end
                default: begin what = "extra byte after an ACK";
                    send_token(PID_IN);
                    settle();
                    mark();
                    p.delete(); p.push_back({~PID_ACK, PID_ACK}); p.push_back(8'h5A);
                    send_raw(.bytes(p), .addressed(1'b1)); end
            endcase
            settle();
            check((d_error() == 1) && (d_ready() == 0), {what, ": one RX_Error, no RX_Data_Ready"});
            mark();
            send_token(PID_OUT);
            settle();
            check(pids_are(1, PID_OUT) && (d_error() == 0), {what, ": the next OUT token is received"});
        end
        end_test();

        // ------------------------------------------------------------------
        begin_test("Recovery after bad packet");
        send_token(PID_OUT);
        settle();
        mark();
        p = data_bytes(PID_DATA0, rand_bytes(64), DUMMY_CRC16);
        p[0] = 8'b0011_0011;                              // bad PID check bits
        send_raw(.bytes(p), .gap(1));                     // next SYNC 2 bit times after the EOP
        send_token(PID_OUT);
        settle();
        check(d_error() == 1, "exactly one RX_Error");
        check((d_store() == 0) && (d_flush() == 0), "no Store for the rest of the bad packet");
        check(pids_are(1, PID_OUT), "only the OUT token reported: received 2 bit times after the EOP");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Abandoned packet");
        send_token(PID_OUT);
        settle();
        mark();
        p = rand_bytes(10);
        p.push_front({~PID_DATA0, PID_DATA0});
        send_raw(.bytes(p), .addressed(1'b1), .no_eop(1'b1));   // PID + 10 bytes, no CRC, no EOP
        host_idle(1);                                     // line left at J
        begin
            realtime t_abandon;
            t_abandon = $realtime;
            for (int i = 0; (i < 20000) && (n_error == b_error); i++) @(posedge clk);
            win_id++; active_window = 1'b0;               // the RX has given up on the packet
            check(d_error() == 1, "one RX_Error");
            check((d_flush_err() == 1) && (buffer.size() == 0), "Flush discards the stored bytes");
            check(d_ready() == 0, "no RX_Data_Ready");
            mark();
            #(1100us - ($realtime - t_abandon));          // valid OUT token 1.1 ms after the abandon
            check(quiet(), "RX quiet while it waits for its drain timeout");
        end
        send_token(PID_OUT);
        settle();
        check(pids_are(1, PID_OUT) && (d_error() == 0), "OUT token after the timeout received normally");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Idle glitch");
        for (int k = 0; k < 3; k++) begin
            mark();
            host_idle(10);
            @(negedge clk);
            #(real'(3 * k));                              // three phases against the clock
            line_drv = K;                                 // K for one clock (10 ns)
            #10;
            line_drv = J;
            #2us;
            send_token(PID_OUT);
            settle();
            check(pids_are(1, PID_OUT), $sformatf("glitch %0d: no packet reported for it, OUT token received", k));
            check(d_error() <= 1, $sformatf("glitch %0d: at most one RX_Error", k));
        end
        end_test();

        // ------------------------------------------------------------------
        begin_test("Rate tolerance and jitter");
        for (int m = 0; m < 3; m++) begin
            for (int d = 0; d < 3; d++) begin
                string tag;
                bit_ns    = (m == 0) ? BIT_NS * 1.0025 : (m == 1) ? BIT_NS * 0.9975 : BIT_NS;
                jitter_ns = (m == 2) ? 10.0 : 0.0;
                p   = (d == 0) ? fill_bytes(64, 8'h00) : (d == 1) ? fill_bytes(64, 8'h55) : rand_bytes(64);
                tag = $sformatf("%s, %s", (m == 0) ? "bit 0.25 pct long" : (m == 1) ? "bit 0.25 pct short" : "+-1 clk jitter",
                                (d == 0) ? "0x00" : (d == 1) ? "0x55" : "random");
                mark();
                send_token(PID_OUT);
                send_data(PID_DATA0, p, 1'b1);
                settle();
                check(stores_are(p), {tag, ": all 64 bytes stored correctly"});
                check(pids_are(2, PID_OUT, PID_DATA0), {tag, ": RX_Data_Ready for OUT and DATA0"});
                check(d_error() == 0, {tag, ": no RX_Error"});
            end
        end
        bit_ns    = BIT_NS;
        jitter_ns = 0.0;
        end_test();

        // ------------------------------------------------------------------
        begin_test("Long run without edges");
        p = fill_bytes(64, 8'hFF);
        send_token(PID_OUT);
        send_data(PID_DATA0, p, 1'b1);
        settle();
        check(stores_are(p) && buffer_is(p), "all 64 bytes stored as 0xFF");
        check(pids_are(2, PID_OUT, PID_DATA0), "RX_Data_Ready for OUT and DATA0");
        check(d_error() == 0, "no RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Minimum gap");
        p  = count_bytes(8, 8'hA0);
        p2 = count_bytes(8, 8'hB0);
        send_token(PID_OUT, .gap(1));
        send_data(PID_DATA0, p, 1'b1, .gap(1));
        check((sync_gap > 2.0 * BIT_NS - 0.1) && (sync_gap < 2.0 * BIT_NS + 0.1), "stimulus: SYNC 2 bit times after the EOP");
        send_token(PID_OUT, .gap(1));
        check((sync_gap > 2.0 * BIT_NS - 0.1) && (sync_gap < 2.0 * BIT_NS + 0.1), "stimulus: SYNC 2 bit times after the EOP");
        send_data(PID_DATA1, p2, 1'b1);
        check((sync_gap > 2.0 * BIT_NS - 0.1) && (sync_gap < 2.0 * BIT_NS + 0.1), "stimulus: SYNC 2 bit times after the EOP");
        settle();
        check(pids_are(4, PID_OUT, PID_DATA0, PID_OUT, PID_DATA1), "4 RX_Data_Ready pulses: OUT, DATA0, OUT, DATA1");
        foreach (p2[i]) p.push_back(p2[i]);
        check(stores_are(p), "16 bytes stored in order");
        check(d_error() == 0, "no RX_Error");
        end_test();

        // ------------------------------------------------------------------
        begin_test("Transfer-active and pulse widths");
        p = count_bytes(8, 8'hC0);
        mark();
        send_token(PID_OUT);
        settle();
        check((d_rise() == 1) && (d_cyc() >= 12) && (d_cyc() <= 40),
              $sformatf("OUT token: one RX_Transfer_Active pulse at its EOP (%0d clocks)", d_cyc()));
        mark();
        send_data(PID_DATA0, p, 1'b1);
        settle();
        check((d_rise() == 1) && (d_cyc() >= 10 * 8 * 8),
              $sformatf("DATA0 8 bytes: one pulse covering the whole packet (%0d clocks)", d_cyc()));
        check(!RX_Transfer_Active, "low between packets");
        mark();
        send_token(PID_OUT, DEV_ADDR ^ 7'h01);
        send_data(PID_DATA0, p, 1'b0);
        send_token(PID_IN, 7'h00);
        settle();
        check(d_cyc() == 0, "wrong address: never high");
        mark();
        send_token(PID_OUT, DEV_ADDR, DEV_ENDP, ~DUMMY_CRC5);
        send_data(PID_DATA0, p, 1'b0);
        send_token(PID_OUT);
        send_data(PID_DATA0, p, 1'b1, 16'h1234);
        settle();
        check(d_rise() == 3, $sformatf("bad CRC: one pulse per addressed packet (%0d)", d_rise()));
        check(d_error() == 2, "bad CRC: one RX_Error per bad packet");
        check(n_width_err == v_width, "RX_Data_Ready and RX_Error one clock wide, Store one clock per byte");
        end_test();

        // ------------------------------------------------------------------
        begin_test("d_mode line ignore (for top-level loopback)");
        // endpoint driving: whatever is on the line is its own transmission
        @(negedge clk); d_mode = 1'b1;
        send_token(PID_OUT);
        send_data(PID_DATA0, count_bytes(8, 8'hD0), 1'b0);
        send_hs(PID_NAK, 1'b0);
        send_hs(PID_STALL, 1'b0);
        settle();
        check(quiet(), "nothing reported while d_mode = 1, not even unsupported PIDs");
        @(negedge clk); d_mode = 1'b0;
        // E2H: IN token, endpoint's own DATA0 (looped back), host ACK
        mark();
        send_token(PID_IN);
        @(negedge clk); d_mode = 1'b1;
        send_data(PID_DATA0, count_bytes(8, 8'hE0), 1'b0);
        @(negedge clk); d_mode = 1'b0;
        send_hs(PID_ACK, 1'b1);
        settle();
        check(pids_are(2, PID_IN, PID_ACK), "IN and the host's ACK reported, own DATA0 not");
        check((d_store() == 0) && (d_flush() == 0) && (d_error() == 0), "no Store, Flush or RX_Error");
        // host packets are still received normally
        mark();
        p = count_bytes(8, 8'hF0);
        send_token(PID_OUT);
        send_data(PID_DATA0, p, 1'b1);
        settle();
        check(pids_are(2, PID_OUT, PID_DATA0) && stores_are(p), "host OUT + DATA0 received after d_mode");
        end_test();

        // ------------------------------------------------------------------
        $display("");
        $display("==== tb_usb_rx: %0d of %0d tests passed, %0d checks, %0d failed ====",
                 tests_passed, test_num, n_checks, n_fails);
        if (n_fails == 0) $display("ALL TESTS PASSED");
        else              $error("%0d CHECKS FAILED", n_fails);
        $finish;
    end
endmodule

/* verilator coverage_on */
