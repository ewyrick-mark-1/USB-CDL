`timescale 1ns / 10ps
/* verilator coverage_off */

// tb_usb_data_buffer - data buffer testbench, one test per Data Buffer row of
// the verification plan plus the RX path, read timing, store+get in the same
// clock, clear priority and pointer wrap.
// A queue model is updated every rising edge and compared every falling edge.

module tb_usb_data_buffer ();

    localparam CLK_PERIOD = 10ns;
    localparam int BUFFER_SIZE = 64;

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
    logic       clear, store_tx_data, get_rx_data;
    logic [7:0] tx_data, rx_data;
    logic [6:0] buffer_occupancy;
    logic       flush, store_rx_packet_data;
    logic [7:0] rx_packet_data;
    logic       get_tx_packet_data;
    logic [7:0] tx_packet_data;

    usb_data_buffer DUT (
        .clk(clk),
        .n_rst(n_rst),
        .clear(clear),
        .store_tx_data(store_tx_data),
        .tx_data(tx_data),
        .get_rx_data(get_rx_data),
        .rx_data(rx_data),
        .buffer_occupancy(buffer_occupancy),
        .flush(flush),
        .store_rx_packet_data(store_rx_packet_data),
        .rx_packet_data(rx_packet_data),
        .get_tx_packet_data(get_tx_packet_data),
        .tx_packet_data(tx_packet_data)
    );

    // ========================================================================
    // Scoreboard
    // ========================================================================
    logic [7:0] model[$];
    int         size_before;
    int         n_mismatch;
    initial n_mismatch = 0;

    /* verilator lint_off BLKSEQ */
    /* verilator lint_off SYNCASYNCNET */
    always @(posedge clk, negedge n_rst) begin : model_update
        if (!n_rst) begin
            model.delete();
        end else if (clear || flush) begin
            model.delete();
        end else begin
            // a store needs room and a get needs data, both judged before this edge
            size_before = model.size();
            if ((get_rx_data || get_tx_packet_data) && (size_before > 0))
                void'(model.pop_front());
            if ((store_tx_data || store_rx_packet_data) && (size_before < BUFFER_SIZE))
                model.push_back(store_rx_packet_data ? rx_packet_data : tx_data);
        end
    end

    always @(negedge clk) begin : model_compare
        logic [7:0] exp_head;
        if (n_rst) begin
            exp_head = (model.size() == 0) ? 8'h00 : model[0];
            if ((buffer_occupancy != 7'(model.size())) || (rx_data !== exp_head) ||
                (tx_packet_data !== exp_head)) begin
                n_mismatch++;
                if (n_mismatch <= 10)
                    $display("  MISMATCH [%s] occupancy %0d (model %0d), rx_data %h, tx_packet_data %h (model %h) t = %0t",
                             testname, buffer_occupancy, model.size(), rx_data, tx_packet_data,
                             exp_head, $time);
            end
        end
    end
    /* verilator lint_on SYNCASYNCNET */
    /* verilator lint_on BLKSEQ */

    // ========================================================================
    // Stimulus helpers (inputs change on the falling edge)
    // ========================================================================
    task automatic idle_inputs();
        clear                = 1'b0;
        store_tx_data        = 1'b0;
        tx_data              = 8'h00;
        get_rx_data          = 1'b0;
        flush                = 1'b0;
        store_rx_packet_data = 1'b0;
        rx_packet_data       = 8'h00;
        get_tx_packet_data   = 1'b0;
    endtask

    // one clock with the given inputs, then back to idle
    task automatic write_tx_byte(input logic [7:0] data);
        @(negedge clk);
        tx_data = data; store_tx_data = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    task automatic write_rx_byte(input logic [7:0] data);
        @(negedge clk);
        rx_packet_data = data; store_rx_packet_data = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    // read the head byte the way the TX does: take tx_packet_data in the
    // same clock as the get pulse
    task automatic read_tx_byte(output logic [7:0] data);
        @(negedge clk);
        data = tx_packet_data;
        get_tx_packet_data = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    // read the head byte the way the AHB subordinate does
    task automatic read_rx_byte(output logic [7:0] data);
        @(negedge clk);
        data = rx_data;
        get_rx_data = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    task automatic pulse_clear();
        @(negedge clk);
        clear = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    task automatic pulse_flush();
        @(negedge clk);
        flush = 1'b1;
        @(negedge clk);
        idle_inputs();
    endtask

    function automatic byteq_t count_bytes(input int n, input logic [7:0] first);
        byteq_t q;
        q.delete();
        for (int i = 0; i < n; i++) q.push_back(first + 8'(i));
        return q;
    endfunction

    // ========================================================================
    // Checking
    // ========================================================================
    int test_num = 0, tests_passed = 0, n_checks = 0, n_fails = 0, fails_at_start = 0;
    int mismatch_at_start = 0;

    task automatic check(input bit ok, input string what);
        n_checks++;
        if (!ok) begin
            n_fails++;
            $display("  FAIL [%s] %s (t = %0t)", testname, what, $time);
        end
    endtask

    task automatic check_occupancy(input int expected, input string what = "");
        @(negedge clk);
        check(buffer_occupancy == 7'(expected),
              $sformatf("occupancy %0d, expected %0d %s", buffer_occupancy, expected, what));
    endtask

    task reset_dut;
    begin
        n_rst = 1'b0;
        idle_inputs();
        @(posedge clk);
        @(posedge clk);
        @(negedge clk);
        n_rst = 1'b1;
        @(posedge clk);
        @(posedge clk);
    end
    endtask

    task automatic begin_test(input string name);
        test_num++;
        testname = name;
        $display("[%0t] Test %0d: %s", $time, test_num, name);
        fails_at_start    = n_fails;
        mismatch_at_start = n_mismatch;
        reset_dut;
    endtask

    task automatic end_test();
        @(negedge clk);
        check(n_mismatch == mismatch_at_start, "outputs match the FIFO model on every clock");
        if (n_fails == fails_at_start) begin
            tests_passed++;
            $display("  PASS  %s", testname);
        end else begin
            $display("  FAIL  %s (%0d failed checks)", testname, n_fails - fails_at_start);
        end
    endtask

    // ========================================================================
    // Tests
    // ========================================================================
    logic [7:0] b;
    byteq_t     exp;

    initial begin
        n_rst = 1'b1;
        idle_inputs();

        // --------------------------------------------------------------------
        begin_test("Reset by AHB");                    // plan: Buffer Clear / Reset
        for (int i = 0; i < 5; i++) write_tx_byte(8'hA0 + 8'(i));
        check_occupancy(5, "before reset");
        @(negedge clk);
        n_rst = 1'b0;
        @(negedge clk);
        check(buffer_occupancy == 7'd0, "occupancy 0 while n_rst is low");
        check((rx_data == 8'h00) && (tx_packet_data == 8'h00), "outputs 0 while n_rst is low");
        repeat (3) @(negedge clk);
        n_rst = 1'b1;
        check_occupancy(0, "after reset");
        check((rx_data == 8'h00) && (tx_packet_data == 8'h00), "outputs 0 after reset");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Single byte write and read");
        write_tx_byte(8'hA5);
        check_occupancy(1);
        check(tx_packet_data == 8'hA5, "head byte shown on tx_packet_data right after the store");
        read_tx_byte(b);
        check(b == 8'hA5, $sformatf("read %h, expected A5", b));
        check_occupancy(0);
        check(tx_packet_data == 8'h00, "tx_packet_data is 0 once the buffer is empty");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Sequential Byte Read");
        exp = count_bytes(8, 8'h11);
        foreach (exp[i]) write_tx_byte(exp[i]);
        check_occupancy(8);
        foreach (exp[i]) begin
            read_tx_byte(b);
            check(b == exp[i], $sformatf("byte %0d read %h, expected %h", i, b, exp[i]));
        end
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Max Capacity");
        exp = count_bytes(BUFFER_SIZE, 8'h40);
        foreach (exp[i]) write_tx_byte(exp[i]);
        check_occupancy(BUFFER_SIZE);
        foreach (exp[i]) begin
            read_tx_byte(b);
            check(b == exp[i], $sformatf("byte %0d read %h, expected %h", i, b, exp[i]));
        end
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Overflow Protection");
        exp = count_bytes(BUFFER_SIZE, 8'h80);
        foreach (exp[i]) write_tx_byte(exp[i]);
        write_tx_byte(8'hEE);                          // 65th byte: ignored
        write_rx_byte(8'hDD);                          // also ignored from the RX side
        check_occupancy(BUFFER_SIZE, "after writing to a full buffer");
        foreach (exp[i]) begin
            read_tx_byte(b);
            check(b == exp[i], $sformatf("byte %0d read %h, expected %h (overwritten?)", i, b, exp[i]));
        end
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Underflow Protection");
        read_tx_byte(b);
        check(b == 8'h00, "reading an empty buffer returns 0");
        read_rx_byte(b);
        check(b == 8'h00, "reading an empty buffer from the AHB side returns 0");
        check_occupancy(0, "after reads from an empty buffer");
        // the read pointer must not have moved: the next byte comes back first
        write_tx_byte(8'h3C);
        write_tx_byte(8'h3D);
        read_tx_byte(b);
        check(b == 8'h3C, $sformatf("first byte after underflow read %h, expected 3C", b));
        read_tx_byte(b);
        check(b == 8'h3D, $sformatf("second byte after underflow read %h, expected 3D", b));
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        begin_test("Reset by RX (flush)");
        for (int i = 0; i < 10; i++) write_tx_byte(8'h50 + 8'(i));
        check_occupancy(10);
        pulse_flush();
        check_occupancy(0, "after flush");
        check((rx_data == 8'h00) && (tx_packet_data == 8'h00), "outputs 0 after flush");
        write_rx_byte(8'h77);                          // buffer works normally after a flush
        read_rx_byte(b);
        check(b == 8'h77, $sformatf("read %h after flush, expected 77", b));
        end_test();

        // --------------------------------------------------------------------
        begin_test("Clear by AHB (0xD)");
        for (int i = 0; i < 7; i++) write_rx_byte(8'h60 + 8'(i));
        check_occupancy(7);
        pulse_clear();
        check_occupancy(0, "after clear");
        write_tx_byte(8'h99);
        read_tx_byte(b);
        check(b == 8'h99, $sformatf("read %h after clear, expected 99", b));
        end_test();

        // --------------------------------------------------------------------
        begin_test("RX to SoC path");                  // H2E: RX stores, AHB reads
        exp = count_bytes(BUFFER_SIZE, 8'hC0);
        foreach (exp[i]) write_rx_byte(exp[i]);
        check_occupancy(BUFFER_SIZE);
        foreach (exp[i]) begin
            read_rx_byte(b);
            check(b == exp[i], $sformatf("byte %0d read %h, expected %h", i, b, exp[i]));
        end
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        begin_test("First-word fall-through timing");
        write_rx_byte(8'h01);
        write_rx_byte(8'h02);
        write_rx_byte(8'h03);
        // back-to-back gets, one per clock: each clock shows the next byte
        @(negedge clk);
        get_rx_data = 1'b1;
        check(rx_data == 8'h01, "clock 1 shows byte 1");
        @(negedge clk);
        check(rx_data == 8'h02, "clock 2 shows byte 2");
        check(buffer_occupancy == 7'd2, "occupancy 2 after one get");
        @(negedge clk);
        check(rx_data == 8'h03, "clock 3 shows byte 3");
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd0, "occupancy 0 after three gets");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Store and get in the same clock");
        write_tx_byte(8'hAA);
        write_tx_byte(8'hBB);
        @(negedge clk);
        tx_data = 8'hCC; store_tx_data = 1'b1; get_tx_packet_data = 1'b1;
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd2, "occupancy unchanged by a store and a get together");
        read_tx_byte(b); check(b == 8'hBB, $sformatf("read %h, expected BB", b));
        read_tx_byte(b); check(b == 8'hCC, $sformatf("read %h, expected CC", b));
        // full buffer: a get and a store together still work (the get frees a slot next clock)
        exp = count_bytes(BUFFER_SIZE, 8'h00);
        foreach (exp[i]) write_tx_byte(exp[i]);
        @(negedge clk);
        tx_data = 8'hF0; store_tx_data = 1'b1; get_tx_packet_data = 1'b1;
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd63, "full buffer: store ignored, get done");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Clear wins over a store");
        write_tx_byte(8'h12);
        @(negedge clk);
        tx_data = 8'h34; store_tx_data = 1'b1; clear = 1'b1;
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd0, "clear in the same clock as a store leaves the buffer empty");
        @(negedge clk);
        rx_packet_data = 8'h56; store_rx_packet_data = 1'b1; flush = 1'b1;
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd0, "flush in the same clock as a store leaves the buffer empty");
        end_test();

        // --------------------------------------------------------------------
        begin_test("Pointer wrap-around");
        // stream 200 bytes through with about 10 in the buffer, so both
        // pointers wrap past 63 three times
        for (int i = 0; i < 10; i++) write_tx_byte(8'(i));
        for (int i = 10; i < 200; i++) begin
            @(negedge clk);
            check(tx_packet_data == 8'(i - 10), $sformatf("head %h, expected %h", tx_packet_data, 8'(i - 10)));
            tx_data = 8'(i); store_tx_data = 1'b1; get_tx_packet_data = 1'b1;
        end
        @(negedge clk);
        idle_inputs();
        check(buffer_occupancy == 7'd10, "10 bytes left after streaming");
        for (int i = 190; i < 200; i++) begin
            read_tx_byte(b);
            check(b == 8'(i), $sformatf("tail byte read %h, expected %h", b, 8'(i)));
        end
        end_test();

        // --------------------------------------------------------------------
        begin_test("TX and RX share one buffer");
        write_tx_byte(8'h12);                          // SoC byte
        write_rx_byte(8'h34);                          // RX byte goes behind it
        check_occupancy(2, "one occupancy count for both sides");
        read_rx_byte(b);
        check(b == 8'h12, "the AHB side reads the oldest byte first");
        read_tx_byte(b);
        check(b == 8'h34, "the TX side reads the next byte");
        check_occupancy(0);
        end_test();

        // --------------------------------------------------------------------
        $display("");
        $display("==== tb_usb_data_buffer: %0d of %0d tests passed, %0d checks, %0d failed ====",
                 tests_passed, test_num, n_checks, n_fails);
        if (n_fails == 0) $display("ALL TESTS PASSED");
        else              $error("%0d CHECKS FAILED", n_fails);
        $finish;
    end

    // watchdog
    initial begin
        #(2ms);
        $error("TIMEOUT");
        $finish;
    end

endmodule

/* verilator coverage_on */
