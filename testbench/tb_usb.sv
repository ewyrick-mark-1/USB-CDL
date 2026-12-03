`timescale 1ns / 10ps
/* verilator coverage_off */

// tb_usb: top level testbench, Team 4 USB CDL
// SoC side: simple AHB master (one transfer at a time, waits on hready).
// Host side: drives the bus with NRZI at 12 Mb/s and decodes what the
// endpoint sends back. The bus is shared: while d_mode is high the endpoint's
// own dp_out/dm_out are fed back into dp_in/dm_in.

module tb_usb ();

    localparam CLK_PERIOD = 10ns;
    localparam real BIT_NS = 1000.0 / 12.0;

    localparam logic [6:0]  DEV_ADDR    = 7'h2D;
    localparam logic [3:0]  DEV_ENDP    = 4'd0;
    localparam logic [4:0]  DUMMY_CRC5  = 5'b10101;
    localparam logic [15:0] DUMMY_CRC16 = 16'hBEEF;

    localparam logic [3:0] PID_OUT   = 4'b0001;
    localparam logic [3:0] PID_IN    = 4'b1001;
    localparam logic [3:0] PID_DATA0 = 4'b0011;
    localparam logic [3:0] PID_DATA1 = 4'b1011;
    localparam logic [3:0] PID_ACK   = 4'b0010;
    localparam logic [3:0] PID_NAK   = 4'b1010;
    localparam logic [3:0] PID_STALL = 4'b1110;

    // 0xC commands
    localparam logic [7:0] CMD_DATA0 = 8'd1;
    localparam logic [7:0] CMD_DATA1 = 8'd2;
    localparam logic [7:0] CMD_ACK   = 8'd3;
    localparam logic [7:0] CMD_NAK   = 8'd4;
    localparam logic [7:0] CMD_STALL = 8'd5;

    // status register bits (0x4 read as a word)
    localparam int ST_DATA_AVAIL = 0;
    localparam int ST_IN         = 1;
    localparam int ST_OUT        = 2;
    localparam int ST_ACK        = 3;
    localparam int ST_DATA0      = 4;
    localparam int ST_DATA1      = 5;
    localparam int ST_TX_ACTIVE  = 9;

    localparam logic [1:0] J   = 2'b10;
    localparam logic [1:0] K   = 2'b01;
    localparam logic [1:0] SE0 = 2'b00;

    typedef logic [7:0] byteq_t[$];

    initial begin
        $dumpfile("waveform.vcd");
        $dumpvars;
    end

    logic clk, n_rst;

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
    logic        hsel;
    logic [3:0]  haddr;
    logic [1:0]  htrans;
    logic [1:0]  hsize;
    logic        hwrite;
    logic [31:0] hwdata;
    logic [31:0] hrdata;
    logic        hresp;
    logic        hready;
    logic        dp_in, dm_in;
    logic        dp_out, dm_out;
    logic        d_mode;

    usb DUT (
        .clk(clk), .n_rst(n_rst),
        .hsel(hsel), .haddr(haddr), .htrans(htrans), .hsize(hsize), .hwrite(hwrite),
        .hwdata(hwdata), .hrdata(hrdata), .hresp(hresp), .hready(hready),
        .dp_in(dp_in), .dm_in(dm_in), .dp_out(dp_out), .dm_out(dm_out), .d_mode(d_mode)
    );

    // shared bus
    logic [1:0] host_drv;
    wire  [1:0] bus = d_mode ? {dp_out, dm_out} : host_drv;
    assign dp_in = bus[1];
    assign dm_in = bus[0];

    // ------------------------------------------------------------------------
    // AHB master
    // ------------------------------------------------------------------------
    task automatic ahb_xfer(input bit write, input logic [3:0] addr, input logic [1:0] size,
                            input logic [31:0] wdata, output logic [31:0] rdata, output bit err);
        @(negedge clk);
        while (!hready) @(negedge clk);
        hsel = 1'b1; htrans = 2'b10; haddr = addr; hsize = size; hwrite = write;
        @(negedge clk);                                   // address phase done
        hsel = 1'b0; htrans = 2'b00; hwrite = 1'b0;
        hwdata = wdata;
        err = 1'b0;
        while (!hready) begin                             // data phase (stalls, 1st error cycle)
            if (hresp) err = 1'b1;
            @(negedge clk);
        end
        if (hresp) err = 1'b1;
        rdata = hrdata;
        @(posedge clk);
    endtask

    task automatic ahb_write(input logic [3:0] addr, input logic [1:0] size, input logic [31:0] data);
        logic [31:0] unused;
        bit err;
        ahb_xfer(1'b1, addr, size, data, unused, err);
        check(!err, $sformatf("write to %h accepted", addr));
    endtask

    task automatic ahb_read(input logic [3:0] addr, input logic [1:0] size, output logic [31:0] data);
        bit err;
        ahb_xfer(1'b0, addr, size, 32'h0, data, err);
        check(!err, $sformatf("read from %h accepted", addr));
    endtask

    function automatic logic [31:0] lane_data(input logic [3:0] addr, input logic [7:0] b);
        return {24'h0, b} << (8 * addr[1:0]);
    endfunction

    task automatic write_cmd(input logic [7:0] cmd);
        ahb_write(4'hC, 2'd0, lane_data(4'hC, cmd));
    endtask

    task automatic read_status(output logic [31:0] st);
        ahb_read(4'h4, 2'd2, st);
    endtask

    task automatic read_err(output logic [15:0] e);           // 0x6, halfword
        logic [31:0] w;
        ahb_read(4'h6, 2'd1, w);
        e = w[31:16];
    endtask

    task automatic read_occ(output int n);                     // 0x8, byte
        logic [31:0] w;
        ahb_read(4'h8, 2'd0, w);
        n = int'(w[6:0]);
    endtask

    task automatic read_txctrl(output logic [7:0] v);          // 0xC, byte
        logic [31:0] w;
        ahb_read(4'hC, 2'd0, w);
        v = w[7:0];
    endtask

    task automatic write_buffer(input byteq_t bytes);          // word writes, little endian
        logic [31:0] w;
        for (int i = 0; i < bytes.size(); i += 4) begin
            w = {bytes[i + 3], bytes[i + 2], bytes[i + 1], bytes[i]};
            ahb_write(4'h0, 2'd2, w);
        end
    endtask

    task automatic read_buffer(input int n, output byteq_t bytes);
        logic [31:0] w;
        bytes.delete();
        for (int i = 0; i < n; i += 4) begin
            ahb_read(4'h0, 2'd2, w);
            for (int k = 0; k < 4; k++) bytes.push_back(w[8 * k +: 8]);
        end
    endtask

    task automatic poll_status(input int bit_n, output bit ok);
        logic [31:0] st;
        ok = 1'b0;
        for (int i = 0; i < 2000; i++) begin
            read_status(st);
            if (st[bit_n]) begin ok = 1'b1; return; end
        end
    endtask

    task automatic poll_occ(input int n, output bit ok);
        int occ;
        ok = 1'b0;
        for (int i = 0; i < 2000; i++) begin
            read_occ(occ);
            if (occ == n) begin ok = 1'b1; return; end
        end
    endtask

    // ------------------------------------------------------------------------
    // Host: send
    // ------------------------------------------------------------------------
    realtime    t_next    = 0;
    logic [1:0] host_line = J;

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
        if (t_next < $realtime) t_next = $realtime;
        if (off_clock_edge(t_next) > $realtime) #(off_clock_edge(t_next) - $realtime);
        host_drv = sym;
        t_next   = t_next + BIT_NS;
    endtask

    task automatic host_bit(input logic b);
        if (!b) host_line = (host_line == J) ? K : J;
        host_sym(host_line);
    endtask

    task automatic host_byte(input logic [7:0] b);
        for (int i = 0; i < 8; i++) host_bit(b[i]);
    endtask

    task automatic host_idle(input int nbits);
        host_line = J;
        for (int i = 0; i < nbits; i++) host_sym(J);
    endtask

    // SYNC, bytes, extra bits, EOP (n_se0 SE0 bits then J), idle
    task automatic send_raw(input byteq_t bytes, input int extra_bits = 0, input int n_se0 = 2);
        host_line = J;
        host_byte(8'h80);
        foreach (bytes[i]) host_byte(bytes[i]);
        for (int i = 0; i < extra_bits; i++) host_bit(i[0]);
        for (int i = 0; i < n_se0; i++) host_sym(SE0);
        host_sym(J);
        host_idle(6);
    endtask

    task automatic send_token(input logic [3:0] pid, input logic [6:0] addr = DEV_ADDR);
        byteq_t      q;
        logic [15:0] f;
        f = {DUMMY_CRC5, DEV_ENDP, addr};
        q.delete();
        q.push_back({~pid, pid});
        q.push_back(f[7:0]);
        q.push_back(f[15:8]);
        send_raw(q);
    endtask

    task automatic send_data(input logic [3:0] pid, input byteq_t payload,
                             input logic [15:0] crc16 = DUMMY_CRC16);
        byteq_t q;
        q.delete();
        q.push_back({~pid, pid});
        foreach (payload[i]) q.push_back(payload[i]);
        q.push_back(crc16[7:0]);
        q.push_back(crc16[15:8]);
        send_raw(q);
    endtask

    task automatic send_hs(input logic [7:0] pid_byte);       // full byte so it can be broken
        byteq_t q;
        q.delete();
        q.push_back(pid_byte);
        send_raw(q);
    endtask

    // ------------------------------------------------------------------------
    // Host: receive (decodes what the endpoint puts on the bus)
    // ------------------------------------------------------------------------
    typedef struct {
        bit         seen;
        bit         sync_ok;
        bit         eop_ok;          // SE0, SE0, J
        logic [7:0] bytes[$];        // PID and the rest
    } pkt_t;

    pkt_t rx_pkt;
    bit   rx_done;

    task automatic host_receive(input realtime timeout = 20us);
        realtime    t0, t_edge;
        logic [1:0] prev;
        logic       bits[$];
        logic [7:0] b;
        int         n_se0;

        rx_pkt.seen = 0; rx_pkt.sync_ok = 0; rx_pkt.eop_ok = 0;
        rx_pkt.bytes.delete();
        t0 = $realtime;
        while (bus == J) begin
            @(negedge clk);
            if ($realtime - t0 > timeout) begin rx_done = 1'b1; return; end
        end
        rx_pkt.seen = 1'b1;
        t_edge = $realtime - CLK_PERIOD / 2.0;
        #(t_edge + BIT_NS / 2.0 - $realtime);
        prev = J;
        bits.delete();
        while (bus != SE0 && bits.size() < 2000) begin
            bits.push_back(bus == prev);
            prev = bus;
            #(BIT_NS);
        end
        n_se0 = 0;
        while (bus == SE0 && n_se0 < 10) begin
            n_se0++;
            #(BIT_NS);
        end
        rx_pkt.eop_ok = (n_se0 == 2) && (bus == J);
        if (bits.size() >= 8) begin
            rx_pkt.sync_ok = 1'b1;
            for (int i = 0; i < 8; i++) if (bits[i] != (i == 7)) rx_pkt.sync_ok = 1'b0;
        end
        for (int i = 8; i + 7 < bits.size(); i += 8) begin
            for (int k = 0; k < 8; k++) b[k] = bits[i + k];
            rx_pkt.bytes.push_back(b);
        end
        rx_done = 1'b1;
    endtask

    task automatic start_receive();
        rx_done = 1'b0;
        fork host_receive(); join_none
    endtask

    task automatic wait_receive();
        wait (rx_done);
        repeat (20) @(negedge clk);                       // let d_mode drop
    endtask

    task automatic check_hs_received(input logic [3:0] pid);
        check(rx_pkt.seen, "host received a packet");
        check(rx_pkt.sync_ok && rx_pkt.eop_ok, "packet has a good SYNC and EOP");
        check((rx_pkt.bytes.size() == 1) && (rx_pkt.bytes[0] == {~pid, pid}),
              $sformatf("host received handshake %h", {~pid, pid}));
    endtask

    task automatic check_data_received(input logic [3:0] pid, input byteq_t payload);
        int bad;
        check(rx_pkt.seen, "host received a packet");
        check(rx_pkt.sync_ok && rx_pkt.eop_ok, "packet has a good SYNC and EOP");
        check(rx_pkt.bytes.size() == payload.size() + 3,
              $sformatf("PID + %0d bytes + CRC16 (got %0d bytes)", payload.size(), rx_pkt.bytes.size()));
        if (rx_pkt.bytes.size() == payload.size() + 3) begin
            check(rx_pkt.bytes[0] == {~pid, pid}, "data PID");
            bad = 0;
            foreach (payload[i]) if (rx_pkt.bytes[i + 1] !== payload[i]) bad++;
            check(bad == 0, $sformatf("payload in order (%0d bytes wrong)", bad));
            check({rx_pkt.bytes[payload.size() + 2], rx_pkt.bytes[payload.size() + 1]} == DUMMY_CRC16,
                  "CRC16");
        end
    endtask

    // ------------------------------------------------------------------------
    // Monitor: counts packets the endpoint sends (d_mode rising edges)
    // ------------------------------------------------------------------------
    int   n_dmode;
    logic prev_dmode;
    initial begin n_dmode = 0; prev_dmode = 0; end
    always @(negedge clk) begin
        if (n_rst && d_mode && !prev_dmode) n_dmode <= n_dmode + 1;
        prev_dmode <= d_mode;
    end

    // ------------------------------------------------------------------------
    // Checking
    // ------------------------------------------------------------------------
    int test_num = 0, tests_passed = 0, n_checks = 0, n_fails = 0, fails_at_start = 0;
    int b_dmode;

    task automatic check(input bit ok, input string what);
        n_checks++;
        if (!ok) begin
            n_fails++;
            $display("  FAIL [%s] %s (t = %0t)", testname, what, $time);
        end
    endtask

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
        hsel = 0; haddr = 0; htrans = 0; hsize = 0; hwrite = 0; hwdata = 0;
        host_idle(2);
        reset_dut;
        b_dmode = n_dmode;
    endtask

    task automatic end_test();
        if (n_fails == fails_at_start) begin
            tests_passed++;
            $display("  PASS  %s", testname);
        end else begin
            $display("  FAIL  %s (%0d failed checks)", testname, n_fails - fails_at_start);
        end
    endtask

    function automatic byteq_t count_bytes(input int n, input logic [7:0] first);
        byteq_t q;
        q.delete();
        for (int i = 0; i < n; i++) q.push_back(first + 8'(i));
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

    function automatic bit same(input byteq_t a, input byteq_t b);
        if (a.size() != b.size()) return 1'b0;
        foreach (a[i]) if (a[i] !== b[i]) return 1'b0;
        return 1'b1;
    endfunction

    // ------------------------------------------------------------------------
    // Tests
    // ------------------------------------------------------------------------
    logic [31:0] st;
    logic [15:0] er;
    logic [7:0]  tc;
    int          occ;
    bit          ok;
    byteq_t      payload, payload2, got;

    initial begin
        n_rst = 1;
        host_drv = J;
        rx_done = 1'b0;

        // --------------------------------------------------------------------
        begin_test("Register reset values");
        read_status(st);
        check(st == 32'h0, $sformatf("0x4/0x6 read 0 (got %h)", st));
        read_occ(occ);
        check(occ == 0, "0x8 reads 0");
        read_txctrl(tc);
        check(tc == 8'h0, "0xC reads 0");
        check(!d_mode && (bus == J), "endpoint not driving, bus idle J");
        end_test();

        // --------------------------------------------------------------------
        begin_test("H2E data readback");
        payload = count_bytes(64, 8'h00);
        send_token(PID_OUT);
        read_status(st);
        check(st[ST_OUT] && !st[ST_DATA_AVAIL], "status: OUT token, no data yet");
        send_data(PID_DATA0, payload);
        poll_status(ST_DATA_AVAIL, ok);
        check(ok, "data available bit sets");
        read_status(st);
        check(st[ST_DATA0] && !st[ST_OUT], "status: DATA0 received");
        start_receive();
        write_cmd(CMD_ACK);
        wait_receive();
        check_hs_received(PID_ACK);
        read_occ(occ);
        check(occ == 64, $sformatf("0x8 reads 64 (got %0d)", occ));
        read_buffer(64, got);
        check(same(got, payload), "SoC reads the 64 bytes in order");
        read_status(st);
        check(!st[ST_DATA_AVAIL], "data available clears after the last read");
        read_occ(occ);
        check(occ == 0, "0x8 reads 0 after the last read");
        read_err(er);
        check(er == 16'h0, "no RX or TX error (own ACK not received as a packet)");
        end_test();

        // --------------------------------------------------------------------
        begin_test("H2E NAK and retry");
        send_token(PID_OUT);
        send_data(PID_DATA0, count_bytes(8, 8'hA0));
        poll_status(ST_DATA_AVAIL, ok);
        check(ok, "first data arrives");
        start_receive();
        write_cmd(CMD_NAK);
        wait_receive();
        check_hs_received(PID_NAK);
        payload = rand_bytes(16);
        send_token(PID_OUT);
        send_data(PID_DATA0, payload);
        poll_occ(16, ok);
        check(ok, "0x8 reads 16: old data flushed, not appended");
        start_receive();
        write_cmd(CMD_ACK);
        wait_receive();
        check_hs_received(PID_ACK);
        read_buffer(16, got);
        check(same(got, payload), "SoC reads the retry's 16 bytes");
        end_test();

        // --------------------------------------------------------------------
        begin_test("H2E malformed data");
        // 65 payload bytes
        send_token(PID_OUT);
        send_data(PID_DATA0, rand_bytes(65));
        repeat (20) @(negedge clk);
        read_err(er);
        check(er[0], "65 bytes: RX error bit set");
        read_occ(occ);
        check(occ == 0, "65 bytes: buffer flushed");
        // bad CRC16
        send_token(PID_OUT);
        send_data(PID_DATA0, rand_bytes(8), 16'h1234);
        repeat (20) @(negedge clk);
        read_err(er);
        check(er[0], "bad CRC16: RX error bit set");
        read_occ(occ);
        check(occ == 0, "bad CRC16: buffer flushed");
        // bad PID check bits
        send_token(PID_OUT);
        payload = count_bytes(8, 8'h10);
        payload.push_front(8'h03);                        // DATA0 with upper nibble not inverted
        payload.push_back(DUMMY_CRC16[7:0]);
        payload.push_back(DUMMY_CRC16[15:8]);
        send_raw(payload);
        repeat (20) @(negedge clk);
        read_err(er);
        check(er[0], "bad PID: RX error bit set");
        // EOP in the middle of a byte
        send_token(PID_OUT);
        payload = count_bytes(8, 8'h20);
        payload.push_front({~PID_DATA0, PID_DATA0});
        payload.push_back(DUMMY_CRC16[7:0]);
        payload.push_back(DUMMY_CRC16[15:8]);
        send_raw(payload, 3);
        repeat (20) @(negedge clk);
        read_err(er);
        check(er[0], "partial byte: RX error bit set");
        read_status(st);
        check(!st[ST_DATA_AVAIL], "data available never set");
        read_occ(occ);
        check(occ == 0, "buffer empty");
        check(n_dmode == b_dmode, "endpoint sent nothing");
        end_test();

        // --------------------------------------------------------------------
        begin_test("H2E unsolicited data");
        payload = count_bytes(4, 8'hC0);
        write_buffer(payload);
        send_data(PID_DATA0, count_bytes(8, 8'h55));     // no token before it
        send_token(PID_IN);
        send_data(PID_DATA0, count_bytes(8, 8'h66));     // data after IN is out of order
        repeat (20) @(negedge clk);
        read_status(st);
        check(st[5:0] == 6'b000010, $sformatf("only the IN bit is set (status %h)", st[5:0]));
        read_err(er);
        check(er == 16'h0, "no error");
        read_occ(occ);
        check(occ == 4, "occupancy still 4");
        read_buffer(4, got);
        check(same(got, payload), "SoC reads back its own 4 bytes");
        end_test();

        // --------------------------------------------------------------------
        begin_test("E2H happy path");
        payload = rand_bytes(64);
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        check(ok, "status: IN token");
        read_occ(occ);
        check(occ == 0, "buffer empty before loading");
        write_buffer(payload);
        read_occ(occ);
        check(occ == 64, "64 bytes loaded");
        start_receive();
        write_cmd(CMD_DATA0);
        read_status(st);
        check(st[ST_TX_ACTIVE], "TX active bit high while sending");
        wait_receive();
        check_data_received(PID_DATA0, payload);
        read_status(st);
        check(!st[ST_TX_ACTIVE], "TX active bit clears");
        read_txctrl(tc);
        check(tc == 8'h0, "0xC reads 0 after the packet");
        host_idle(2);
        send_hs({~PID_ACK, PID_ACK});
        poll_status(ST_ACK, ok);
        check(ok, "status: ACK received");
        read_err(er);
        check(er == 16'h0, "no error");
        // DATA1 with 8 bytes
        payload = count_bytes(8, 8'h80);
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        write_buffer(payload);
        start_receive();
        write_cmd(CMD_DATA1);
        wait_receive();
        check_data_received(PID_DATA1, payload);
        host_idle(2);
        send_hs({~PID_ACK, PID_ACK});
        poll_status(ST_ACK, ok);
        check(ok, "status: ACK received after DATA1");
        read_err(er);
        check(er == 16'h0, "no error");
        end_test();

        // --------------------------------------------------------------------
        begin_test("E2H NAK / STALL");
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        check(ok, "status: IN token");
        start_receive();
        write_cmd(CMD_NAK);
        wait_receive();
        check_hs_received(PID_NAK);
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        start_receive();
        write_cmd(CMD_STALL);
        wait_receive();
        check_hs_received(PID_STALL);
        read_err(er);
        check(er == 16'h0, "no error");
        end_test();

        // --------------------------------------------------------------------
        begin_test("E2H wrong address");
        send_token(PID_IN, DEV_ADDR ^ 7'h01);
        send_hs({~PID_ACK, PID_ACK});
        repeat (20) @(negedge clk);
        read_status(st);
        check(st == 32'h0, $sformatf("no status bits set (%h)", st));
        check(n_dmode == b_dmode, "d_mode stays 0");
        end_test();

        // --------------------------------------------------------------------
        begin_test("E2H corrupted ACK");
        payload = count_bytes(8, 8'h11);
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        write_buffer(payload);
        start_receive();
        write_cmd(CMD_DATA0);
        wait_receive();
        check_data_received(PID_DATA0, payload);
        host_idle(2);
        send_hs(8'h22);                                   // ACK with bad check bits
        repeat (20) @(negedge clk);
        read_err(er);
        check(er[0], "RX error bit set");
        read_status(st);
        check(!st[ST_ACK], "ACK bit not set");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Own-transmission loopback");
        // the bus model always feeds the endpoint's output back in; run one of
        // each and check the endpoint never receives its own packets
        send_token(PID_IN);
        poll_status(ST_IN, ok);
        write_buffer(count_bytes(8, 8'h01));
        start_receive();
        write_cmd(CMD_DATA0);
        wait_receive();
        start_receive();
        write_cmd(CMD_NAK);
        wait_receive();
        read_status(st);
        check(st[5:0] == 6'b000010, $sformatf("status still shows only the IN token (%h)", st[5:0]));
        read_err(er);
        check(er == 16'h0, "no RX error");
        read_occ(occ);
        check(occ == 0, "no bytes added to the buffer");
        check(n_dmode - b_dmode == 2, "endpoint sent exactly two packets");
        end_test();

        // --------------------------------------------------------------------
        $display("");
        $display("==== tb_usb: %0d of %0d tests passed, %0d checks, %0d failed ====",
                 tests_passed, test_num, n_checks, n_fails);
        if (n_fails == 0) $display("ALL TESTS PASSED");
        else              $error("%0d CHECKS FAILED", n_fails);
        $finish;
    end

    initial begin
        #(10ms);
        $error("TIMEOUT");
        $finish;
    end

endmodule

/* verilator coverage_on */
