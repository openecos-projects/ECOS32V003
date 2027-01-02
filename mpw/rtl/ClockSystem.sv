module ClockSystem(
    input  wire clkin, por_n, pll_mode, pll_clk,
    output wire pll_en, sys_clk, ready, fault
);
    // Board strap: stable before POR release and throughout operation.
    assign sys_clk = pll_mode ? pll_clk : clkin;

    (* ASYNC_REG = "TRUE" *) reg [1:0] ref_reset;
    always @(posedge clkin or negedge por_n)
        if (!por_n) ref_reset <= 0;
        else        ref_reset <= {ref_reset[0], 1'b1};

    wire ref_n = ref_reset[1];
    reg [9:0] age;
    reg enabled, qualified, failed;
    assign fault = failed;
    assign pll_en = enabled & por_n & ~failed;

    // Keep the monitor reset through analog startup. Release locally.
    wire count_n = por_n & enabled & age[9];
    (* ASYNC_REG = "TRUE" *) reg [1:0] pll_reset;
    always @(posedge pll_clk or negedge count_n)
        if (!count_n) pll_reset <= 0;
        else          pll_reset <= {pll_reset[0], 1'b1};

    reg [9:0] binary, gray;
    wire [9:0] increment = binary + 10'd1;
    always @(posedge pll_clk or negedge pll_reset[1]) begin
        if (!pll_reset[1]) begin
            binary <= 0;
            gray <= 0;
        end else begin
            binary <= increment;
            gray <= increment ^ (increment >> 1);
        end
    end

    // Constrain gray -> sample_meta skew and delay to one PLL period.
    (* ASYNC_REG = "TRUE" *) reg [9:0] sample_meta, sample_gray;
    always @(posedge clkin or negedge ref_n) begin
        if (!ref_n) begin
            sample_meta <= 0;
            sample_gray <= 0;
        end else begin
            sample_meta <= gray;
            sample_gray <= sample_meta;
        end
    end

    wire [9:0] sample;
    for (genvar i = 0; i < 10; i = i + 1) begin : decode
        assign sample[i] = ^sample_gray[9:i];
    end
    reg [9:0] previous, baseline;
    reg [4:0] window;
    // Modulo subtraction also covers counter wrap. Allow one edge of
    // sampling uncertainty both locally and over 32 reference periods.
    wire [9:0] step = sample - previous;
    wire [9:0] span = sample - baseline;
    wire valid = (step >= 3 && step <= 5) &&
                 (window != 31 || (span >= 127 && span <= 129));

    always @(posedge clkin or negedge ref_n) begin
        if (!ref_n) begin
            age <= 0;
            enabled <= 0;
            qualified <= 0;
            failed <= 0;
            previous <= 0;
            baseline <= 0;
            window <= 0;
        end else if (!pll_mode) begin
            qualified <= 1;
        end else if (!enabled) begin
            if (age == 7) begin
                enabled <= 1;
                age <= 0;
            end else age <= age + 1'b1;
        end else if (age < 516) begin
            // 512 periods (20.48 us), then four for reset and CDC.
            age <= age + 1'b1;
        end else if (age == 516) begin
            previous <= sample;
            baseline <= sample;
            age <= 517;
        end else if (!failed) begin
            if (valid) begin
                previous <= sample;
                window <= window + 1'b1;
                if (window == 31) begin
                    baseline <= sample;
                    qualified <= 1;
                end
            end else begin
                failed <= 1;
            end
        end
    end

    // Isolation must assert even if the selected clock has stopped high.
    wire release_n = por_n & qualified & ~failed;
    (* ASYNC_REG = "TRUE" *) reg [1:0] run_sync;
    always @(posedge sys_clk or negedge release_n)
        if (!release_n) run_sync <= 0;
        else            run_sync <= {run_sync[0], 1'b1};
    assign ready = run_sync[1];
endmodule
