`timescale 1ns / 10ps

module usb_ahb_subordinate #(
    // parameters
) (
    input  logic        clk,
    input  logic        n_rst,

    // AHB bus (from the SoC)
    input  logic        hsel,
    input  logic [3:0]  haddr,
    input  logic [1:0]  hsize,
    input  logic [1:0]  htrans,
    input  logic        hwrite,
    input  logic [31:0] hwdata,
    output logic [31:0] hrdata,
    output logic        hresp,
    output logic        hready,

    // USB line drive mode (top-level output)
    output logic        d_mode,

        // RX -> AHB
    input  logic [3:0]  rx_packet,
    input  logic        rx_data_ready,
    input  logic        rx_transfer_active,
    input  logic        rx_error,

    // data buffer <-> AHB
    //kirkinator
    input  logic [6:0]  buffer_occupancy,
    input  logic [7:0]  rx_data,
    output logic        get_rx_data,
    output logic        store_tx_data,
    output logic [7:0]  tx_data,
    output logic        clear,

    // AHB <-> TX
    output logic [3:0]  tx_packet,
    input  logic        tx_transfer_active,
    input  logic        tx_error
);

    // data-phase states (state is 1 bit)
    localparam logic DATA = 1'b0;
    localparam logic ERR2 = 1'b1;

    // USB PIDs (team agreement: 4-bit PIDs on rx_packet / tx_packet)
    localparam logic [3:0] PKT_OUT   = 4'b0001;
    localparam logic [3:0] PKT_IN    = 4'b1001;
    localparam logic [3:0] PKT_ACK   = 4'b0010;
    localparam logic [3:0] PKT_NAK   = 4'b1010;
    localparam logic [3:0] PKT_STALL = 4'b1110;
    localparam logic [3:0] PKT_DATA0 = 4'b0011;
    localparam logic [3:0] PKT_DATA1 = 4'b1011;

    // FF1 OUTPUTS
    logic wr_d;
    logic rd_d;
    logic err_d;
    logic [3:0] addr_d;
    logic [1:0] size_d;
    logic [3:0] be_d;
    
    
    // FF2 OUTPUTS
    logic state;
    logic [1:0] cnt;
    logic [23:0] rd_buf;
    logic [7:0] tx_ctrl;
    logic flush;
    logic [5:0] status;
    logic tx_err;
    logic rx_err;
    logic tx_active_prev;
    logic rx_active_prev;

    // Address phase 1 combinational signals
    //OUTPUTS
    logic wr_en;
    logic rd_en;
    logic err_a;
    logic [3:0] be;

    // address phase checks
    logic        valid;
    logic [3:0]  nbytes_a;     // 1, 2, 4 (8 when hsize = 3, flagged as an error)
    logic [15:0] touch;
    logic        bad_size, misalign, unmapped, ro_write;

    // data phase
    logic [3:0]  nbytes_d;
    logic        buf_hit;
    logic [1:0]  lane;
    logic        last;
    logic        tx_done;

    // read data
    logic [31:0] buf_word;
    logic [31:0] word;
    logic [31:0] lane_mask;


    // Data - timing control - combinational signals
    //OUTPUTS
    logic state_n;
    logic [1:0] cnt_n;
    logic [23:0] rd_buf_n;
    //hready, hresp, get_rx_data, store_tx_data, tx_data

    // Data - register next state - combinational signals
    //OUTPUTS
    logic [7:0] tx_ctrl_n;
    logic flush_n;
    logic [5:0] status_n;
    logic tx_err_n;
    logic rx_err_n;
    logic [3:0] tx_pid, tx_pid_n;   // FF2: one-cycle PID pulse to TX
    logic [3:0] cmd_pid;            // 0xC value -> PID
    logic       cmd_ok;             // command accepted
    //logic rx_transfer_active;
    //logic tx_transfer_active;
    //d_mode, tx_packet, clear
    

    always_ff @(posedge clk, negedge n_rst) begin : regs
        if (!n_rst) begin               //defaults
            // FF1 - address phase captured for the data phase
            wr_d             <= 1'b0;
            rd_d             <= 1'b0;
            err_d            <= 1'b0;
            addr_d           <= 4'h0;
            size_d           <= 2'b00;
            be_d             <= 4'b0000;
            // FF2 - data phase state + registers
            state            <= 1'b0;
            cnt              <= 2'b00;
            rd_buf           <= 24'h000000;
            tx_ctrl          <= 8'h00;
            flush            <= 1'b0;
            status           <= 6'b000000;
            rx_err           <= 1'b0;
            tx_err           <= 1'b0;
            rx_active_prev   <= 1'b0;
            tx_active_prev   <= 1'b0;
            tx_pid           <= 4'b0000;
        end else begin
            // FF1
            if(hready) begin
                wr_d             <= wr_en;
                rd_d             <= rd_en;
                err_d            <= err_a;
                addr_d           <= haddr;
                size_d           <= hsize;
                be_d             <= be;
            end
            // FF2
            state            <= state_n;
            cnt              <= cnt_n;
            rd_buf           <= rd_buf_n;
            tx_ctrl          <= tx_ctrl_n;
            flush            <= flush_n;
            status           <= status_n;
            rx_err           <= rx_err_n;
            tx_err           <= tx_err_n;
            rx_active_prev   <= rx_transfer_active;   // last cycle's value, for edge detection
            tx_active_prev   <= tx_transfer_active;
            tx_pid           <= tx_pid_n;
        end
    end
 
    // ======================ADDRESS=========================
    // Valid-transfer check, error detection
    always_comb begin : address_phase_1
        // CHECK FOR BAD INPUT
        valid    = hsel & (htrans == 2'b10);                // NONSEQ (htrans[1] if bursts)
        nbytes_a = 1 << hsize;                              // 1, 2, 4 bytes
        touch    = 16'((1 << nbytes_a) - 1) << haddr;       // bytes this transfer touches
        bad_size = (hsize == 2'd3);                         // 8-byte not supported
        misalign = (hsize == 1 & haddr[0]) | (hsize == 2 & |haddr[1:0]);
        unmapped = |(touch & 16'hCE00);                     // 0x9-0xB, 0xE-0xF
        ro_write = hwrite & |(touch & 16'h01F0);            // 0x4-0x8 read-only
        err_a    = valid & (bad_size | misalign | unmapped | ro_write);

        wr_en = valid &  hwrite & ~err_a;
        rd_en = valid & ~hwrite & ~err_a;

        // BYTE LANES (32-bit bus, little endian)
        case (hsize)
        2'd0:    be = 4'b0001 << haddr[1:0];
        2'd1:    be = 4'b0011 << {haddr[1], 1'b0};
        2'd2:    be = 4'b1111;
        default: be = 4'b0000;
        endcase

        // REMOVED vs Lab 8: rd_val case, fwd_lo, same,
        // rdata_next  (reads now happen in data phase)
    end
    

    // Build hrdata
    always_comb begin : address_phase_2                         //PULL READ DATA
        // BUFFER WORD (0x0-0x3): earlier bytes in rd_buf,
        // last byte straight from the FIFO head
        buf_word = ({rx_data, rd_buf} >> (8 * (4 - nbytes_d)))
                << (8 * addr_d[1:0]);

        // SELECT BY 4-BYTE GROUP
        case (addr_d[3:2])
        2'b00: word = buf_word;                             // 0x0
        2'b01: word = {7'b0, tx_err, 7'b0, rx_err,          // 0x6
                        6'b0, tx_transfer_active,
                        rx_transfer_active, 2'b0,            // 0x4
                        status[5:1],
                        status[0] & (buffer_occupancy != 0)}; // data available drops as soon as the buffer empties
        2'b10: word = {25'b0, buffer_occupancy};            // 0x8
        2'b11: word = {16'b0, 7'b0, flush, tx_ctrl};        // 0xC, 0xD
        endcase

        // MASK TO REQUESTED BYTE LANES
        lane_mask = {{8{be_d[3]}}, {8{be_d[2]}}, {8{be_d[1]}}, {8{be_d[0]}}};
        hrdata    = (rd_d & hready) ? (word & lane_mask) : 32'b0;
    end

    // ==========================DATA==========================

    //Generate hready/hresp, the two error cycles, and the one-byte-per-cycle buffer sequencer (cnt, last)
    always_comb begin : data_phase_1
        // DECODE
        buf_hit = (wr_d | rd_d) & (addr_d[3:2] == 2'b00);  // 0x0-0x3 - data buffer
        nbytes_d = 1 << size_d;
        lane     = addr_d[1:0] + cnt;
        last     = (cnt == nbytes_d - 1);

        // DEFAULTS
        hready = 1;  hresp = 0;  state_n = state;  cnt_n = cnt;
        get_rx_data = 0;  store_tx_data = 0;  tx_data = 8'h00;
        rd_buf_n = rd_buf;

        // HREADY / HRESP + BUFFER SEQUENCER
        case (state)
        DATA: begin
            if (err_d) begin                  // error cycle 1
            hresp = 1;  hready = 0;  state_n = ERR2;
            end
            else if (buf_hit) begin           // 1 byte per cycle
            if (wr_d) begin
                store_tx_data = 1;
                tx_data = hwdata[8*lane +: 8];
            end
            if (rd_d) begin
                get_rx_data = 1;
                if (!last) rd_buf_n = {rx_data, rd_buf[23:8]};
            end
            hready = last;                  // stall until last byte
            cnt_n  = last ? 2'd0 : cnt + 1;
            end
        end
        ERR2: begin                         // error cycle 2
            hresp = 1;  hready = 1;  state_n = DATA;
        end
        endcase
    end

    //Register 0xC (PID pulse to TX, clears when TX finishes), 0xD flush pulse, status updates, sticky error bits
    always_comb begin : data_phase_2
        // DEFAULTS
        tx_ctrl_n = tx_ctrl;
        flush_n  = 1'b0;
        status_n = status;
        rx_err_n  = rx_err;
        tx_err_n = tx_err;

        // TX CONTROL (0xC)
        tx_pid_n = 4'b0000;                            // pulse lasts one cycle
        cmd_pid  = 4'b0000;
        cmd_ok   = 1'b0;

        tx_done = tx_active_prev & ~tx_transfer_active;
        if (tx_done) tx_ctrl_n = 8'h00;                // packet finished

        // REG WRITES (0xC / 0xD)                      // bus write wins
        if (wr_d & (addr_d[3:2] == 2'b11)) begin
            if (be_d[0]) begin                         // 0xC
                case (hwdata[7:0])
                    8'd1:    cmd_pid = PKT_DATA0;
                    8'd2:    cmd_pid = PKT_DATA1;
                    8'd3:    cmd_pid = PKT_ACK;
                    8'd4:    cmd_pid = PKT_NAK;
                    8'd5:    cmd_pid = PKT_STALL;
                    default: cmd_pid = 4'b0000;        // invalid: no effect
                endcase
                // DATA0/DATA1 need data in the buffer, otherwise ignore
                cmd_ok = (cmd_pid != 4'b0000) &&
                         !((cmd_pid == PKT_DATA0 || cmd_pid == PKT_DATA1)
                            && buffer_occupancy == 0);
                if (cmd_ok) begin
                    tx_ctrl_n = hwdata[7:0];
                    tx_pid_n  = cmd_pid;
                end
            end
            if (be_d[1]) flush_n = hwdata[8];          // 0xD (1-cycle pulse)
        end

        // STATUS (0x4)
        if (buffer_occupancy == 0) status_n[0] = 0;   // drained
        if (rx_data_ready) begin
        status_n[5:1] = 5'b0;               // show most recent pkt
        case (rx_packet)                    // codes agreed w/ RX
            PKT_IN:    status_n[1] = 1;
            PKT_OUT:   status_n[2] = 1;
            PKT_ACK:   status_n[3] = 1;
            PKT_DATA0: begin status_n[4] = 1; status_n[0] = 1; end
            PKT_DATA1: begin status_n[5] = 1; status_n[0] = 1; end
        endcase
        end

        // ERROR FLAGS (0x6)
        if (rx_data_ready) rx_err_n = 0;                          // good packet clears
        if (rx_error)      rx_err_n = 1;                          // error wins
        if (tx_transfer_active & ~tx_active_prev) tx_err_n = 0;   // new send clears
        if (tx_error)      tx_err_n = 1;

        // OUTPUTS
        tx_packet = tx_pid;
        clear     = flush;
        d_mode    = tx_transfer_active;
    end

endmodule
