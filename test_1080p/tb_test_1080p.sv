// Testbench for the 1080p test. It moves the two switches, and it pretends to be the monitor.
// The monitor only sees the 10-bit codes that go down the cable, and nobody tells it which mode is
// on. So it does what a real one does: it measures every picture. After that, we compare the
// results with the numbers in the standard (CEA-861).
// It also saves some of the pictures, and check_test_1080p.py looks at every pixel of those.
// No waveforms are saved, because this many clocks would make a huge file.
`timescale 1ns / 1ps

module tb_test_1080p;

  // 1. One signal for every port of the design
  logic       clk      = 0;
  logic       rst      = 1;
  logic [1:0] switches = 0;
  logic [9:0] red, green, blue;
  logic [3:0] led;

  // 2. The design being tested
  test_1080p dut (.*);

  // 3. The clock, as fast as on the board: 74.25 MHz. The reset is held for three clocks.
  always #6.734 clk = ~clk;

  initial begin
    repeat (3) @(negedge clk);
    rst = 0;
  end

  // 4. Everything that a monitor can measure in one picture
  typedef struct {
    int width, height;              // visible pixels in a row, and visible rows
    int row_length, rows;           // the same with the breaks
    int hsync_gap, hsync_length;    // from the last visible pixel to the pulse, and how long it is. In pixels.
    int vsync_gap, vsync_length;    // the same for vsync, but in rows
    int hsync_level, vsync_level;   // 1 = the signal is high during the pulse
  } picture_t;

  // ... and what the standard says. The number of the mode is what the switches say.
  picture_t standard [4];
  initial begin
    //            visible     with breaks  hsync    vsync  both high
    standard[0] = '{1920, 1080,  2200, 1125,   88, 44,  4, 5,  1, 1};    // 30 Hz
    standard[1] = '{1920, 1080,  2640, 1125,  528, 44,  4, 5,  1, 1};    // 25 Hz
    standard[2] = '{1920, 1080,  2750, 1125,  638, 44,  4, 5,  1, 1};    // 24 Hz
    standard[3] = '{1280,  720,  1650,  750,  110, 40,  5, 5,  1, 1};    // 720p at 60 Hz
  end

  // ---------------------------------------------------------------------- the monitor

  // 5. How to read the codes. These are the rules of DVI 1.0, and HDMI still uses them.
  //    In the breaks around the picture there are only these four codes, for two bits each:
  localparam logic [9:0] SYNC_00 = 10'b1101010100, SYNC_01 = 10'b0010101011,
                         SYNC_10 = 10'b0101010100, SYNC_11 = 10'b1010101011;

  function logic is_sync(input logic [9:0] code);
    return code == SYNC_00 || code == SYNC_01 || code == SYNC_10 || code == SYNC_11;
  endfunction

  //    Any other code is 8 bits of colour. If bit 9 is 1, the lowest 8 bits were flipped, so flip
  //    them back. Then a colour bit is 1 if that bit is different from the one before it. If bit 8
  //    is 0 it's the other way round. The first bit has nothing before it, so it's just itself.
  function logic [7:0] decode(input logic [9:0] code);
    logic [7:0] bits, different;
    bits      = code[9] ? ~code[7:0] : code[7:0];
    different = bits ^ {bits[6:0], 1'b0};
    return code[8] ? different : {~different[7:1], different[0]};
  endfunction

  // 6. Look at one colour of one visible pixel: check its code, and decode it
  task get_colour(input string name, input logic [9:0] code, inout int balance, output logic [7:0] colour);
    // A colour code never changes between 0 and 1 more than 5 times. A sync code does it at least
    // 7 times, and that's how a real monitor finds out where a code starts.
    if ($countones(code[9:1] ^ code[8:0]) > 5)
      $fatal(1, "FAIL: %s sends %b, and that has too many changes", name, code);
    // The 1s and 0s of a row must balance. With the rules of DVI there are never more than 8 too many.
    balance = balance + 2*$countones(code) - 10;
    if (balance > 8 || balance < -8)
      $fatal(1, "FAIL: %s is out of balance: 1s minus 0s in this row is %0d", name, balance);
    colour = decode(code);
  endtask

  // 7. The monitor writes down when each thing happens, in clocks since the top left pixel
  int now = 0;
  int row_start[$],   row_end[$];       // the first visible pixel of a row, and the first place after the last one
  int hsync_start[$], hsync_end[$];     // the same for the pulses
  int vsync_start[$], vsync_end[$];

  logic        visible, hsync, vsync;                // what comes down the cable at this clock ...
  logic        old_visible = 0, old_hsync = 0, old_vsync = 0;    // ... and at the clock before
  logic        hsync_rest, vsync_rest;               // their level when there is no pulse
  logic        after_vsync = 0;                      // there was a vsync pulse since the last visible pixel
  logic        found = 0;                            // the monitor knows where a picture starts
  logic [23:0] screen [1920*1080];
  int          pixels = 0;                           // how many of them have come so far
  int          red_balance, green_balance, blue_balance;    // 1s minus 0s in this row so far
  logic [3:0]  led_at_start;                         // the lights at the top left pixel

  always @(negedge clk) if (!rst) begin
    // Are we in a break? All three colours must agree on that.
    visible = !is_sync(blue);
    if (is_sync(red) == visible || is_sync(green) == visible)
      $fatal(1, "FAIL: only some of the colours are in a break: red %b, green %b, blue %b", red, green, blue);

    // Only the breaks tell us the two syncs, and they come with blue
    if (!visible) begin
      hsync = (blue == SYNC_01 || blue == SYNC_11);
      vsync = (blue == SYNC_10 || blue == SYNC_11);
      if (red != SYNC_00 || green != SYNC_00)
        $fatal(1, "FAIL: red and green must send %b in a break, but they send %b and %b", SYNC_00, red, green);
    end

    // A row starts. There can't be a pulse at that moment, so this is the level without a pulse.
    if (visible && !old_visible) begin
      if (found && !after_vsync && (hsync != hsync_rest || vsync != vsync_rest))
        $fatal(1, "FAIL: a row starts before the sync pulse is over");
      hsync_rest = hsync;
      vsync_rest = vsync;

      // The first visible pixel after vsync is the top left one. That's the end of the old picture, too.
      if (after_vsync) begin
        if (found) finish_picture();
        found        = 1;
        after_vsync  = 0;
        now          = 0;
        pixels       = 0;
        led_at_start = led;
        row_start.delete();    row_end.delete();
        hsync_start.delete();  hsync_end.delete();
        vsync_start.delete();  vsync_end.delete();
      end
      row_start.push_back(now);
      red_balance = 0;  green_balance = 0;  blue_balance = 0;

      // The lights show the mode of this picture. They have to wait for the next one, too.
      if (found && (led[0] != led_at_start[0] || led[3:2] != led_at_start[3:2]))
        $fatal(1, "FAIL: the lights change from %b to %b in the middle of a picture", led_at_start, led);
    end

    if (visible) begin
      if (found && pixels == 1920*1080) $fatal(1, "FAIL: there are more pixels than in any of the modes");
      get_colour("red",   red,   red_balance,   screen[found ? pixels : 0][23:16]);
      get_colour("green", green, green_balance, screen[found ? pixels : 0][15:8]);
      get_colour("blue",  blue,  blue_balance,  screen[found ? pixels : 0][7:0]);
      pixels = pixels + 1;
    end
    if (!visible && old_visible) row_end.push_back(now);

    if (hsync != old_hsync) begin
      if (hsync != hsync_rest) hsync_start.push_back(now);
      else                     hsync_end.push_back(now);
    end
    if (vsync != old_vsync) begin
      if (vsync != vsync_rest) vsync_start.push_back(now);
      else                     vsync_end.push_back(now);
      after_vsync = 1;
    end

    now         = now + 1;
    old_visible = visible;
    old_hsync   = hsync;
    old_vsync   = vsync;
  end

  // 8. At the end of a picture, work out the measurements from those times. The first row gives the
  //    numbers, and then every other row must be exactly like it.
  picture_t   measured;
  logic [3:0] lights;           // the four lights during that picture
  int         pictures = 0;     // how many the monitor has measured

  task finish_picture();
    if (row_end.size() != row_start.size() || hsync_end.size() != hsync_start.size() || hsync_start.size() < 2)
      $fatal(1, "FAIL: %0d rows start and %0d end, %0d hsync pulses start and %0d end",
             row_start.size(), row_end.size(), hsync_start.size(), hsync_end.size());
    if (vsync_start.size() != 1 || vsync_end.size() != 1)
      $fatal(1, "FAIL: there must be one vsync pulse per picture, but %0d start and %0d end", vsync_start.size(), vsync_end.size());

    measured.width        = row_end[0] - row_start[0];
    measured.height       = row_start.size();
    measured.row_length   = hsync_start[1] - hsync_start[0];
    measured.rows         = hsync_start.size();               // one pulse for each row, visible or not
    measured.hsync_gap    = hsync_start[0] - row_end[0];
    measured.hsync_length = hsync_end[0] - hsync_start[0];
    measured.hsync_level  = int'(!hsync_rest);
    measured.vsync_level  = int'(!vsync_rest);

    foreach (row_start[i])
      if (row_start[i] != i*measured.row_length || row_end[i] != row_start[i] + measured.width)
        $fatal(1, "FAIL: row %0d isn't as long as the first one, or it starts at the wrong time", i);
    foreach (hsync_start[i])
      if (hsync_start[i] != hsync_start[0] + i*measured.row_length || hsync_end[i] != hsync_start[i] + measured.hsync_length)
        $fatal(1, "FAIL: the hsync pulse in row %0d isn't like the first one", i);
    if (now != measured.rows*measured.row_length)
      $fatal(1, "FAIL: the picture took %0d clocks, and that isn't %0d whole rows", now, measured.rows);

    // vsync must change in the same clock in which an hsync pulse starts. So we can count its rows in
    // hsync pulses. The first one after the last visible pixel is the one in row height-1.
    measured.vsync_gap    = -1;
    measured.vsync_length = -1;
    foreach (hsync_start[i]) begin
      if (vsync_start[0] == hsync_start[i]) measured.vsync_gap    = i - (measured.height-1);
      if (vsync_end[0]   == hsync_start[i]) measured.vsync_length = i - (measured.height-1) - measured.vsync_gap;
    end
    if (measured.vsync_gap < 0 || measured.vsync_length < 0)
      $fatal(1, "FAIL: vsync goes from clock %0d to %0d, but hsync doesn't start in both of those", vsync_start[0], vsync_end[0]);

    lights = led_at_start;
    if (save_next) save_screen();
    pictures = pictures + 1;
  endtask

  // 9. Save a picture as a PPM file: one line of text, and then three bytes for every pixel. The list in
  //    pictures.txt tells Python which mode each one is, and its number, because the square has to
  //    move from one picture to the next.
  logic save_next = 0;
  int   file, list;

  task save_screen();
    file = $fopen($sformatf("picture_%02d.ppm", pictures), "wb");
    $fwrite(file, "P6 %0d %0d 255\n", measured.width, measured.height);
    for (int i = 0; i < pixels; i++) $fwrite(file, "%c%c%c", screen[i][23:16], screen[i][15:8], screen[i][7:0]);
    $fclose(file);
    $fdisplay(list, "picture_%02d.ppm %0d %0d", pictures, expected_mode, pictures);
  endtask

  // ---------------------------------------------------------------------- the test

  // 10. Wait until the monitor has measured one more picture, and compare that with the standard
  int expected_mode;

  task compare(input string name, input int is, input int should_be);
    if (is != should_be) $fatal(1, "FAIL: %s is %0d, but in mode %0d it should be %0d", name, is, expected_mode, should_be);
  endtask

  task next_picture(input int mode, input logic save);
    expected_mode = mode;
    save_next     = save;
    @(pictures);
    $display("Picture %2d: %0dx%0d in %0dx%0d places. hsync after %0d for %0d, vsync after %0d rows for %0d, high = %0d and %0d. Lights %b",
             pictures-1, measured.width, measured.height, measured.row_length, measured.rows, measured.hsync_gap, measured.hsync_length,
             measured.vsync_gap, measured.vsync_length, measured.hsync_level, measured.vsync_level, lights);
    compare("the number of visible pixels in a row",       measured.width,        standard[mode].width);
    compare("the number of visible rows",                  measured.height,       standard[mode].height);
    compare("the length of a row",                         measured.row_length,   standard[mode].row_length);
    compare("the number of rows",                          measured.rows,         standard[mode].rows);
    compare("the gap from the last pixel to hsync",        measured.hsync_gap,    standard[mode].hsync_gap);
    compare("the length of hsync",                         measured.hsync_length, standard[mode].hsync_length);
    compare("the gap from the last row to vsync",          measured.vsync_gap,    standard[mode].vsync_gap);
    compare("the length of vsync",                         measured.vsync_length, standard[mode].vsync_length);
    compare("the level of the hsync pulse",                measured.hsync_level,  standard[mode].hsync_level);
    compare("the level of the vsync pulse",                measured.vsync_level,  standard[mode].vsync_level);
    compare("the light LD0",                               int'(lights[0]),       1);
    compare("the number on the lights LD3 and LD2",        int'(lights[3:2]),     mode);
  endtask

  // 11. The test, from top to bottom
  int mode;

  initial begin
    list = $fopen("pictures.txt", "w");
    next_picture(0, 0);                  // both switches are down

    // Go through all the modes. The switches move in the middle of a picture, 8 ms after its start.
    // That picture must still have the old mode from top to bottom, and the next two the new one.
    for (int i = 1; i <= 4; i++) begin
      mode = i % 4;
      #8ms switches = 2'(mode);
      next_picture((mode + 3) % 4, 0);
      next_picture(mode, 1);
      next_picture(mode, 1);
    end

    // If somebody moves a switch and puts it back before the picture ends, nothing may happen
    #8ms switches = 3;
    #8ms switches = 0;
    next_picture(0, 0);
    next_picture(0, 0);

    $fclose(list);
    $display("PASS: %0d pictures in all four modes have the timing of the standard", pictures);
    $finish;
  end

  // 12. Safety net: give up if something never happens
  initial begin
    #1s;   // a normal run takes about 0.5 s
    $fatal(1, "FAIL: timed out. The monitor has seen %0d pictures", pictures);
  end

endmodule
