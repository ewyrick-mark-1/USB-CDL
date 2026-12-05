`timescale 1ns / 10ps
/* verilator coverage_off */

module tb_usb_data_buffer ();

    localparam CLK_PERIOD = 10ns;
    localparam BUFFER_SIZE = 64;
    localparam TIMEOUT = 1000;

    logic clk;
    logic n_rst;

    logic get_tx_packet_data;
    logic clear;
    logic flush;
    logic [7:0] tx_data;
    logic store_tx_data;

    logic get_rx_data;
    logic store_rx_packet_data;
    logic [7:0] rx_packet_data;

    logic [7:0] tx_packet_data;
    logic [6:0] buffer_occupancy;
    logic [7:0] rx_data;

    string testname;

    //clockgen
    always begin
        clk = 1'b0;
        #(CLK_PERIOD / 2);
        clk = 1'b1;
        #(CLK_PERIOD / 2);
    end

    usb_data_buffer #() DUT (
        .clk(clk),
        .n_rst(n_rst),

        .get_tx_packet_data(get_tx_packet_data),
        .clear(clear),
        .flush(flush),
        .tx_data(tx_data),
        .store_tx_data(store_tx_data),

        .get_rx_data(get_rx_data),
        .store_rx_packet_data(store_rx_packet_data),
        .rx_packet_data(rx_packet_data),

        .tx_packet_data(tx_packet_data),
        .buffer_occupancy(buffer_occupancy),
        .rx_data(rx_data)
    );

    logic [7:0] tx_fifo[$];
    logic [7:0] rx_fifo[$];

    int tx_read_count;
    int rx_read_count;

    // Byte sampled in the same clock get is pulsed (first-word fall-through)
    logic [7:0] tx_read_data;
    logic [7:0] rx_read_data;

    // Model TX behavior
    always @(posedge clk) begin
        if (!n_rst) begin
            tx_fifo.delete();
            tx_read_count <= 0;
        end
        else begin
            if (clear) begin
                tx_fifo.delete();
            end
            else begin
                if (store_tx_data) begin
                    if (tx_fifo.size() < BUFFER_SIZE) begin
                        tx_fifo.push_back(tx_data);
                    end
                end

                if (get_tx_packet_data && tx_fifo.size() > 0) begin
                    void'(tx_fifo.pop_front());
                    tx_read_count <= tx_read_count + 1;
                end
            end
        end
    end

    // Model RX behavior
    always @(posedge clk) begin
        if (!n_rst) begin
            rx_fifo.delete();
            rx_read_count <= 0;
        end
        else begin
            if (flush) begin
                rx_fifo.delete();
            end
            else begin
                if (store_rx_packet_data) begin
                    if (rx_fifo.size() < BUFFER_SIZE) begin
                        rx_fifo.push_back(rx_packet_data);
                    end
                end

                if (get_rx_data && rx_fifo.size() > 0) begin
                    void'(rx_fifo.pop_front());
                    rx_read_count <= rx_read_count + 1;
                end
            end
        end
    end

    task reset_dut;
        begin
            n_rst = 1'b0;

            get_tx_packet_data = 1'b0;
            clear = 1'b0;
            flush = 1'b0;
            tx_data = '0;
            store_tx_data = 1'b0;

            get_rx_data = 1'b0;
            store_rx_packet_data = 1'b0;
            rx_packet_data = '0;

            repeat (5) @(posedge clk);
            @(negedge clk);
            n_rst = 1'b1;

            repeat (2) @(posedge clk);
            @(negedge clk);
        end
    endtask

    task write_tx_byte(input logic [7:0] data);
        begin
            @(negedge clk);
            tx_data = data;
            store_tx_data = 1'b1;

            @(negedge clk);
            store_tx_data = 1'b0;
            tx_data = '0;
        end
    endtask

    task read_tx_byte;
        begin
            @(negedge clk);
            get_tx_packet_data = 1'b1;
            tx_read_data = tx_packet_data;

            @(negedge clk);
            get_tx_packet_data = 1'b0;
        end
    endtask

    task write_rx_byte(input logic [7:0] data);
        begin
            @(negedge clk);
            rx_packet_data = data;
            store_rx_packet_data = 1'b1;

            @(negedge clk);
            store_rx_packet_data = 1'b0;
            rx_packet_data = '0;
        end
    endtask

    task read_rx_byte;
        begin
            @(negedge clk);
            get_rx_data = 1'b1;
            rx_read_data = rx_data;

            @(negedge clk);
            get_rx_data = 1'b0;
        end
    endtask

    task clear_tx_buffer;
        begin
            @(negedge clk);
            clear = 1'b1;

            @(negedge clk);
            clear = 1'b0;
        end
    endtask

    task flush_rx_buffer;
        begin
            @(negedge clk);
            flush = 1'b1;

            @(negedge clk);
            flush = 1'b0;
        end
    endtask

    task check_occupancy(input logic [6:0] expected);
        begin
            @(negedge clk);

            assert (buffer_occupancy == expected)
                else $error(
                    "TEST FAILED: %s - Expected occupancy %0d, got %0d",
                    testname, expected, buffer_occupancy
                );
        end
    endtask

    task clear_inputs;
        begin
            @(negedge clk);

            get_tx_packet_data = 1'b0;
            clear = 1'b0;
            flush = 1'b0;
            tx_data = '0;
            store_tx_data = 1'b0;

            get_rx_data = 1'b0;
            store_rx_packet_data = 1'b0;
            rx_packet_data = '0;
        end
    endtask

    initial begin

        // Initialize waveform dump
        $dumpfile("waveform.vcd");
        $dumpvars;

        testname = "Initialization";
        reset_dut();

        testname = "Initial Buffer State";

        assert (buffer_occupancy == 0)
            else $error("TEST FAILED: TX buffer should initially be empty");

        assert (tx_packet_data == 0)
            else $error("TEST FAILED: TX output should initially be zero");

        assert (rx_data == 0)
            else $error("TEST FAILED: RX output should initially be zero");

        testname = "Store One TX Byte";

        write_tx_byte(8'hA5);
        check_occupancy(1);

        testname = "Read One TX Byte";

        read_tx_byte();

        @(negedge clk);
        assert (tx_read_data == 8'hA5)
            else $error("TEST FAILED: Incorrect TX data returned");

        check_occupancy(0);

        testname = "Store Multiple TX Bytes";

        write_tx_byte(8'h11);
        write_tx_byte(8'h22);
        write_tx_byte(8'h33);
        write_tx_byte(8'h44);

        check_occupancy(4);

        testname = "Read TX Bytes in FIFO Order";

        read_tx_byte();
        @(negedge clk);
        assert (tx_read_data == 8'h11)
            else $error("TEST FAILED: First TX byte incorrect");

        read_tx_byte();
        @(negedge clk);
        assert (tx_read_data == 8'h22)
            else $error("TEST FAILED: Second TX byte incorrect");

        read_tx_byte();
        @(negedge clk);
        assert (tx_read_data == 8'h33)
            else $error("TEST FAILED: Third TX byte incorrect");

        read_tx_byte();
        @(negedge clk);
        assert (tx_read_data == 8'h44)
            else $error("TEST FAILED: Fourth TX byte incorrect");

        check_occupancy(0);

        testname = "Fill TX Buffer to Capacity";

        for (int i = 0; i < BUFFER_SIZE; i++) begin
            write_tx_byte(i[7:0]);
        end

        check_occupancy(BUFFER_SIZE);

        testname = "Read Entire TX Buffer";

        for (int i = 0; i < BUFFER_SIZE; i++) begin
            read_tx_byte();
            @(negedge clk);

            assert (tx_read_data == i[7:0])
                else $error(
                    "TEST FAILED: TX data mismatch at index %0d",
                    i
                );
        end

        check_occupancy(0);

        testname = "Clear TX Buffer";

        write_tx_byte(8'hAA);
        write_tx_byte(8'hBB);
        write_tx_byte(8'hCC);

        check_occupancy(3);

        clear_tx_buffer();
        check_occupancy(0);

        testname = "Store One RX Byte";

        write_rx_byte(8'h5A);

        testname = "Read One RX Byte";

        read_rx_byte();

        @(negedge clk);
        assert (rx_read_data == 8'h5A)
            else $error("TEST FAILED: Incorrect RX data returned");

        testname = "Store Multiple RX Bytes";

        write_rx_byte(8'h10);
        write_rx_byte(8'h20);
        write_rx_byte(8'h30);
        write_rx_byte(8'h40);

        testname = "Read RX Bytes in FIFO Order";

        read_rx_byte();
        @(negedge clk);
        assert (rx_read_data == 8'h10)
            else $error("TEST FAILED: First RX byte incorrect");

        read_rx_byte();
        @(negedge clk);
        assert (rx_read_data == 8'h20)
            else $error("TEST FAILED: Second RX byte incorrect");

        read_rx_byte();
        @(negedge clk);
        assert (rx_read_data == 8'h30)
            else $error("TEST FAILED: Third RX byte incorrect");

        read_rx_byte();
        @(negedge clk);
        assert (rx_read_data == 8'h40)
            else $error("TEST FAILED: Fourth RX byte incorrect");

        testname = "Flush RX Buffer";

        write_rx_byte(8'hAA);
        write_rx_byte(8'hBB);
        write_rx_byte(8'hCC);

        flush_rx_buffer();

        // Confirm that no stale RX data remains.
        read_rx_byte();
        @(negedge clk);

        assert (rx_read_data == 8'h00)
            else $error(
                "TEST FAILED: Stale RX data returned after flush"
            );

        // TX and RX share one 64-byte FIFO, so bytes come out in arrival order
        testname = "TX and RX Share One FIFO";

        write_tx_byte(8'h12);
        write_rx_byte(8'h34);

        check_occupancy(2);

        read_rx_byte();
        @(negedge clk);

        assert (rx_read_data == 8'h12)
            else $error("TEST FAILED: RX data incorrect");

        check_occupancy(1);

        read_tx_byte();
        @(negedge clk);

        assert (tx_read_data == 8'h34)
            else $error("TEST FAILED: TX data incorrect");

        check_occupancy(0);

        testname = "TX Buffer Underflow";

        clear_tx_buffer();
        read_tx_byte();

        check_occupancy(0);

        testname = "RX Buffer Underflow";

        flush_rx_buffer();
        read_rx_byte();

        testname = "Reset Clears Both Buffers";

        write_tx_byte(8'hAA);
        write_tx_byte(8'hBB);
        write_rx_byte(8'hCC);

        reset_dut();

        check_occupancy(0);

        $display("USB DATA BUFFER testbench complete");

        $finish;
    end

endmodule

/* verilator coverage_on */
